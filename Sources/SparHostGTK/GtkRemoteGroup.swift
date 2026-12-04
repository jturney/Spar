// An app's RemoteWindowGroup on Linux: GTK windows with WebKitGTK web views on a Spar server's
// page, beside the app's own, whose session sends the menus the app splices its own into, and
// nothing of the server's app's code in this process.

#if os(Linux)
    import CGtk
    import Foundation
    import SparCore
    import SparMenus
    import SparNative

    /// The windows of an app's `RemoteWindowGroup`, which show a Spar server's app.
    ///
    /// Each window loads the server's page, signs in on the server's own pages as a browser does,
    /// and goes nowhere else: other links open in the user's browser. When the server can't be
    /// reached, it says so, with a button that tries again. The server's pages get a bridge to the
    /// app, `window.sparDesktop`, through which the session sends its menu bar, which the app
    /// shows with its own commands spliced in while one of these windows is active, and asks for
    /// more windows, each of which joins the session; the app tells the session which window is
    /// active and which command the user chose.
    ///
    /// The server's address is fixed, or comes from a closure, while the first window shows a
    /// starting page (``RemoteLaunch``). The app's quit tells every page it's leaving before its
    /// quit handlers run (``QuitCoordinator``).
    ///
    /// The windows' web views share a web context of their own, apart from the default one the
    /// app's own windows use and where the `app` scheme is registered, so a server's page can't
    /// reach the app's pages or what they serve. The windows keep the default network session,
    /// so the session's cookies, the desktop cookie among them, stay shared among them.
    @MainActor
    package final class GtkRemoteGroup {
        /// The app's name, which the shell's own pages show.
        package let name: String
        /// The windows' title until the page sets one.
        package let title: String
        /// Where the server is, and whether that's known yet.
        package let launch: RemoteLaunch
        /// Where the web views may go; `nil` until the server's address is known.
        package var policy: RemotePolicy? { launch.policy }
        package let windows: RemoteWindows<GtkRemoteWindow>
        /// Signs a window in through the default browser, with a listener on the loopback
        /// address for the callback. The browser is opened through ``openURL``, so a test that
        /// replaces its `launch` stands in for it.
        package let signIn: RemoteSignIn
        /// The size the first window opens at the first time, from the scene's `.defaultSize`.
        package let defaultSize: Size?
        package private(set) weak var application: GtkDesktopApplication?
        /// Opens the links a page opens outside the app, and the URLs its session asks for; tests
        /// replace its `launch` to watch it instead.
        package let openURL: OpenURLService
        fileprivate let gtkApplication: UnsafeMutableRawPointer
        private let quitCoordinator: QuitCoordinator
        fileprivate let menuBar: GtkMenuBar
        private let hasSettings: Bool

        /// The window the group starts with.
        package var firstWindow: GtkRemoteWindow { windows.windows[0] }

        init(
            name: String, scene: any RemoteWindowGroupProtocol, defaultSize: Size?,
            application: GtkDesktopApplication
        ) {
            self.name = name
            title = scene.remoteTitle ?? name
            self.defaultSize = defaultSize
            self.application = application
            gtkApplication = application.application
            openURL = application.openURL
            quitCoordinator = application.quitCoordinator
            menuBar = application.menuBar
            hasSettings = application.scenes.settings != nil
            launch = RemoteLaunch(scene.remoteServer, allowedOrigins: scene.remoteAllowedNavigation)
            // The windows' callbacks reach the group through a box, set once it exists.
            let owner = GtkRemoteOwner()
            let browser = application.openURL
            signIn = RemoteSignIn(appName: name) {
                try LoopbackSignInSession { url in await browser.open(url, allowsFiles: false) }
            }
            windows = RemoteWindows(
                openURL: application.openURL,
                makeWindow: { identity, group, title in
                    guard let remote = owner.group else { return nil }
                    let window = GtkRemoteWindow(
                        remote: remote, join: identity, group: group, title: title)
                    window.show()
                    return window
                },
                showMenus: { bar in owner.group?.sessionSent(bar) },
                // Linux draws the menu bar itself, so the page never asks.
                perform: { _, _ in },
                signIn: { path, window in owner.group?.beginSignIn(path: path, in: window) })
            owner.group = self
            launch.restart = { owner.group?.restart() }
            launch.beginSignIn = { owner.group?.signInAgain() }
            launch.observe { state in owner.group?.launchChanged(state) }
        }

        /// Opens the first window and starts the server, or loads its fixed address: the window
        /// shows the starting page while the server's closure runs, then the server's page, or
        /// why it couldn't start.
        package func open() {
            guard windows.windows.isEmpty else { return }
            let first = GtkRemoteWindow(remote: self, join: nil, group: nil, title: title)
            windows.add(first)
            first.present()
            // The new window is the one the user is looking at: the session's menus own the bar.
            menuBar.showsSession = true
            launch.start()
        }

        /// Starts again, as Try Again or ``RemoteLaunch/restart`` asks: every page leaves, the
        /// windows the session opened close, as when a session ends, and the first window starts
        /// over.
        package func restart() {
            guard !quitCoordinator.isQuitting else { return }
            signIn.stop()
            leaveAll { [self] in
                guard !quitCoordinator.isQuitting, let first = windows.windows.first else { return }
                for window in windows.windows where window !== first {
                    window.close()
                }
                first.identity = .first
                launch.start()
            }
        }

        // MARK: Signing in

        /// The server's sign-in page asked, from `window`, to sign in through the default
        /// browser: the window waits, and loads the server's completion when the callback comes.
        fileprivate func beginSignIn(path: String, in window: GtkRemoteWindow) {
            guard !quitCoordinator.isQuitting, let policy else { return }
            launch.signInPath = path
            signIn.begin(path: path, server: policy.server, in: window)
        }

        /// The app's own "Sign In Again": from the active window, or the first, at the sign-in
        /// page the server last named; nothing before it has named one.
        fileprivate func signInAgain() {
            guard let path = launch.signInPath else { return }
            guard let window = windows.key ?? windows.windows.first else { return }
            beginSignIn(path: path, in: window)
        }

        private func launchChanged(_ state: RemoteLaunch.State) {
            // A closure that returns once the app is quitting, or its windows are gone, changes
            // nothing.
            guard !quitCoordinator.isQuitting, let first = windows.windows.first else { return }
            switch state {
            case .starting:
                first.showShellPage(RemotePolicy.startingPage(app: name))
            case .failed(let problem):
                first.showShellPage(
                    RemotePolicy.cantStartPage(
                        app: name, problem: problem, opensSettings: hasSettings))
            case .ready:
                let cookie = launch.cookie
                Task { @MainActor in
                    if let cookie { await setCookie(cookie) }
                    // A restart while the cookie was being set has moved on.
                    guard launch.state == state, !quitCoordinator.isQuitting else { return }
                    first.installBridge()
                    first.load()
                }
            }
        }

        /// The session sent its menu bar: converted once, it's what the app shows while one of
        /// these windows is active.
        package func sessionSent(_ bar: RemoteMenuBar) {
            menuBar.sessionMenus = bar.layout { [weak self] id in
                self?.windows.choose(id)
            }
        }

        /// Loads the server's page in the first window.
        package func load() {
            firstWindow.load()
        }

        /// Runs a script in the first window's page, and hands its result to `done` as text.
        package func evaluate(_ script: String, done: @escaping @MainActor (String?) -> Void) {
            firstWindow.evaluate(script, done: done)
        }

        /// The first window's web view's user agent.
        package var userAgent: String { firstWindow.userAgent }

        /// The address the first window's web view shows.
        package var address: URL? { firstWindow.address }

        /// The first window's title.
        package var windowTitle: String { firstWindow.title }

        /// Closes every window at once, as the app quits.
        package func close() {
            for window in windows.windows {
                window.destroy()
            }
        }

        fileprivate func didClose(_ window: GtkRemoteWindow) {
            signIn.windowClosed(window)
            windows.remove(window)
            application?.remoteWindowClosed()
        }

        /// The quit's first step: every page leaves, and the secret's cookie goes, best effort.
        func leaveForQuit(then done: @escaping @MainActor () -> Void) {
            signIn.stop()
            if let cookie = launch.cookie {
                Task { @MainActor in await removeCookie(cookie) }
            }
            leaveAll(then: done)
        }

        /// The remote window that is the application's active window, if one is.
        package var activeWindow: GtkRemoteWindow? {
            let active = spar_application_active_window(gtkApplication)
            return windows.windows.first { $0.window == active }
        }

        // MARK: The desktop cookie

        /// Puts `cookie` in the store every remote window's web view shares, as a session
        /// cookie, so it goes with every request to its host, the WebSocket's upgrade included.
        package func setCookie(_ cookie: DesktopCookie) async {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let box = Unmanaged.passRetained(RemoteEvaluation({ _ in done.resume() }))
                spar_cookie_add(
                    DesktopCookie.name, cookie.value, cookie.host,
                    { source, result, data in
                        guard let data else { return }
                        _ = spar_cookie_add_finish(
                            UnsafeMutableRawPointer(source), UnsafeMutableRawPointer(result))
                        RemoteEvaluation.finish(data, with: nil)
                    }, box.toOpaque())
            }
        }

        /// Removes `cookie` from the shared store.
        package func removeCookie(_ cookie: DesktopCookie) async {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let box = Unmanaged.passRetained(RemoteEvaluation({ _ in done.resume() }))
                spar_cookie_delete(
                    DesktopCookie.name, cookie.value, cookie.host,
                    { source, result, data in
                        guard let data else { return }
                        _ = spar_cookie_delete_finish(
                            UnsafeMutableRawPointer(source), UnsafeMutableRawPointer(result))
                        RemoteEvaluation.finish(data, with: nil)
                    }, box.toOpaque())
            }
        }

        /// The cookies the shared store would send to `url`, a line each, as
        /// `name=value domain=<host> httponly=<0|1> session=<0|1> samesite=<0|1|2>`; for tests.
        package func cookies(for url: URL) async -> String {
            await withCheckedContinuation { (done: CheckedContinuation<String, Never>) in
                let box = Unmanaged.passRetained(
                    RemoteEvaluation({ text in done.resume(returning: text ?? "") }))
                spar_cookies_get(
                    url.absoluteString,
                    { source, result, data in
                        guard let data else { return }
                        let raw = spar_cookies_get_finish(
                            UnsafeMutableRawPointer(source), UnsafeMutableRawPointer(result))
                        let text = raw.map { String(cString: $0) }
                        g_free(raw)
                        RemoteEvaluation.finish(data, with: text)
                    }, box.toOpaque())
            }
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
    }

    /// The group, for callbacks made before it exists.
    @MainActor
    private final class GtkRemoteOwner {
        weak var group: GtkRemoteGroup?
    }

    /// One window of a ``GtkRemoteGroup``: a GTK window with a web view on the server's page.
    @MainActor
    package final class GtkRemoteWindow: RemoteShellWindow {
        /// Each live window, by its web view and by its GTK window, for the signals.
        private static var byView: [UnsafeMutableRawPointer: GtkRemoteWindow] = [:]
        private static var byWindow: [UnsafeMutableRawPointer: GtkRemoteWindow] = [:]

        package let window: UnsafeMutableRawPointer
        /// The `WebKitWebView`.
        package let webView: UnsafeMutableRawPointer
        package var identity: RemoteWindowIdentity
        /// The window group it shows; `nil` for the first window.
        package let group: String?
        private let defaultTitle: String
        private unowned let remote: GtkRemoteGroup
        /// Whether the page has been told it's leaving, so the window may close.
        private var hasLeft = false
        private var isDestroyed = false
        /// Whether it shows a page the app made itself, whose links to the app's own actions it
        /// follows; the server's pages can't.
        private var showsShellPage = false
        /// Whether it saves its size as its group's, which its first window does.
        private let autosaves: Bool

        fileprivate init(
            remote: GtkRemoteGroup, join: RemoteWindowIdentity?, group: String?, title: String
        ) {
            self.remote = remote
            // The first window of a group opens where the user left it, and saves where it was.
            autosaves = !remote.windows.windows.contains { $0.group == group }
            identity = join ?? .first
            self.group = group
            defaultTitle = title
            #if DEBUG
                let inspectable: gboolean = 1
            #else
                let inspectable: gboolean = 0
            #endif
            // A web view on the remote context, where the app's own scheme isn't registered.
            guard let view = spar_remote_web_view_new(inspectable),
                let window = spar_window_new(remote.gtkApplication)
            else {
                fatalError("GTK couldn't make a window with a web view")
            }
            webView = view
            self.window = window
            // The server describes the session as a desktop app's by it.
            let token = RemotePolicy.userAgentToken.split(separator: "/")
            spar_web_view_add_user_agent(view, String(token[0]), String(token[1]))
            // A window the page asks for is decided as a link is: it loads here if it may, and
            // otherwise opens outside.
            spar_web_view_allow_scripted_windows(view)
            Self.byView[view] = self
            Self.byWindow[window] = self
            spar_signal_connect(
                spar_web_view_content_manager(view), "script-message-received::spar",
                unsafeBitCast(Self.messageReceived, to: GCallback.self), view)
            spar_signal_connect(
                view, "decide-policy", unsafeBitCast(Self.decidePolicy, to: GCallback.self), view)
            // A window the page's script asks for comes here, not to "decide-policy".
            spar_signal_connect(
                view, "create", unsafeBitCast(Self.create, to: GCallback.self), view)
            spar_signal_connect(
                view, "load-failed", unsafeBitCast(Self.loadFailed, to: GCallback.self), view)
            spar_signal_connect(
                view, "notify::title", unsafeBitCast(Self.titleChanged, to: GCallback.self), view)
            spar_signal_connect(
                window, "notify::is-active", unsafeBitCast(Self.activeChanged, to: GCallback.self),
                window)
            spar_signal_connect(
                window, "close-request", unsafeBitCast(Self.closeRequested, to: GCallback.self),
                window)
            spar_signal_connect(
                window, "destroy", unsafeBitCast(Self.destroyed, to: GCallback.self), window)
            installBridge()
        }

        /// Shows the window, and loads the server's page in it.
        package func show() {
            present()
            load()
        }

        /// The key its group's first window's size is saved under.
        private var placementKey: String {
            group.map { "Spar remote \($0)" } ?? "Spar remote"
        }

        /// Shows the window.
        fileprivate func present() {
            spar_window_show_menubar(window)
            let size =
                (autosaves ? remote.application?.placements[placementKey] : nil)
                ?? SavedWindowPlacement(
                    group == nil
                        ? remote.defaultSize ?? Size(width: 1100, height: 760)
                        : Size(width: 800, height: 640))
            if size.isMaximized {
                spar_window_maximize(window)
            }
            spar_window_show(window, webView, defaultTitle, Int32(size.width), Int32(size.height))
        }

        /// Saves the size the window has, as its group's, while it still has it.
        private func savePlacement() {
            guard autosaves else { return }
            var width: Int32 = 0
            var height: Int32 = 0
            spar_window_default_size(window, &width, &height)
            remote.application?.placements[placementKey] = SavedWindowPlacement(
                width: Int(width), height: Int(height),
                isMaximized: spar_window_is_maximized(window) != 0)
        }

        /// Loads the server's page, once its address is known.
        package func load() {
            guard let policy = remote.policy else { return }
            hasLeft = false
            showsShellPage = false
            spar_web_view_load(webView, policy.server.absoluteString)
        }

        /// Loads an address of the server's, as the sign-in's completion is.
        package func load(_ url: URL) {
            hasLeft = false
            showsShellPage = false
            spar_web_view_load(webView, url.absoluteString)
        }

        /// Shows a page the app made itself, such as the starting page.
        package func showShellPage(_ html: String) {
            showsShellPage = true
            spar_web_view_load_html(webView, html)
        }

        /// Gives the server's pages the bridge, once the server's address is known; it posts
        /// through the web view's "spar" message handler.
        fileprivate func installBridge() {
            guard let policy = remote.policy else {
                spar_web_view_set_scripts(webView, nil, 0)
                return
            }
            let bridge = policy.bridgeScript(
                platform: "linux", nativeMenus: true,
                join: identity == .first ? nil : identity,
                post: "(message) => window.webkit.messageHandlers.spar.postMessage(message)")
            withCStrings([bridge]) { pointers in
                spar_web_view_set_scripts(webView, pointers, 1)
            }
        }

        /// Runs a script in the page, and hands its result to `done` as text.
        package func evaluate(_ script: String, done: @escaping @MainActor (String?) -> Void) {
            let box = Unmanaged.passRetained(RemoteEvaluation(done))
            spar_evaluate(
                webView, script,
                { source, result, data in
                    guard let data else { return }
                    let raw = spar_evaluate_finish(
                        UnsafeMutableRawPointer(source), UnsafeMutableRawPointer(result))
                    let text = raw.map { String(cString: $0) }
                    g_free(raw)
                    let address = UInt(bitPattern: data)
                    MainActor.assumeIsolated {
                        guard let data = UnsafeRawPointer(bitPattern: address) else { return }
                        Unmanaged<RemoteEvaluation>.fromOpaque(data).takeRetainedValue().done(text)
                    }
                }, box.toOpaque())
        }

        /// The web view's user agent.
        package var userAgent: String {
            spar_web_view_user_agent(webView).map { String(cString: $0) } ?? ""
        }

        /// The address the web view shows.
        package var address: URL? {
            spar_web_view_uri(webView).flatMap { URL(string: String(cString: $0)) }
        }

        package var title: String {
            spar_window_title(window).map { String(cString: $0) } ?? ""
        }

        package func edit(_ command: String) {
            spar_web_view_edit(webView, command)
        }

        // MARK: RemoteShellWindow

        package func deliver(_ message: [String: Any]) {
            guard remote.policy?.isServerPage(address) == true,
                let script = RemotePolicy.deliverScript(message)
            else { return }
            evaluate(script) { _ in }
        }

        package func bringToFront() {
            spar_window_present(window)
        }

        /// The window became active or stopped being: the session learns which window is key,
        /// and while this one is active the session's menus own the bar.
        package func activeChanged(_ isActive: Bool) {
            remote.windows.keyChanged(self, isKey: isActive)
            if isActive {
                remote.menuBar.showsSession = true
            }
        }

        /// Asks the window to close, as its close button does: its page leaves first.
        package func close() {
            guard !isDestroyed else { return }
            spar_window_close(window)
        }

        package func openPanel(types: [String], allowsMultiple: Bool) async -> [String] {
            await GtkFileDialogs.open(over: window, types: types, allowsMultiple: allowsMultiple)
        }

        package func savePanel(name: String, types: [String]) async -> String? {
            await GtkFileDialogs.save(over: window, name: name, types: types)
        }

        /// Destroys the window at once, without its page leaving.
        fileprivate func destroy() {
            guard !isDestroyed else { return }
            spar_window_destroy(window)
        }

        /// Tells the page it's leaving, then runs `done`.
        fileprivate func leave(then done: @escaping @MainActor () -> Void) {
            guard !hasLeft, remote.policy?.isServerPage(address) == true,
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

        // MARK: Signals

        // GTK calls these on the main thread. Their pointers cross into the main actor as
        // addresses, which are Sendable, and C strings become Swift strings before the hop.

        private static func window(viewAt address: UInt) -> GtkRemoteWindow? {
            UnsafeMutableRawPointer(bitPattern: address).flatMap { byView[$0] }
        }

        private static func window(windowAt address: UInt) -> GtkRemoteWindow? {
            UnsafeMutableRawPointer(bitPattern: address).flatMap { byWindow[$0] }
        }

        private static let messageReceived:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> Void = { _, value, view in
                guard let value, let view, let raw = spar_js_string(value) else { return }
                let text = String(cString: raw)
                g_free(raw)
                let address = UInt(bitPattern: view)
                MainActor.assumeIsolated {
                    // WebKitGTK doesn't say which frame posted, so only a web view showing the
                    // server's own page is heard; the server's page has no frames, and the
                    // bridge is only ever in the top frame.
                    guard let window = window(viewAt: address),
                        window.remote.policy?.isServerPage(window.address) == true,
                        let message = RemoteBridgeMessage(json: text)
                    else { return }
                    window.remote.windows.received(message, from: window)
                }
            }

        private static let decidePolicy:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, UnsafeMutableRawPointer?
            ) -> gboolean = { _, decision, type, view in
                // Only navigations are decided here; responses keep WebKit's own handling.
                guard let decision, let view, let raw = spar_decision_uri(decision, type) else {
                    return 0
                }
                let url = URL(string: String(cString: raw))
                let inWindow = spar_decision_is_navigation(type) != 0
                let address = UInt(bitPattern: view)
                // A link the user followed to a new window opens in the default browser, and the
                // window stays where it is, even for the server's own address.
                if spar_decision_is_link_window(decision, type) != 0 {
                    MainActor.assumeIsolated {
                        window(viewAt: address)?.openLink(url)
                    }
                    spar_decide(decision, 0)
                    return 1
                }
                let allowed = MainActor.assumeIsolated { () -> Bool in
                    guard let window = window(viewAt: address) else { return false }
                    let allowed = window.decide(url)
                    // A link that would open a new window loads in this one if it may.
                    if allowed, !inWindow, let url {
                        spar_web_view_load(window.webView, url.absoluteString)
                    }
                    return allowed && inWindow
                }
                spar_decide(decision, allowed ? 1 : 0)
                return 1
            }

        /// A new window the page's script asked for: none is made; it loads here if it may, and
        /// otherwise opens outside.
        private static let create:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> UnsafeMutableRawPointer? = { _, action, view in
                guard let action, let view, let raw = spar_navigation_action_uri(action) else {
                    return nil
                }
                let url = URL(string: String(cString: raw))
                let address = UInt(bitPattern: view)
                let isLink = spar_navigation_action_is_link(action) != 0
                MainActor.assumeIsolated {
                    // A link the user followed opens outside, as from "decide-policy".
                    if isLink {
                        window(viewAt: address)?.openLink(url)
                        return
                    }
                    guard let window = window(viewAt: address), window.decide(url), let url
                    else { return }
                    spar_web_view_load(window.webView, url.absoluteString)
                }
                return nil
            }

        private static let loadFailed:
            @convention(c) (
                UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?, UnsafeMutableRawPointer?,
                UnsafeMutableRawPointer?
            ) -> gboolean = { _, _, _, error, view in
                guard let error, let view, spar_error_is_cancellation(error) == 0 else { return 0 }
                let problem = String(cString: spar_error_message(error))
                let address = UInt(bitPattern: view)
                MainActor.assumeIsolated { window(viewAt: address)?.showUnreachable(problem) }
                return 1
            }

        private static let titleChanged:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> Void = { _, _, view in
                guard let view else { return }
                let title = spar_web_view_title(view).map { String(cString: $0) } ?? ""
                let address = UInt(bitPattern: view)
                MainActor.assumeIsolated {
                    guard let window = window(viewAt: address) else { return }
                    spar_window_set_title(
                        window.window, title.isEmpty ? window.defaultTitle : title)
                }
            }

        private static let activeChanged:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> Void = { _, _, data in
                let address = data.map { UInt(bitPattern: $0) }
                MainActor.assumeIsolated {
                    guard let address, let window = window(windowAt: address) else { return }
                    window.activeChanged(spar_window_is_active(window.window) != 0)
                }
            }

        /// The window's close button, or a request to close it: the page leaves first, then the
        /// window closes.
        private static let closeRequested:
            @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> gboolean = {
                _, data in
                let address = data.map { UInt(bitPattern: $0) }
                return MainActor.assumeIsolated { () -> gboolean in
                    guard let address, let window = window(windowAt: address) else { return 0 }
                    window.savePlacement()
                    guard !window.hasLeft else { return 0 }
                    // GTK ignores a close asked for while it asks this, so a page that has left
                    // at once, as one that isn't the server's does, lets this close go on.
                    let leaving = Leaving()
                    window.leave { [weak window] in
                        guard leaving.isAsking else {
                            if let window { spar_window_close(window.window) }
                            return
                        }
                        leaving.hasLeft = true
                    }
                    leaving.isAsking = false
                    return leaving.hasLeft ? 0 : 1  // 1: not yet.
                }
            }

        private static let destroyed:
            @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = {
                _, data in
                let address = data.map { UInt(bitPattern: $0) }
                MainActor.assumeIsolated {
                    guard let address, let window = window(windowAt: address) else { return }
                    window.isDestroyed = true
                    byWindow[window.window] = nil
                    byView[window.webView] = nil
                    window.remote.didClose(window)
                }
            }

        // MARK: Navigation

        /// Opens a link the user followed to a new window in the default browser; one that is not
        /// a web page or a mail link is decided as any navigation is.
        private func openLink(_ url: URL?) {
            guard let url = RemotePolicy.outsideLink(url) else {
                _ = decide(url)
                return
            }
            let service = remote.openURL
            Task { _ = await service.open(url, allowsFiles: false) }
        }

        /// Whether the web view may load `url`; a page it may not opens outside, if it's one.
        private func decide(_ url: URL?) -> Bool {
            switch RemotePolicy.hostLink(url, fromShellPage: showsShellPage) {
            case .retry:
                remote.restart()
                return false
            case .settings:
                _ = remote.application?.openSettings()
                return false
            case .cancel:
                // Shows a page, so it waits for the handler that is cancelling this navigation.
                let remote = remote
                Task { @MainActor in remote.signIn.cancel() }
                return false
            case nil:
                break
            }
            switch RemotePolicy.decide(url, under: remote.policy) {
            case .allow:
                // A web page replaces the app's own.
                if let scheme = url?.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    showsShellPage = false
                }
                return true
            case .openOutside:
                if let url {
                    let service = remote.openURL
                    Task { _ = await service.open(url, allowsFiles: false) }
                }
                return false
            case .refuse:
                return false
            }
        }

        private func showUnreachable(_ problem: String) {
            guard let policy = remote.policy else { return }
            let retriesClosure = if case .closure = remote.launch.source { true } else { false }
            showShellPage(
                RemotePolicy.unreachablePage(
                    app: remote.name, server: policy.server, problem: problem,
                    retriesClosure: retriesClosure))
        }
    }

    /// Whether a window's page left while GTK was still asking whether the window may close.
    @MainActor
    private final class Leaving {
        var isAsking = true
        var hasLeft = false
    }

    /// A script's completion, kept until WebKit calls back.
    private final class RemoteEvaluation {
        let done: @MainActor (String?) -> Void

        init(_ done: @escaping @MainActor (String?) -> Void) {
            self.done = done
        }

        /// Hands `text` to the completion `data` holds, on the main actor, and lets it go.
        static func finish(_ data: UnsafeMutableRawPointer, with text: String?) {
            let address = UInt(bitPattern: data)
            MainActor.assumeIsolated {
                guard let data = UnsafeRawPointer(bitPattern: address) else { return }
                Unmanaged<RemoteEvaluation>.fromOpaque(data).takeRetainedValue().done(text)
            }
        }
    }
#endif
