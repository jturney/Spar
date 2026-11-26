// SparHost: the native desktop host. Swift runs as a normal process and drives a WKWebView
// that loads the renderer from the app:// scheme.

#if os(macOS)
    import AppKit
    import Foundation
    import SparCore
    import SparRuntime
    import WebKit

    #if DEBUG
        import SparDevTools
    #endif

    /// Runs a Spar app in a native `WKWebView`, with Swift in this process.
    ///
    /// The web view loads only `app://spar/`, which this host serves: the page, the renderer and
    /// its stylesheet come from the target's resources, under a Content Security Policy that
    /// allows nothing else. Messages from the renderer arrive through WebKit's message channel.
    /// Frames go the other way as binary: the renderer keeps a fetch of `app://spar/frames` open,
    /// and the host answers it with every frame that is ready, back to back.
    ///
    /// The page can also hold extension instances' sessions, each with its own stream at
    /// `app://spar/frames/<session>`, and messages that carry their session id. The host relays
    /// those bytes and messages without reading them.
    @MainActor
    public final class DesktopHost {
        /// The web view the app renders into.
        public let webView: WKWebView

        private var connection: RendererConnection?
        private let assets: URL?
        /// Where plugin renderers are served from, besides the bundled `Web/plugins/`.
        private let pluginDirectory: URL?
        private let schemeHandler = SchemeHandler()
        private let messageHandler = MessageHandler()
        private let navigationGuard = NavigationGuard()

        /// The app's own session's frames.
        private let appStream = FrameStream()
        /// Each extension instance's session's frames, by session id.
        private var instanceStreams: [String: FrameStream] = [:]
        /// Sessions that have ended, with the reason for those whose instance failed. A fetch for
        /// one is answered empty, which ends its loop, or with the reason and status 500.
        private var closedSessions: [String: String?] = [:]
        /// The extensions the page can use, shared with the app's other windows.
        private let extensions: DesktopExtensions
        /// This host's page's number among those the extensions serve.
        private var extensionPage = 0
        /// The page's requests for extensions still starting; WebKit may stop one meanwhile.
        private var pendingExtensionTasks: [any WKURLSchemeTask] = []

        /// Receives each message an extension instance's session sends, with its session id.
        package var onInstanceMessage: (@MainActor (_ session: String, _ message: String) -> Void)?

        /// How long the host waits before answering a fetch for frames: a stand-in for a slow
        /// connection, for tests. Frames that arrive meanwhile go out in the same answer.
        package var frameDelay: Duration = .zero
        /// Navigations the host refused, newest last.
        package private(set) var blockedNavigations: [URL] = []
        /// What the connection and the host reported, newest last.
        package private(set) var reports: [(level: RendererConnection.Level, message: String)] =
            []

        /// The policy every response from `app://` carries; the page repeats it in a meta tag.
        static let contentSecurityPolicy =
            "default-src 'none'; script-src app:; style-src app:; font-src app:; "
            + "connect-src app:; img-src app: data:"

        /// Creates a host for the app whose root view `makeRoot` returns. Call ``load()`` to
        /// start it.
        ///
        /// - Parameters:
        ///   - scheduler: Decides when update passes run.
        ///   - logRenders: Whether to report each view that re-renders, and why.
        ///   - makeRoot: Makes the root view, once the renderer has said `hello`.
        public convenience init(
            scheduler: any FrameScheduler = TaskFrameScheduler(),
            logRenders: Bool = false,
            makeRoot: @escaping @MainActor () -> any View
        ) {
            self.init(
                scheduler: scheduler, logRenders: logRenders, focusedValues: nil,
                makeRoot: makeRoot)
        }

        /// Creates a host whose views publish `.focusedSceneValue`s to a window's store.
        package init(
            scheduler: any FrameScheduler = TaskFrameScheduler(),
            logRenders: Bool = false,
            focusedValues: FocusedValueStore?,
            plugins: [any FrameworkPlugin.Type] = [],
            pluginDirectory: URL? = nil,
            extensions: DesktopExtensions? = nil,
            makeRoot: @escaping @MainActor () -> any View
        ) {
            self.pluginDirectory = pluginDirectory
            let reports = ReportBox()
            self.extensions =
                extensions
                ?? DesktopExtensions(
                    directories: [], requirement: nil,
                    noRequirementReason: "this app has no extension directories",
                    report: { level, message in reports.report?(level, message) })
            let configuration = WKWebViewConfiguration()
            configuration.setURLSchemeHandler(schemeHandler, forURLScheme: "app")
            configuration.userContentController.add(messageHandler, name: "spar")
            webView = WKWebView(frame: .zero, configuration: configuration)
            webView.navigationDelegate = navigationGuard
            webView.uiDelegate = navigationGuard
            #if DEBUG
                webView.isInspectable = true
                DevTools.enable()
            #endif
            assets = Bundle.module.url(forResource: "Web", withExtension: nil)

            schemeHandler.host = self
            messageHandler.host = self
            navigationGuard.host = self
            connection = RendererConnection(
                scheduler: scheduler,
                diagnostics: .forThisBuild,
                logRenders: logRenders,
                focusedValues: focusedValues,
                mirrorsHistory: false,
                plugins: plugins,
                send: { [weak self] bytes in self?.enqueue(bytes) },
                report: { [weak self] level, message in self?.report(level, message) },
                mount: { runtime in runtime.mount(makeRoot()) })
            reports.report = { [weak self] level, message in self?.report(level, message) }
            setLocale(.current)
            extensionPage = self.extensions.attach(
                DesktopExtensions.Page(
                    sendFrames: { [weak self] session, bytes in
                        self?.send(bytes, toSession: session)
                    },
                    closeSession: { [weak self] session, failure in
                        self?.closeSession(session, failure: failure)
                    }))
        }

        /// Tells the page how much of its top the window's title bar covers, as the CSS variable
        /// `--spar-safe-area-top`, so content starts below it. Kept for reloads too.
        package func setSafeAreaTop(_ points: Double) {
            setPageScript(
                "safe-area",
                "document.documentElement.style.setProperty('--spar-safe-area-top', '\(points)px');"
            )
        }

        /// Scripts run in every load of the page, by name, so one can be replaced alone.
        private var pageScripts: [String: String] = [:]

        /// Runs a script now and at the start of every later load, replacing the one with the
        /// same name.
        private func setPageScript(_ name: String, _ script: String) {
            pageScripts[name] = script
            let controller = webView.configuration.userContentController
            controller.removeAllUserScripts()
            for name in pageScripts.keys.sorted() {
                controller.addUserScript(
                    WKUserScript(
                        source: pageScripts[name] ?? "", injectionTime: .atDocumentStart,
                        forMainFrameOnly: true))
            }
            webView.evaluateJavaScript(script, completionHandler: nil)
        }

        /// Tells the page the user's locale, from the system's language and region settings, as
        /// the root's `data-spar-locale`: WebKit's own language can miss the region's formats,
        /// such as English with comma decimals.
        private func setLocale(_ locale: Locale) {
            let tag = locale.identifier(.bcp47)
            let quoted = String(
                decoding: (try? JSONEncoder().encode(tag)) ?? Data("\"\"".utf8), as: UTF8.self)
            setPageScript(
                "locale", "document.documentElement.setAttribute('data-spar-locale', \(quoted));")
        }

        /// Stops the web view drawing its own background, so a window's vibrancy shows wherever
        /// the page is clear.
        ///
        /// WebKit has no public API for this. Like other web-view shells, it sets the web view's
        /// `drawsBackground` through key-value coding, after checking the web view still
        /// answers to it, so a future WebKit can't crash the app over it. Key-value coding finds
        /// the setter as `setDrawsBackground:` or `_setDrawsBackground:`, which WebKit uses today.
        ///
        /// - Returns: Whether the background is off.
        @discardableResult
        package func clearBackground() -> Bool {
            let setters = ["setDrawsBackground:", "_setDrawsBackground:"]
            guard setters.contains(where: { webView.responds(to: NSSelectorFromString($0)) }) else {
                report(
                    .warning, "this WebKit can't draw a clear background; sidebars will be opaque")
                return false
            }
            webView.setValue(false, forKey: "drawsBackground")
            return webView.value(forKey: "drawsBackground") as? Bool == false
        }

        /// The navigation history of this host's page.
        package var navigationHistory: NavigationHistory? { connection?.history }

        /// Whether this host's page shows the layout overlay.
        package var layoutOverlay: LayoutOverlay? { connection?.layoutOverlay }

        #if DEBUG
            /// The graph inspector of this host's page, once the app is running.
            package var graphInspector: GraphInspector? {
                connection?.runtime.flatMap(GraphInspector.of)
            }
        #endif

        /// Loads the page; the app mounts when the renderer says `hello`.
        public func load() {
            if let url = URL(string: "app://spar/index.html") {
                webView.load(URLRequest(url: url))
            }
        }

        // MARK: Messages

        fileprivate func receive(_ text: String) {
            connection?.receive(text)
        }

        fileprivate func receive(_ text: String, session: String) {
            guard let onInstanceMessage else {
                extensions.receive(text, session: session, page: extensionPage)
                return
            }
            onInstanceMessage(session, text)
        }

        private func report(_ level: RendererConnection.Level, _ message: String) {
            reports.append((level, message))
            let label =
                switch level {
                case .debug: "debug"
                case .warning: "warning"
                case .error: "error"
                }
            FileHandle.standardError.write(Data("[Spar] \(label): \(message)\n".utf8))
        }

        // MARK: Frames

        private func enqueue(_ bytes: [UInt8]) {
            appStream.queued.append(contentsOf: bytes)
            answerIfReady(appStream)
        }

        /// Sends encoded frames to an extension instance's session, in order. Frames for a
        /// session that has ended are dropped.
        package func send(_ bytes: [UInt8], toSession session: String) {
            guard let stream = instanceStream(session) else { return }
            stream.queued.append(contentsOf: bytes)
            answerIfReady(stream)
        }

        /// Ends an extension instance's session: its open fetch, and any later one, is answered
        /// with no frames, which ends the page's loop for it, or, when the instance failed, with
        /// status 500 and the reason. Frames not yet fetched are dropped.
        package func closeSession(_ session: String, failure: String? = nil) {
            closedSessions[session] = .some(failure)
            guard let stream = instanceStreams.removeValue(forKey: session) else { return }
            stream.queued = []
            if let task = stream.waiting {
                stream.waiting = nil
                answerClosed(task, failure: failure)
            }
        }

        private func answerClosed(_ task: any WKURLSchemeTask, failure: String?) {
            if let failure {
                respond(
                    task, status: 500, type: "text/plain; charset=utf-8", body: Data(failure.utf8))
            } else {
                respond(task, status: 200, type: "application/octet-stream", body: Data())
            }
        }

        /// How many extension helpers have been launched, for tests.
        package var extensionLaunchCount: Int { extensions.launchCount }

        /// The process id of an extension's running helper, for tests.
        package func extensionProcessID(_ id: String) -> Int32? { extensions.helperProcessID(id) }

        /// Ends this page's extension instances, as its window closes.
        package func detachExtensions() { extensions.detach(extensionPage) }

        /// The session's stream, made on first use; `nil` once the session has ended.
        private func instanceStream(_ session: String) -> FrameStream? {
            guard closedSessions[session] == nil else { return nil }
            if let stream = instanceStreams[session] {
                return stream
            }
            let stream = FrameStream()
            instanceStreams[session] = stream
            return stream
        }

        private func answerIfReady(_ stream: FrameStream) {
            guard let task = stream.waiting, !stream.queued.isEmpty, !stream.isAnswering else {
                return
            }
            stream.isAnswering = true
            if frameDelay == .zero {
                answer(task, from: stream)
            } else {
                let delay = frameDelay
                Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    self?.answer(task, from: stream)
                }
            }
        }

        /// Answers the open fetch with every queued frame, unless WebKit stopped it meanwhile.
        private func answer(_ task: any WKURLSchemeTask, from stream: FrameStream) {
            stream.isAnswering = false
            guard let current = stream.waiting, current === task else {
                answerIfReady(stream)
                return
            }
            let body = Data(stream.queued)
            stream.queued = []
            stream.waiting = nil
            respond(task, status: 200, type: "application/octet-stream", body: body)
        }

        /// Holds a fetch for a stream's frames, answering it at once if frames are waiting.
        private func hold(_ task: any WKURLSchemeTask, for stream: FrameStream) {
            if let previous = stream.waiting {
                // One fetch at a time; a second one ends the first with no frames.
                respond(previous, status: 200, type: "application/octet-stream", body: Data())
            }
            stream.waiting = task
            answerIfReady(stream)
        }

        // MARK: The app:// scheme

        fileprivate func start(_ task: any WKURLSchemeTask) {
            guard let url = task.request.url, url.host == "spar" else {
                respond(task, status: 404, type: "text/plain", body: Data())
                return
            }
            if url.path == "/frames" {
                hold(task, for: appStream)
                return
            }
            if url.path.hasPrefix("/frames/") {
                let session = String(url.path.dropFirst("/frames/".count))
                guard Self.isSessionID(session) else {
                    respond(task, status: 404, type: "text/plain", body: Data())
                    return
                }
                if let stream = instanceStream(session) {
                    hold(task, for: stream)
                } else {
                    answerClosed(task, failure: closedSessions[session] ?? nil)
                }
                return
            }
            if url.path.hasPrefix("/extensions/"), url.path.hasSuffix(".json") {
                let id = String(url.path.dropFirst("/extensions/".count).dropLast(".json".count))
                startExtension(id, for: task)
                return
            }
            let name = String(url.path.dropFirst())
            if name == "plugins.json" {
                respond(task, status: 200, type: "application/json", body: pluginList())
                return
            }
            guard let file = asset(named: name), let body = try? Data(contentsOf: file) else {
                // The page asks only for what the renderer bundle has, so a missing file is a
                // broken build, which would otherwise leave a blank window and say nothing.
                report(.error, "the page asked for \(name), which the app's assets don't have")
                respond(task, status: 404, type: "text/plain", body: Data())
                return
            }
            respond(task, status: 200, type: Self.contentType(of: name), body: body)
        }

        /// Answers the page's request for an extension once it's running, with what it said it
        /// is, or with status 403 or 404 and why it can't run.
        private func startExtension(_ id: String, for task: any WKURLSchemeTask) {
            pendingExtensionTasks.append(task)
            Task { [weak self] in
                guard let self else { return }
                let result = await extensions.start(id)
                guard let index = pendingExtensionTasks.firstIndex(where: { $0 === task }) else {
                    return
                }
                pendingExtensionTasks.remove(at: index)
                switch result {
                case .success(let info):
                    respond(task, status: 200, type: "application/json", body: Data(info.utf8))
                case .failure(let failure):
                    let status = if case .notFound = failure { 404 } else { 403 }
                    respond(
                        task, status: status, type: "text/plain; charset=utf-8",
                        body: Data(failure.reason.utf8))
                }
            }
        }

        fileprivate func stop(_ task: any WKURLSchemeTask) {
            pendingExtensionTasks.removeAll { $0 === task }
            for stream in [appStream] + instanceStreams.values {
                if let current = stream.waiting, current === task {
                    stream.waiting = nil
                }
            }
        }

        /// A file in the resources' `Web` folder, or a plugin's renderer as `plugins/<name>.js`,
        /// by a plain name only, so a request can't reach anything else.
        private func asset(named name: String) -> URL? {
            if name.hasPrefix("plugins/") {
                let file = String(name.dropFirst("plugins/".count))
                guard Self.isPlainName(file), file.hasSuffix(".js") else { return nil }
                return pluginFolders().lazy.map { $0.appendingPathComponent(file) }
                    .first { FileManager.default.fileExists(atPath: $0.path) }
            }
            guard Self.isPlainName(name), let assets else { return nil }
            let file = assets.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: file.path) ? file : nil
        }

        /// Whether a session id is letters, digits, `-` and `_`, as the page makes them.
        static func isSessionID(_ session: String) -> Bool {
            !session.isEmpty
                && session.unicodeScalars.allSatisfy {
                    ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0)
                        || $0 == "-" || $0 == "_"
                }
        }

        nonisolated static func isPlainName(_ name: String) -> Bool {
            !name.isEmpty && !name.hasPrefix(".")
                && name.unicodeScalars.allSatisfy {
                    CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)
                }
        }

        /// The folders plugin renderers are served from: the bundled one, then the extra one.
        private func pluginFolders() -> [URL] {
            [assets?.appendingPathComponent("plugins"), pluginDirectory].compactMap { $0 }
        }

        /// The renderer modules the page can load, by plugin namespace, as JSON.
        private func pluginList() -> Data {
            var modules: [String: String] = [:]
            for folder in pluginFolders().reversed() {
                let files =
                    (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                for file in files where file.hasSuffix(".js") && Self.isPlainName(file) {
                    modules[String(file.dropLast(3))] = "app://spar/plugins/\(file)"
                }
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return (try? encoder.encode(modules)) ?? Data("{}".utf8)
        }

        static func contentType(of name: String) -> String {
            switch (name as NSString).pathExtension {
            case "html": "text/html; charset=utf-8"
            case "js": "text/javascript; charset=utf-8"
            case "css": "text/css; charset=utf-8"
            case "woff2": "font/woff2"
            default: "application/octet-stream"
            }
        }

        private func respond(
            _ task: any WKURLSchemeTask, status: Int, type: String, body: Data
        ) {
            guard let url = task.request.url,
                let response = HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: "HTTP/1.1",
                    headerFields: [
                        "Content-Type": type,
                        "Cache-Control": "no-store",
                        "Content-Security-Policy": Self.contentSecurityPolicy,
                    ])
            else { return }
            task.didReceive(response)
            task.didReceive(body)
            task.didFinish()
        }

        // MARK: Navigation

        fileprivate func allows(_ url: URL?) -> Bool {
            guard let url else { return false }
            if url.scheme == "app", url.host == "spar" {
                return true
            }
            blockedNavigations.append(url)
            report(.warning, "blocked navigation to \(url.absoluteString)")
            return false
        }
    }

    /// Lets the extensions report through the host, which exists only after they do.
    @MainActor
    private final class ReportBox {
        var report: (@MainActor (RendererConnection.Level, String) -> Void)?
    }

    /// One session's frames on their way to the page.
    @MainActor
    private final class FrameStream {
        /// Frames encoded but not yet fetched by the renderer.
        var queued: [UInt8] = []
        /// The renderer's open fetch for frames, if it has one.
        var waiting: (any WKURLSchemeTask)?
        var isAnswering = false
    }

    // WebKit keeps strong references to these, so each holds the host weakly.

    @MainActor
    private final class SchemeHandler: NSObject, WKURLSchemeHandler {
        weak var host: DesktopHost?

        func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
            host?.start(urlSchemeTask)
        }

        func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
            host?.stop(urlSchemeTask)
        }
    }

    @MainActor
    private final class MessageHandler: NSObject, WKScriptMessageHandler {
        weak var host: DesktopHost?

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            // The app's session posts its messages as they are; an extension instance's session
            // posts each with its session id.
            if let text = message.body as? String {
                host?.receive(text)
            } else if let tagged = message.body as? [String: Any],
                let session = tagged["session"] as? String, DesktopHost.isSessionID(session),
                let text = tagged["message"] as? String
            {
                host?.receive(text, session: session)
            }
        }
    }

    @MainActor
    private final class NavigationGuard: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var host: DesktopHost?

        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            decisionHandler(host?.allows(navigationAction.request.url) == true ? .allow : .cancel)
        }

        /// Links that would open a new window are refused too.
        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            _ = host?.allows(navigationAction.request.url)
            return nil
        }
    }
#endif
