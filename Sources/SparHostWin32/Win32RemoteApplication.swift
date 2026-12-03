// A desktop app on Windows whose pages, and the app behind them, come from a Spar server: Win32
// windows with WebView2 on the server's page, and nothing of the app's own code.

#if os(Windows)
    import CWebView2
    import Foundation
    import SparCore
    import SparMenus
    import SparNative
    import WinSDK

    /// A Windows app that shows a Spar server's app in windows of its own.
    ///
    /// Each window loads the server's page, signs in on the server's own pages as a browser does,
    /// and goes nowhere else: other links open in the user's browser. When the server can't be
    /// reached, it says so, with a button that tries again. The server's pages get a bridge to the
    /// app, `window.sparDesktop`, through which the session asks for more windows, each of which
    /// joins the session. Each window's page draws the menu bar, as the Windows host does, and
    /// asks the app to carry out its standard commands, such as Cut or Exit.
    @MainActor
    package final class Win32RemoteApplication {
        /// The running app.
        private static var running: Win32RemoteApplication?

        package let name: String
        /// Where the server is, and whether that's known yet.
        package let launch: RemoteLaunch
        /// Where the web views may go; `nil` until the server's address is known.
        package var policy: RemotePolicy? { launch.policy }
        /// How the app quits: by default, it ends the message loop once the handlers have run.
        package let quitCoordinator: QuitCoordinator
        /// Whether closing the last window quits the app, through ``quitCoordinator``.
        package var quitsWhenLastWindowCloses = false
        /// The folder every window's WebView2 keeps its profile in, so they share sign-ins.
        package let userData: URL
        package let windows: RemoteWindows<Win32RemoteWindow>
        /// Opens the links a page opens outside the app, and the URLs its session asks for; tests
        /// replace its `launch` to watch it instead.
        package let openURL = OpenURLService.system()

        /// An app on the server at a fixed address.
        package convenience init(name: String, policy: RemotePolicy, userData: URL) {
            self.init(
                name: name,
                launch: RemoteLaunch(.fixed(policy.server), allowedOrigins: policy.allowedOrigins),
                userData: userData)
        }

        package init(
            name: String, launch: RemoteLaunch, quitHandlers: [QuitHandler] = [], userData: URL
        ) {
            self.name = name
            self.launch = launch
            self.userData = userData
            // The windows' callbacks reach the app through a box, set once the app exists.
            let owner = Win32RemoteOwner()
            quitCoordinator = QuitCoordinator(
                handlers: quitHandlers,
                leave: { done in
                    guard let app = owner.application else { return done() }
                    app.leaveForQuit(then: done)
                },
                quit: { spar_win_quit(0) })
            windows = RemoteWindows(
                openURL: openURL,
                makeWindow: { identity, group, title in
                    guard let app = owner.application else { return nil }
                    let window = Win32RemoteWindow(
                        app: app, join: identity, group: group, title: title)
                    window.show()
                    return window
                },
                // The page draws the menu bar on Windows; the session sends no menus.
                showMenus: { _ in },
                perform: { command, window in owner.application?.perform(command, in: window) })
            owner.application = self
            windows.add(Win32RemoteWindow(app: self, join: nil, group: nil, title: name))
            launch.restart = { owner.application?.restart() }
            launch.observe { state in owner.application?.launchChanged(state) }
        }

        /// Runs the app until the user quits. Doesn't return.
        package static func run(
            name: String, launch: RemoteLaunch, quitHandlers: [QuitHandler]
        ) -> Never {
            // One app per user session: a second launch brings the first's window forward and
            // exits without starting the app, so a closure that starts a server runs once.
            let identifier = ApplicationID.forApp(named: name)
            guard spar_instance_claim(identifier) == 1 else {
                _ = spar_instance_activate(identifier, 10_000)
                exit(0)
            }
            let remote = Win32RemoteApplication(
                name: name, launch: launch, quitHandlers: quitHandlers,
                userData: Win32AppWindow.userDataFolder(appName: name))
            remote.quitsWhenLastWindowCloses = true
            running = remote
            _ = spar_instance_listen(identifier, secondLaunchReceived, nil)
            remote.show()
            exit(MainLoop.run())
        }

        /// Called when a later launch of the app has asked this one to come forward, after its
        /// window has; tests watch it.
        package static var onSecondLaunch: (@MainActor () -> Void)?

        private static let secondLaunchReceived: @convention(c) (UnsafeMutableRawPointer?) -> Void =
            {
                _ in
                MainActor.assumeIsolated { Win32RemoteApplication.running?.secondLaunchArrived() }
            }

        private func secondLaunchArrived() {
            guard !quitCoordinator.isQuitting else { return }
            if let window = windows.windows.first {
                spar_win_bring_forward(window.handle)
            }
            Self.onSecondLaunch?()
        }

        /// The window the app starts with.
        package var firstWindow: Win32RemoteWindow { windows.windows[0] }

        /// Whether WebView2 made the first window's web view; `nil` until it answers.
        package var isReady: Bool? { firstWindow.isReady }

        /// Shows the first window, and starts the server or loads its fixed address: the window
        /// shows the starting page while the server's closure runs, then the server's page, or
        /// why it couldn't start.
        package func show() {
            firstWindow.present()
            launch.start()
        }

        /// Starts again, as Try Again or ``RemoteLaunch/restart`` asks: every page leaves, the
        /// windows the session opened close, as when a session ends, and the first window starts
        /// over.
        package func restart() {
            guard !quitCoordinator.isQuitting else { return }
            leaveAll { [self] in
                guard !quitCoordinator.isQuitting, let first = windows.windows.first else { return }
                for window in windows.windows where window !== first {
                    window.close()
                }
                first.identity = .first
                launch.start()
            }
        }

        private func launchChanged(_ state: RemoteLaunch.State) {
            // A closure that returns once the app is quitting, or its windows are gone, changes
            // nothing.
            guard !quitCoordinator.isQuitting, let first = windows.windows.first else { return }
            switch state {
            case .starting:
                first.showShellPage(RemotePolicy.startingPage(app: name))
            case .failed(let problem):
                first.showShellPage(RemotePolicy.cantStartPage(app: name, problem: problem))
            case .ready:
                // Set before the page loads, so its first request carries it.
                if let cookie = launch.cookie {
                    setCookie(cookie)
                }
                first.installBridge()
                first.load()
            }
        }

        // MARK: Quitting

        /// The quit's first step: every page leaves, and the secret's cookie goes, best effort.
        private func leaveForQuit(then done: @escaping @MainActor () -> Void) {
            if let cookie = launch.cookie {
                removeCookie(cookie)
            }
            leaveAll(then: done)
        }

        /// Tells every window's page it's leaving, so the session ends at once rather than
        /// waiting for pages that might come back, then runs `done`.
        private func leaveAll(then done: @escaping @MainActor () -> Void) {
            let open = windows.windows
            var remaining = open.count
            var isDone = false
            let finish = {
                guard !isDone else { return }
                isDone = true
                done()
            }
            guard remaining > 0 else { return finish() }
            for window in open {
                window.leave {
                    remaining -= 1
                    if remaining == 0 { finish() }
                }
            }
            // A page that doesn't answer doesn't hold the app open.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                finish()
            }
        }

        /// How long the app may take over its quit when the user's session ends: Windows shows
        /// the user which apps hold the session open after 5 seconds, so the app takes less.
        package static let sessionEndCap: Duration = .seconds(2)

        /// The user's session is ending, and Windows may end the process as soon as this
        /// returns: the quit runs here, pumping messages and the main queue, for at most the
        /// handlers' timeout or ``sessionEndCap``, whichever is shorter.
        fileprivate func sessionEnding() {
            let started = ContinuousClock.now
            quitCoordinator.requestQuit()
            let longest = min(
                quitCoordinator.longestTimeout + .seconds(1), Self.sessionEndCap)
            let deadline = started + longest
            while !quitCoordinator.hasFinished, ContinuousClock.now < deadline {
                if let code = MainLoop.pumpOnce(waitingAtMost: .milliseconds(10)) {
                    exit(code)
                }
            }
            didHandleSessionEnd?(ContinuousClock.now - started, quitCoordinator.hasFinished)
        }

        /// Hears how long the window took to answer `WM_ENDSESSION`, and whether the quit had
        /// finished by then; for tests.
        package var didHandleSessionEnd: (@MainActor (Duration, Bool) -> Void)?

        /// Loads the server's page in the first window.
        package func load() {
            firstWindow.load()
        }

        /// Runs a script in the first window's page, and hands its result to `done` as text.
        package func evaluate(_ script: String, done: @escaping @MainActor (String?) -> Void) {
            firstWindow.evaluate(script, done: done)
        }

        /// The first window's title.
        package var title: String { firstWindow.title }

        /// Closes every window at once.
        package func close() {
            for window in windows.windows {
                window.destroy()
            }
        }

        // MARK: The desktop cookie

        /// Puts `cookie` in the profile every window's web view shares, as a session cookie, so
        /// it goes with every request to its host, the WebSocket's upgrade included. Set before
        /// the first window loads, it's there for its first request.
        package func setCookie(_ cookie: DesktopCookie) {
            windows.windows.first?.setCookie(cookie)
        }

        /// Removes `cookie` from the shared profile.
        package func removeCookie(_ cookie: DesktopCookie) {
            windows.windows.first?.removeCookie(cookie)
        }

        /// The cookies the shared profile would send to `url`, a line each, as
        /// `name=value domain=<host> httponly=<0|1> session=<0|1> samesite=<0|1|2>`; for tests.
        package func cookies(for url: URL) async -> String {
            await windows.windows.first?.cookies(for: url) ?? ""
        }

        fileprivate func didClose(_ window: Win32RemoteWindow) {
            windows.remove(window)
            if windows.windows.isEmpty, quitsWhenLastWindowCloses {
                quitCoordinator.requestQuit()
            }
        }

        /// Carries out a standard command chosen in a window's menu bar, as the Windows host
        /// does: an editing command in that window's page, or the app's own.
        fileprivate func perform(_ command: StandardCommand, in window: Win32RemoteWindow) {
            switch command {
            case .undo: window.edit("undo")
            case .redo: window.edit("redo")
            case .cut: window.edit("cut")
            case .copy: window.edit("copy")
            case .paste: window.edit("paste")
            case .selectAll: window.edit("selectAll")
            case .quit:
                quitCoordinator.requestQuit()
            case .close:
                window.close()
            case .about:
                spar_win_about(window.handle, name)
            case .hide, .hideOthers, .showAll, .minimize, .zoom, .bringAllToFront:
                // macOS's alone; Windows' layout has none of them.
                break
            }
        }
    }

    /// The app, for callbacks made before it exists.
    @MainActor
    private final class Win32RemoteOwner {
        weak var application: Win32RemoteApplication?
    }

    /// One window of a ``Win32RemoteApplication``: a Win32 window with WebView2 on the server's
    /// page.
    @MainActor
    package final class Win32RemoteWindow: RemoteShellWindow {
        /// Each live window, by the number its callbacks carry.
        private static var windows: [Int: Win32RemoteWindow] = [:]
        private static var nextNumber = 1

        /// The `HWND`.
        package let handle: UnsafeMutableRawPointer
        package var identity: RemoteWindowIdentity
        /// The window group it shows; `nil` for the first window.
        package let group: String?
        private let defaultTitle: String
        private unowned let app: Win32RemoteApplication
        /// The shim's page.
        private var page: UnsafeMutableRawPointer?
        private let number: Int
        private var isClosed = false
        /// Whether the page has been told it's leaving, so the window may close.
        private var hasLeft = false
        /// Whether it shows a page the app made itself, whose links to the app's own actions it
        /// follows; the server's pages can't.
        private var showsShellPage = false
        /// Whether WebView2 made the web view; `nil` until it answers.
        package private(set) var isReady: Bool?

        fileprivate init(
            app: Win32RemoteApplication, join: RemoteWindowIdentity?, group: String?, title: String
        ) {
            self.app = app
            identity = join ?? .first
            self.group = group
            defaultTitle = title
            number = Self.nextNumber
            Self.nextNumber += 1
            // The size in points, as pixels at the display's scale.
            let size = SavedWindowPlacement(
                Size(width: group == nil ? 1100 : 800, height: group == nil ? 760 : 640),
                scale: spar_win_scale())
            guard
                let handle = spar_win_new(
                    title, Int32.min, Int32.min, Int32(size.width), Int32(size.height),
                    Self.procedure, UnsafeMutableRawPointer(bitPattern: number))
            else {
                fatalError("Windows couldn't make a window: \(String(cString: spar_wv2_error()))")
            }
            self.handle = handle
            Self.windows[number] = self
            spar_win_follow_theme(handle)
            guard Win32Page.loadWebView2() else {
                isReady = false
                return
            }
            var callbacks = spar_wv2_callbacks()
            callbacks.context = UnsafeMutableRawPointer(bitPattern: number)
            callbacks.ready = Self.ready
            callbacks.message = Self.message
            callbacks.allows = Self.allows
            callbacks.new_window = Self.newWindow
            callbacks.link_window = Self.linkWindow
            callbacks.title = Self.titleChanged
            callbacks.navigation_failed = Self.navigationFailed
            callbacks.navigation_ended = Self.navigationEnded
            callbacks.process_failed = Self.processFailed
            page = spar_wv2_page_new(handle, app.userData.path, &callbacks)
            guard let page else { return }
            // The server describes the session as a desktop app's by it.
            spar_wv2_add_user_agent(page, RemotePolicy.userAgentToken)
            installBridge()
        }

        /// Shows the window, and loads the server's page in it.
        package func show() {
            present()
            load()
        }

        /// Shows the window.
        fileprivate func present() {
            spar_win_show(handle, 0)
        }

        /// Loads the server's page, once its address is known.
        package func load() {
            guard let page, let policy = app.policy else { return }
            hasLeft = false
            showsShellPage = false
            started("the server's page", spar_wv2_navigate(page, policy.server.absoluteString))
        }

        /// Shows a page the app made itself, such as the starting page.
        fileprivate func showShellPage(_ html: String) {
            guard let page else { return }
            showsShellPage = true
            started("a page of the app's own", spar_wv2_navigate_to_string(page, html))
        }

        /// Notes that a navigation started, and says so when WebView2 refused to start it, which
        /// would otherwise leave the window showing what it showed before.
        private func started(_ what: String, _ result: Int32) {
            PageServer.trace(
                "window \(number) shows \(what): 0x\(String(UInt32(bitPattern: result), radix: 16))"
            )
            if result < 0 {
                StandardError.write(
                    "[Spar] error: WebView2 wouldn't show \(what): 0x\(String(UInt32(bitPattern: result), radix: 16))\n"
                )
            }
        }

        /// Gives the server's pages the bridge, once the server's address is known; it posts
        /// through WebView2's message channel.
        fileprivate func installBridge() {
            guard let page else { return }
            guard let policy = app.policy else {
                withCStrings([Self.retryScript]) { pointers in
                    spar_wv2_set_scripts(page, pointers, 1)
                }
                return
            }
            let bridge = policy.bridgeScript(
                platform: "windows", nativeMenus: false,
                join: identity == .first ? nil : identity,
                post: "(message) => window.chrome.webview.postMessage(message)")
            withCStrings([bridge, Self.retryScript]) { pointers in
                spar_wv2_set_scripts(page, pointers, 2)
            }
        }

        /// Makes the app's own pages ask for Try Again through the message channel rather than
        /// by following ``RemotePolicy/retryLink``, so no navigation has to be cancelled and a
        /// new one begun in its place. A page this doesn't reach still follows the link.
        private static let retryScript = """
            document.addEventListener('click', (event) => {
              const link = event.target instanceof Element
                ? event.target.closest('a[href="\(RemotePolicy.retryLink)"]') : null;
              if (!link) return;
              event.preventDefault();
              window.chrome.webview.postMessage('\(RemotePolicy.retryLink)');
            }, true);
            """

        /// Runs a script in the page, and hands its result to `done` as text.
        package func evaluate(_ script: String, done: @escaping @MainActor (String?) -> Void) {
            guard let page else {
                done(nil)
                return
            }
            let box = Unmanaged.passRetained(CompletionBox(done))
            spar_wv2_evaluate(page, script, Self.completed, box.toOpaque())
        }

        package var title: String {
            guard let raw = spar_win_title(handle) else { return "" }
            defer { spar_free(raw) }
            return String(cString: raw)
        }

        /// The address of the page's current document.
        private var address: URL? {
            guard let page, let raw = spar_wv2_source(page) else { return nil }
            defer { spar_free(raw) }
            return URL(string: String(cString: raw))
        }

        fileprivate func setCookie(_ cookie: DesktopCookie) {
            guard let page else { return }
            spar_wv2_set_cookie(page, DesktopCookie.name, cookie.value, cookie.host)
        }

        fileprivate func removeCookie(_ cookie: DesktopCookie) {
            guard let page else { return }
            spar_wv2_delete_cookie(page, DesktopCookie.name, cookie.host)
        }

        fileprivate func cookies(for url: URL) async -> String {
            guard let page else { return "" }
            return await withCheckedContinuation { (done: CheckedContinuation<String, Never>) in
                let box = Unmanaged.passRetained(
                    CompletionBox({ done.resume(returning: $0 ?? "") }, decodesStrings: false))
                spar_wv2_cookies(page, url.absoluteString, Self.completed, box.toOpaque())
            }
        }

        /// Runs an editing command in the page, as the user's key would.
        fileprivate func edit(_ command: String) {
            guard let page else { return }
            for event in [
                #"{"type":"rawKeyDown","commands":["\#(command)"]}"#, #"{"type":"keyUp"}"#,
            ] {
                let box = Unmanaged.passRetained(CompletionBox({ _ in }, decodesStrings: false))
                spar_wv2_devtools(
                    page, "Input.dispatchKeyEvent", event, Self.completed, box.toOpaque())
            }
        }

        // MARK: RemoteShellWindow

        package func deliver(_ message: [String: Any]) {
            guard app.policy?.isServerPage(address) == true,
                let script = RemotePolicy.deliverScript(message)
            else { return }
            evaluate(script) { _ in }
        }

        package func bringToFront() {
            spar_win_focus(handle)
        }

        /// Asks the window to close, as its close button does: its page leaves first.
        package func close() {
            guard !isClosed else { return }
            spar_win_close(handle)
        }

        package func openPanel(types: [String], allowsMultiple: Bool) async -> [String] {
            Win32FileDialogs.show(
                over: handle, save: false, multiple: allowsMultiple, types: types, name: "")
        }

        package func savePanel(name: String, types: [String]) async -> String? {
            Win32FileDialogs.show(
                over: handle, save: true, multiple: false, types: types, name: name
            )
            .first
        }

        /// Destroys the window at once, without its page leaving.
        fileprivate func destroy() {
            guard !isClosed else { return }
            spar_win_destroy(handle)
        }

        /// Tells the page it's leaving, then runs `done`.
        fileprivate func leave(then done: @escaping @MainActor () -> Void) {
            guard !hasLeft, app.policy?.isServerPage(address) == true,
                let script = RemotePolicy.deliverScript(["leaving": true])
            else {
                hasLeft = true
                return done()
            }
            evaluate(script) { [weak self] _ in
                self?.hasLeft = true
                done()
            }
        }

        /// Whether the web view may load `url`; a page it may not opens outside, if it's one.
        private func decide(_ url: URL?) -> Bool {
            if RemotePolicy.hostLink(url, fromShellPage: showsShellPage) == .retry {
                // The restart navigates, at once for a server that's up, and WebView2 mustn't be
                // asked to load a page from inside the handler that is cancelling a navigation:
                // it can drop the new one, leaving the starting page up for good.
                let app = app
                Task { @MainActor in app.restart() }
                return false
            }
            let decision = RemotePolicy.decide(url, under: app.policy)
            PageServer.trace(
                "window \(number) may load \(url?.absoluteString.prefix(80) ?? "nothing"): \(decision)"
            )
            switch decision {
            case .allow:
                // A web page replaces the app's own.
                if let scheme = url?.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    showsShellPage = false
                }
                return true
            case .openOutside:
                if let url {
                    let service = app.openURL
                    Task { _ = await service.open(url, allowsFiles: false) }
                }
                return false
            case .refuse:
                return false
            }
        }

        private func finish() {
            guard !isClosed else { return }
            isClosed = true
            Self.windows[number] = nil
            if let page {
                spar_wv2_close(page)
            }
            page = nil
            app.didClose(self)
        }

        // MARK: Callbacks

        // WebView2 calls these on the thread that made the page, the main thread. Their pointers
        // cross into the main actor as numbers, and C strings become Swift strings before the hop.

        private static let ready: @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void =
            { context, ok, _ in
                let number = Int(bitPattern: context)
                MainActor.assumeIsolated {
                    guard let window = windows[number] else { return }
                    window.isReady = ok != 0
                    if ok == 0 {
                        StandardError.write(
                            "[Spar] error: WebView2 couldn't make the web view: \(String(cString: spar_wv2_error()))\n"
                        )
                    }
                }
            }

        private static let message:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?)
                -> Void = { context, text, _ in
                    guard let text else { return }
                    let number = Int(bitPattern: context)
                    let posted = String(cString: text)
                    MainActor.assumeIsolated {
                        if posted == RemotePolicy.retryLink, let window = windows[number],
                            window.showsShellPage
                        {
                            let app = window.app
                            Task { @MainActor in app.restart() }
                            return
                        }
                        // WebView2 doesn't say which frame posted here, so only a page showing
                        // the server's own document is heard; the server's page has no frames,
                        // and the bridge is only ever in the top frame.
                        guard let window = windows[number],
                            window.app.policy?.isServerPage(window.address) == true,
                            let message = RemoteBridgeMessage(json: posted)
                        else { return }
                        window.app.windows.received(message, from: window)
                    }
                }

        private static let allows:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Int32 = {
                context, uri in
                let number = Int(bitPattern: context)
                let url = uri.flatMap { URL(string: String(cString: $0)) }
                return MainActor.assumeIsolated { windows[number]?.decide(url) == true ? 1 : 0 }
            }

        /// A link that would open a new window loads in this one if it may.
        private static let newWindow:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void = {
                context, uri in
                let number = Int(bitPattern: context)
                let url = uri.flatMap { URL(string: String(cString: $0)) }
                MainActor.assumeIsolated {
                    guard let window = windows[number], window.decide(url), let url,
                        let page = window.page
                    else { return }
                    window.started(
                        "a link's page", spar_wv2_navigate(page, url.absoluteString))
                }
            }

        /// A link the user followed to a new window opens in the default browser, and the window
        /// stays where it is.
        private static let linkWindow:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void = {
                context, uri in
                let number = Int(bitPattern: context)
                let url = uri.flatMap { URL(string: String(cString: $0)) }
                MainActor.assumeIsolated {
                    guard let window = windows[number] else { return }
                    guard let url = RemotePolicy.outsideLink(url) else {
                        _ = window.decide(url)
                        return
                    }
                    let service = window.app.openURL
                    Task { _ = await service.open(url, allowsFiles: false) }
                }
            }

        private static let titleChanged:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void = {
                context, title in
                let number = Int(bitPattern: context)
                let title = title.map { String(cString: $0) } ?? ""
                MainActor.assumeIsolated {
                    guard let window = windows[number] else { return }
                    // A document without a title of its own is titled by its address.
                    let shown = title.isEmpty || title.contains("://") ? window.defaultTitle : title
                    spar_win_set_title(window.handle, shown)
                }
            }

        private static let navigationFailed:
            @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void = { context, status in
                let number = Int(bitPattern: context)
                MainActor.assumeIsolated {
                    guard let window = windows[number], let policy = window.app.policy else {
                        return
                    }
                    let retriesClosure =
                        if case .closure = window.app.launch.source { true } else { false }
                    window.showShellPage(
                        RemotePolicy.unreachablePage(
                            app: window.app.name, server: policy.server,
                            problem: Win32RemoteApplication.describe(status),
                            retriesClosure: retriesClosure))
                }
            }

        private static let navigationEnded:
            @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void = {
                context, ok, status in
                let number = Int(bitPattern: context)
                MainActor.assumeIsolated {
                    PageServer.trace(
                        "window \(number) navigation ended: ok \(ok), status \(status)")
                }
            }

        private static let processFailed: @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void =
            { _, kind in
                MainActor.assumeIsolated {
                    StandardError.write("[Spar] error: a WebView2 process failed (kind \(kind))\n")
                }
            }

        private static let completed:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void = {
                context, json in
                guard let context else { return }
                let json = json.map { String(cString: $0) }
                let address = UInt(bitPattern: context)
                MainActor.assumeIsolated {
                    guard let raw = UnsafeRawPointer(bitPattern: address) else { return }
                    let box = Unmanaged<CompletionBox>.fromOpaque(raw).takeRetainedValue()
                    box.done(box.decodesStrings ? json.flatMap(CompletionBox.text) : json)
                }
            }

        // MARK: Messages

        private static let procedure:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32, UInt, Int,
                UnsafeMutablePointer<Int32>?
            ) -> Int = { context, _, message, wparam, _, handled in
                // Every message also goes on to Windows' default handling, unless it's handled.
                let number = Int(bitPattern: context)
                let answer = MainActor.assumeIsolated { () -> Int? in
                    guard let window = windows[number] else { return nil }
                    switch message {
                    case UInt32(SPAR_WM_QUERYENDSESSION):
                        // The app never holds the session open; it quits on WM_ENDSESSION.
                        return 1
                    case UInt32(SPAR_WM_ENDSESSION):
                        // wParam is TRUE when the session is ending, and FALSE when another app
                        // kept it open.
                        if wparam != 0 {
                            window.app.sessionEnding()
                        }
                        return 0
                    case UInt32(SPAR_WM_SIZE):
                        if let page = window.page { spar_wv2_fit(page) }
                    case UInt32(SPAR_WM_SETFOCUS):
                        if let page = window.page { spar_wv2_focus(page) }
                    case UInt32(SPAR_WM_ACTIVATE):
                        // The low word is WA_INACTIVE (0) when the window stops being active.
                        window.app.windows.keyChanged(window, isKey: wparam & 0xFFFF != 0)
                    case UInt32(SPAR_WM_SETTINGCHANGE):
                        spar_win_follow_theme(window.handle)
                    case UInt32(SPAR_WM_CLOSE) where !window.hasLeft:
                        // The page leaves first, so the session lets the window go at once; the
                        // window closes once it has.
                        window.leave { [weak window] in
                            guard let window else { return }
                            spar_win_destroy(window.handle)
                        }
                        return 0
                    case UInt32(SPAR_WM_DESTROY):
                        window.finish()
                    default:
                        break
                    }
                    return nil
                }
                // A message Swift answers carries its result; any other goes on to Windows'
                // default handling.
                guard let answer else { return 0 }
                handled?.pointee = 1
                return answer
            }
    }

    extension Win32RemoteApplication {
        /// What a WebView2 error status means, in words.
        static func describe(_ status: Int32) -> String {
            switch status {
            case 6: "the server is unreachable"
            case 7: "the connection timed out"
            case 9: "the connection was aborted"
            case 10: "the connection was reset"
            case 11: "the network is disconnected"
            case 12: "the connection was refused"
            case 13: "the server's name couldn't be found"
            case 1, 2, 3, 4, 5: "the server's certificate isn't valid"
            default: "WebView2 error \(status)"
            }
        }
    }
#endif
