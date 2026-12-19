// SparNative: what every native host does, whatever its toolkit: serving the page from app://,
// the frames' held fetch, the renderer connection, and relaying extension instances. Each
// platform's host (SparHostAppKit, and the Linux and Windows hosts) supplies the web view.

#if !os(WASI)
    import Foundation
    import SparCore
    import SparRuntime

    // The menu bar's layout, which every native host shows, comes with SparNative.
    @_exported import SparMenus

    #if DEBUG
        import SparDevTools
    #endif

    /// A request the page made of the `app://` scheme, answered once.
    ///
    /// The web view's toolkit wraps its own request type in one of these, the same object for a
    /// request's start and its stop, since the server tells requests apart by identity.
    @MainActor
    package protocol SchemeRequest: AnyObject {
        /// The requested URL.
        var url: URL? { get }
        /// Answers the request.
        func respond(status: Int, headers: [String: String], body: Data)
    }

    /// What the server needs from the web view that shows its page.
    @MainActor
    package protocol PageView: AnyObject {
        /// Replaces the scripts run at the start of every load of the page, in order, and runs
        /// `latest` now, in the page as it is.
        func setPageScripts(_ scripts: [String], runningNow latest: String?)
    }

    /// Serves an app's page to a native web view, with Swift in this process.
    ///
    /// The web view loads only `app://spar/`, which this server answers: the page, the renderer
    /// and its stylesheet come from this module's resources, under a Content Security Policy
    /// that allows nothing else. Messages from the renderer arrive through the web view's message
    /// channel. Frames go the other way as binary: the renderer keeps a fetch of
    /// `app://spar/frames` open, and the server answers it with every frame that is ready, back
    /// to back.
    ///
    /// The page can also hold extension instances' sessions, each with its own stream at
    /// `app://spar/frames/<session>`, and messages that carry their session id. The server relays
    /// those bytes and messages without reading them. `docs/desktop.md` describes the transport.
    @MainActor
    package final class PageServer {
        private var connection: RendererConnection?
        private let assets: URL?
        /// The app's own images, served at `app://spar/assets/<name>`.
        private let appAssets: AppAssets?
        /// Where plugin renderers are served from, besides the bundled `Web/plugins/`.
        private let pluginDirectory: URL?
        /// The web view showing the page, once it's attached.
        private weak var view: (any PageView)?

        /// The app's own session's frames.
        private let appStream = FrameStream()
        /// Each extension instance's session's frames, by session id.
        private var instanceStreams: [String: FrameStream] = [:]
        /// Sessions that have ended, with the reason for those whose instance failed. A fetch for
        /// one is answered empty, which ends its loop, or with the reason and status 500.
        private var closedSessions: [String: String?] = [:]
        /// The extensions the page can use, shared with the app's other windows.
        private let extensions: DesktopExtensions
        /// This page's number among those the extensions serve.
        private var extensionPage = 0
        /// The page's requests for extensions still starting; the web view may stop one meanwhile.
        private var pendingExtensionRequests: [any SchemeRequest] = []

        /// Receives each message an extension instance's session sends, with its session id.
        package var onInstanceMessage: (@MainActor (_ session: String, _ message: String) -> Void)?

        /// How long the server waits before answering a fetch for frames: a stand-in for a slow
        /// connection, for tests. Frames that arrive meanwhile go out in the same answer.
        package var frameDelay: Duration = .zero
        /// Where the links the user follows to a new window go, if the app has a place for them.
        private let openURL: OpenURLService?
        /// Navigations the server refused, newest last.
        package private(set) var blockedNavigations: [URL] = []
        /// What the connection and the server reported, newest last.
        package private(set) var reports: [(level: RendererConnection.Level, message: String)] =
            []

        /// The policy every response from `app://` carries; the page repeats it in a meta tag.
        package static let contentSecurityPolicy =
            "default-src 'none'; script-src app:; style-src app:; font-src app:; "
            + "connect-src app:; img-src app: data:; frame-src blob:"

        /// Scripts run in every load of the page, by name, so one can be replaced alone.
        private var pageScripts: [String: String] = [:]

        /// Whether the page has fetched its first frames: it said hello, the app mounted, and the
        /// renderer has what it draws.
        package private(set) var isReady = false
        /// Runs once, when the page has fetched its first frames.
        package var onReady: (@MainActor () -> Void)?

        /// Creates a server for the app whose root view `makeRoot` returns.
        package init(
            scheduler: any FrameScheduler = TaskFrameScheduler(),
            logRenders: Bool = false,
            focusedValues: FocusedValueStore?,
            plugins: [any FrameworkPlugin.Type] = [],
            pluginDirectory: URL? = nil,
            extensions: DesktopExtensions? = nil,
            appAssets: AppAssets? = AppAssets.discover(),
            openURL: OpenURLService? = nil,
            makeRoot: @escaping @MainActor () -> any View
        ) {
            self.openURL = openURL
            #if DEBUG
                DevTools.enable()
            #endif
            self.pluginDirectory = pluginDirectory
            self.appAssets = appAssets
            // Only an app that has assets installs its sizes: a process's other servers must not
            // replace them.
            appAssets?.installCatalog()
            let reports = ReportBox()
            self.extensions =
                extensions
                ?? DesktopExtensions(
                    directories: [],
                    trust: NoExtensionTrust("this app has no extension directories"),
                    report: { level, message in reports.report?(level, message) })
            assets = Bundle.module.url(forResource: "Web", withExtension: nil)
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
            #if DEBUG
                // A debug build keeps the web view's own menu, for Inspect Element.
                setPageScript(
                    "debug-build",
                    "document.documentElement.setAttribute('data-spar-debug', '');")
            #endif
            extensionPage = self.extensions.attach(
                DesktopExtensions.Page(
                    sendFrames: { [weak self] session, bytes in
                        self?.send(bytes, toSession: session)
                    },
                    closeSession: { [weak self] session, failure in
                        self?.closeSession(session, failure: failure)
                    }))
        }

        /// Attaches the web view that shows the page, giving it the page's scripts.
        package func attach(_ view: any PageView) {
            self.view = view
            view.setPageScripts(orderedPageScripts, runningNow: nil)
        }

        /// The URL the web view loads. With `SPAR_START_LINK` set in the environment to a deep
        /// link, the app starts on it, as a page opened at that link does in the browser.
        package static let pageURL = pageURL(
            startLink: ProcessInfo.processInfo.environment["SPAR_START_LINK"])

        /// The page's URL, starting on `startLink` when there is one: a fragment as the browser's
        /// address bar shows it, such as `#/[{"station":{"_0":3}}]`, or its path, the same without
        /// `#/`. Either is percent-encoded where URLs need it. A development aid, for scripts and
        /// for trying deep links, as `SPAR_REPORT_READY` is.
        package static func pageURL(startLink: String?) -> URL? {
            let page = "app://spar/index.html"
            guard let startLink, !startLink.isEmpty else { return URL(string: page) }
            let path =
                NavigationHistory.path(fromFragment: startLink)
                ?? (startLink.hasPrefix("#") ? String(startLink.dropFirst()) : startLink)
            // Strictly encoded, unlike the address bar's form: given a bracket or a brace, which a
            // fragment can't hold, `URL` would encode the whole string again, `%` signs included.
            guard
                let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
            else { return URL(string: page) }
            return URL(string: page + "#/" + encoded)
        }

        // MARK: Page scripts

        /// Tells the page how much of its top the window's title bar covers, as the CSS variable
        /// `--spar-safe-area-top`, so content starts below it. Kept for reloads too.
        package func setSafeAreaTop(_ points: Double) {
            setPageScript(
                "safe-area",
                "document.documentElement.style.setProperty('--spar-safe-area-top', '\(points)px');"
            )
        }

        /// Runs a script now and at the start of every later load, replacing the one with the
        /// same name.
        private func setPageScript(_ name: String, _ script: String) {
            pageScripts[name] = script
            view?.setPageScripts(orderedPageScripts, runningNow: script)
        }

        private var orderedPageScripts: [String] {
            pageScripts.keys.sorted().compactMap { pageScripts[$0] }
        }

        /// Tells the page the user's locale, from the system's language and region settings, as
        /// the root's `data-spar-locale`: the web view's own language can miss the region's
        /// formats, such as English with comma decimals.
        private func setLocale(_ locale: Locale) {
            let tag = locale.identifier(.bcp47)
            let quoted = String(
                decoding: (try? JSONEncoder().encode(tag)) ?? Data("\"\"".utf8), as: UTF8.self)
            setPageScript(
                "locale", "document.documentElement.setAttribute('data-spar-locale', \(quoted));")
        }

        // MARK: The app

        /// The navigation history of this page.
        package var navigationHistory: NavigationHistory? { connection?.history }

        /// Whether this page shows the layout overlay.
        package var layoutOverlay: LayoutOverlay? { connection?.layoutOverlay }

        #if DEBUG
            /// The graph inspector of this page, once the app is running.
            package var graphInspector: GraphInspector? {
                connection?.runtime.flatMap(GraphInspector.of)
            }
        #endif

        // MARK: Messages

        /// A message the app's own session posted.
        package func receive(_ text: String) {
            if Self.traces, let kind = text.firstMatch(of: /"t":"([a-z]+)"/)?.1 {
                Self.trace("message \(kind)")
            }
            connection?.receive(text)
        }

        /// Whether `SPAR_TRACE` is set: then the server writes each request and message kind to
        /// standard error, to see where a page that doesn't show stopped.
        package static let traces = ProcessInfo.processInfo.environment["SPAR_TRACE"] != nil

        /// Writes a line to standard error when `SPAR_TRACE` is set; hosts trace their own steps
        /// with it too.
        package static func trace(_ line: @autoclosure () -> String) {
            guard traces else { return }
            StandardError.write("[Spar] trace: \(line())\n")
        }

        /// A message an extension instance's session posted, with its session id.
        package func receive(_ text: String, session: String) {
            guard Self.isSessionID(session) else { return }
            guard let onInstanceMessage else {
                extensions.receive(text, session: session, page: extensionPage)
                return
            }
            onInstanceMessage(session, text)
        }

        /// Reports a problem the way the connection's own reports go: to the reports list and
        /// standard error.
        package func report(_ level: RendererConnection.Level, _ message: String) {
            reports.append((level, message))
            let label =
                switch level {
                case .debug: "debug"
                case .warning: "warning"
                case .error: "error"
                }
            StandardError.write("[Spar] \(label): \(message)\n")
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
            if let request = stream.waiting {
                stream.waiting = nil
                answerClosed(request, failure: failure)
            }
        }

        private func answerClosed(_ request: any SchemeRequest, failure: String?) {
            if let failure {
                respond(
                    request, status: 500, type: "text/plain; charset=utf-8",
                    body: Data(failure.utf8))
            } else {
                respond(request, status: 200, type: "application/octet-stream", body: Data())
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
            guard let request = stream.waiting, !stream.queued.isEmpty, !stream.isAnswering else {
                return
            }
            stream.isAnswering = true
            if frameDelay == .zero {
                answer(request, from: stream)
            } else {
                let delay = frameDelay
                Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    self?.answer(request, from: stream)
                }
            }
        }

        /// Answers the open fetch with every queued frame, unless the web view stopped it
        /// meanwhile.
        private func answer(_ request: any SchemeRequest, from stream: FrameStream) {
            stream.isAnswering = false
            guard let current = stream.waiting, current === request else {
                answerIfReady(stream)
                return
            }
            let body = Data(stream.queued)
            stream.queued = []
            stream.waiting = nil
            respond(request, status: 200, type: "application/octet-stream", body: body)
            if stream === appStream, !isReady {
                becomeReady()
            }
        }

        /// Notes the page's first frames. With `SPAR_REPORT_READY` set in the environment, it also
        /// writes `[Spar] ready` to standard error, so a script that launched the app knows it's
        /// showing, which a window appearing doesn't tell it.
        private func becomeReady() {
            isReady = true
            if ProcessInfo.processInfo.environment["SPAR_REPORT_READY"] != nil {
                StandardError.write("[Spar] ready\n")
            }
            onReady?()
            onReady = nil
        }

        /// Holds a fetch for a stream's frames, answering it at once if frames are waiting.
        private func hold(_ request: any SchemeRequest, for stream: FrameStream) {
            if let previous = stream.waiting {
                // One fetch at a time; a second one ends the first with no frames.
                respond(previous, status: 200, type: "application/octet-stream", body: Data())
            }
            stream.waiting = request
            answerIfReady(stream)
        }

        // MARK: The app:// scheme

        /// Answers a request the page made of `app://`, now or, for the frames' fetch and an
        /// extension still starting, later.
        package func start(_ request: any SchemeRequest) {
            if Self.traces {
                Self.trace("request \(request.url?.absoluteString ?? "?")")
            }
            guard let url = request.url, url.host == "spar" else {
                respond(request, status: 404, type: "text/plain", body: Data())
                return
            }
            if url.path == "/frames" {
                hold(request, for: appStream)
                return
            }
            if url.path.hasPrefix("/frames/") {
                let session = String(url.path.dropFirst("/frames/".count))
                guard Self.isSessionID(session) else {
                    respond(request, status: 404, type: "text/plain", body: Data())
                    return
                }
                if let stream = instanceStream(session) {
                    hold(request, for: stream)
                } else {
                    answerClosed(request, failure: closedSessions[session] ?? nil)
                }
                return
            }
            if url.path.hasPrefix("/extensions/"), url.path.hasSuffix(".json") {
                let id = String(url.path.dropFirst("/extensions/".count).dropLast(".json".count))
                startExtension(id, for: request)
                return
            }
            let name = String(url.path.dropFirst())
            if name.hasPrefix(Self.assetPrefix) {
                answerAsset(String(name.dropFirst(Self.assetPrefix.count)), to: request)
                return
            }
            if name == "plugins.json" {
                respond(request, status: 200, type: "application/json", body: pluginList())
                return
            }
            guard let file = asset(named: name), let body = try? Data(contentsOf: file) else {
                // The page asks only for what the renderer bundle has, so a missing file is a
                // broken build, which would otherwise leave a blank window and say nothing.
                report(.error, "the page asked for \(name), which the app's assets don't have")
                respond(request, status: 404, type: "text/plain", body: Data())
                return
            }
            respond(request, status: 200, type: Self.contentType(of: name), body: body)
        }

        /// The path, under `app://spar/`, the app's images are served from.
        package nonisolated static let assetPrefix = "assets/"

        /// The policy an image is served with. The page never navigates to one, but a response
        /// that is opened as a document, as an SVG can be, is sandboxed and allowed nothing.
        package nonisolated static let assetContentSecurityPolicy =
            "default-src 'none'; style-src 'unsafe-inline'; sandbox"

        /// Answers a request for one of the app's images by its file name, or with status 404:
        /// for a name that isn't a plain image file name, a file the folder doesn't have, and a
        /// link that leads out of it.
        private func answerAsset(_ name: String, to request: any SchemeRequest) {
            guard let type = AppAssets.mediaType(of: name), let body = appAssets?.contents(of: name)
            else {
                if appAssets == nil {
                    report(
                        .error,
                        "the app has no Assets folder; it looked in "
                            + AppAssets.searchedPlaces().joined(separator: ", "))
                }
                report(
                    .error,
                    "the page asked for the image \(name), which the app's Assets don't have")
                respond(request, status: 404, type: "text/plain", body: Data())
                return
            }
            respond(
                request, status: 200, type: type, body: body,
                policy: Self.assetContentSecurityPolicy)
        }

        /// Answers the page's request for an extension once it's running, with what it said it
        /// is, or with status 403 or 404 and why it can't run.
        private func startExtension(_ id: String, for request: any SchemeRequest) {
            pendingExtensionRequests.append(request)
            Task { [weak self] in
                guard let self else { return }
                let result = await extensions.start(id)
                guard let index = pendingExtensionRequests.firstIndex(where: { $0 === request })
                else { return }
                pendingExtensionRequests.remove(at: index)
                switch result {
                case .success(let info):
                    respond(request, status: 200, type: "application/json", body: Data(info.utf8))
                case .failure(let failure):
                    let status = if case .notFound = failure { 404 } else { 403 }
                    respond(
                        request, status: status, type: "text/plain; charset=utf-8",
                        body: Data(failure.reason.utf8))
                }
            }
        }

        /// The web view stopped a request it made; it's never answered.
        package func stop(_ request: any SchemeRequest) {
            pendingExtensionRequests.removeAll { $0 === request }
            for stream in [appStream] + instanceStreams.values {
                if let current = stream.waiting, current === request {
                    stream.waiting = nil
                }
            }
        }

        /// A file in the resources' `Web` folder, or a file of a plugin's by its path under
        /// `plugins/` (see ``pluginFile(_:)``), by plain names only, so a request can't reach
        /// anything else.
        private func asset(named name: String) -> URL? {
            if name.hasPrefix("plugins/") {
                guard let path = Self.pluginFile(String(name.dropFirst("plugins/".count))) else {
                    return nil
                }
                return pluginFolders().lazy.map { $0.appendingPathComponent(path) }
                    .first { FileManager.default.fileExists(atPath: $0.path) }
            }
            guard Self.isPlainName(name), let assets else { return nil }
            let file = assets.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: file.path) ? file : nil
        }

        /// The plugin files a page may ask for, as paths under `plugins/`: a plugin's script
        /// or stylesheet (`math.js`, `math.css`), or a file in the folder of the plugin's name
        /// (`diagrams/flowDiagram-ABC.js`, `math/KaTeX_Main-Regular.woff2`), which holds the
        /// chunks the script loads on demand and the fonts the stylesheet names. Returns the path
        /// when it is one of these, and `nil` for anything else.
        package nonisolated static func pluginFile(_ path: String) -> String? {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(
                String.init)
            guard (1...2).contains(parts.count), parts.allSatisfy(isPlainName),
                let file = parts.last,
                [".js", ".css", ".woff2"].contains(where: file.hasSuffix)
            else { return nil }
            return path
        }

        /// Every plugin file under a folder, as paths relative to it, that ``pluginFile(_:)``
        /// allows: the scripts and stylesheets in the folder and the files one folder down.
        package nonisolated static func pluginFiles(in folder: URL) -> [String] {
            let manager = FileManager.default
            var found: [String] = []
            for name in ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() {
                guard isPlainName(name) else { continue }
                var isFolder: ObjCBool = false
                let url = folder.appendingPathComponent(name)
                guard manager.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
                if isFolder.boolValue {
                    for inner in ((try? manager.contentsOfDirectory(atPath: url.path)) ?? [])
                        .sorted()
                    {
                        if let path = pluginFile("\(name)/\(inner)") { found.append(path) }
                    }
                } else if let path = pluginFile(name) {
                    found.append(path)
                }
            }
            return found
        }

        /// Whether a session id is letters, digits, `-` and `_`, as the page makes them.
        package static func isSessionID(_ session: String) -> Bool {
            !session.isEmpty
                && session.unicodeScalars.allSatisfy {
                    ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0)
                        || $0 == "-" || $0 == "_"
                }
        }

        /// Whether a name is a plain file name: letters, digits, `.`, `_` and `-`, not starting
        /// with a dot.
        package nonisolated static func isPlainName(_ name: String) -> Bool {
            AssetName.isPlain(name)
        }

        /// The folders plugin renderers are served from: the bundled one, then the extra one.
        private func pluginFolders() -> [URL] {
            [assets?.appendingPathComponent("plugins"), pluginDirectory].compactMap { $0 }
        }

        /// The renderer modules the page can load, by plugin namespace, as JSON.
        private func pluginList() -> Data {
            var modules: [String: String] = [:]
            for folder in pluginFolders().reversed() {
                for file in Self.pluginFiles(in: folder)
                where file.hasSuffix(".js") && !file.contains("/") {
                    modules[String(file.dropLast(3))] = "app://spar/plugins/\(file)"
                }
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return (try? encoder.encode(modules)) ?? Data("{}".utf8)
        }

        package nonisolated static func contentType(of name: String) -> String {
            switch URL(fileURLWithPath: name).pathExtension {
            case "html": "text/html; charset=utf-8"
            case "js": "text/javascript; charset=utf-8"
            case "css": "text/css; charset=utf-8"
            case "woff2": "font/woff2"
            case "png", "jpg", "jpeg", "gif", "webp", "avif", "svg":
                AppAssets.mediaType(of: name) ?? "application/octet-stream"
            default: "application/octet-stream"
            }
        }

        private func respond(
            _ request: any SchemeRequest, status: Int, type: String, body: Data,
            policy: String = PageServer.contentSecurityPolicy
        ) {
            request.respond(
                status: status,
                headers: [
                    "Content-Type": type,
                    "Cache-Control": "no-store",
                    "Content-Security-Policy": policy,
                ],
                body: body)
        }

        // MARK: Navigation

        /// Hands a link the user followed to a new window (a click, a middle click, a Ctrl or
        /// Command click, or Enter on a `Link`) to the system, so it opens in the default browser
        /// or mail app and the app's window stays where it is.
        ///
        /// A link the policy doesn't let open, or one in a server with nowhere to send it, is
        /// refused and reported as any other navigation is. Either way no window opens.
        package func openLink(_ url: URL?) {
            guard let url, let openURL, OpenURLService.allows(url, allowsFiles: false) else {
                _ = allows(url)
                return
            }
            Task { _ = await openURL.open(url, allowsFiles: false) }
        }

        /// Whether the page may navigate to a URL: only within `app://spar/`. Others are refused
        /// and reported.
        package func allows(_ url: URL?) -> Bool {
            guard let url else { return false }
            if url.scheme == "app", url.host == "spar" {
                return true
            }
            blockedNavigations.append(url)
            report(.warning, "blocked navigation to \(url.absoluteString)")
            return false
        }
    }

    /// Lets the extensions report through the server, which exists only after they do.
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
        var waiting: (any SchemeRequest)?
        var isAnswering = false
    }
#endif
