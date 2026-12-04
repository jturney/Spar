// An app's RemoteWindowGroup on macOS: windows with web views on a Spar server's page, beside
// the app's own, whose session sends the menus the app splices its own into, and nothing of the
// server's app's code in this process.

#if os(macOS)
    import AppKit
    import SparCore
    import SparMenus
    import SparNative
    import WebKit

    /// The windows of an app's `RemoteWindowGroup`, which show a Spar server's app.
    ///
    /// Each window loads the server's page, signs in on the server's own pages as a browser does,
    /// and goes nowhere else: other links open in the user's browser. When the server can't be
    /// reached, it says so, with a button that tries again. The server's pages get a bridge to the
    /// app, `window.sparDesktop`, through which the session sends its menu bar, which the app
    /// shows with its own commands spliced in while one of these windows is key, and asks for
    /// more windows, each of which joins the session; the app tells the session which window is
    /// key and which command the user chose.
    ///
    /// The server's address is fixed, or comes from a closure, while the first window shows a
    /// starting page (``RemoteLaunch``). The app's quit tells every page it's leaving before its
    /// quit handlers run (``QuitCoordinator``).
    ///
    /// Each window has a web view configuration of its own, with no handler for the `app` scheme
    /// the app's own windows load from, so a server's page can't reach the app's pages or what
    /// they serve.
    @MainActor
    package final class RemoteGroup {
        /// The app's name, which the shell's own pages show.
        package let name: String
        /// The windows' title until the page sets one.
        package let title: String
        /// Where the server is, and whether that's known yet.
        package let launch: RemoteLaunch
        /// Where the web views may go; `nil` until the server's address is known.
        package var policy: RemotePolicy? { launch.policy }
        package let windows: RemoteWindows<RemoteWindow>
        /// Signs a window in through the system's authentication session, which a test replaces
        /// through its `makeSession` so no real session or passkey is involved.
        package let signIn: RemoteSignIn
        /// The window the sign-in runs over: the one that asked, as its presentation anchor.
        fileprivate weak var signInWindow: RemoteWindow?
        /// The size the first window opens at the first time, from the scene's `.defaultSize`.
        package let defaultSize: Size?
        package private(set) weak var application: DesktopApplication?
        /// Whether windows appear on screen; tests keep them offscreen.
        fileprivate let showsWindows: Bool
        fileprivate let openURL: OpenURLService
        private let quitCoordinator: QuitCoordinator
        fileprivate let menuBar: MenuBar
        private let hasSettings: Bool

        /// The window the group starts with.
        package var firstWindow: RemoteWindow { windows.windows[0] }

        init(
            name: String, scene: any RemoteWindowGroupProtocol, defaultSize: Size?,
            application: DesktopApplication
        ) {
            self.name = name
            title = scene.remoteTitle ?? name
            self.defaultSize = defaultSize
            self.application = application
            showsWindows = application.showsWindows
            openURL = application.openURL
            quitCoordinator = application.quitCoordinator
            menuBar = application.menuBar
            hasSettings = application.scenes.settings != nil
            launch = RemoteLaunch(scene.remoteServer, allowedOrigins: scene.remoteAllowedNavigation)
            // The windows' callbacks reach the group through a box, set once it exists.
            let owner = Owner()
            signIn = RemoteSignIn(appName: name) {
                guard let group = owner.group else { throw SystemSignInSession.Unavailable() }
                return group.systemSession()
            }
            windows = RemoteWindows(
                openURL: application.openURL,
                makeWindow: { identity, group, title in
                    guard let remote = owner.group else { return nil }
                    let window = RemoteWindow(
                        remote: remote, join: identity, group: group, title: title)
                    window.load()
                    if remote.showsWindows {
                        window.window.makeKeyAndOrderFront(nil)
                    }
                    return window
                },
                showMenus: { bar in owner.group?.sessionSent(bar) },
                // macOS draws the menu bar itself, so the page never asks.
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
            let first = RemoteWindow(remote: self, join: nil, group: nil, title: title)
            windows.add(first)
            if showsWindows {
                first.window.makeKeyAndOrderFront(nil)
            }
            launch.start()
        }

        /// Starts again, as Try Again or ``RemoteLaunch/restart`` asks: every page leaves, the
        /// windows the session opened close, as when a session ends, and the first window starts
        /// over.
        package func restart() {
            guard !quitCoordinator.isQuitting else { return }
            signIn.stop()
            leaveAll { [self] in
                guard !quitCoordinator.isQuitting, let first = windows.windows.first
                else { return }
                for window in windows.windows where window !== first {
                    window.close()
                }
                first.identity = .first
                launch.start()
            }
        }

        // MARK: Signing in

        /// The server's sign-in page asked, from `window`, to sign in through the system's
        /// browser: the window waits, and loads the server's completion when the callback comes.
        fileprivate func beginSignIn(path: String, in window: RemoteWindow) {
            guard !quitCoordinator.isQuitting, let policy else { return }
            launch.signInPath = path
            signInWindow = window
            signIn.begin(path: path, server: policy.server, in: window)
        }

        /// The app's own "Sign In Again": from the key window, or the first, at the sign-in page
        /// the server last named; nothing before it has named one.
        fileprivate func signInAgain() {
            guard let path = launch.signInPath else { return }
            guard let window = windows.key ?? windows.windows.first else { return }
            beginSignIn(path: path, in: window)
        }

        /// The authentication session an attempt runs in: the app's scheme for the callback, the
        /// user's own browser sessions and passkeys, and the window that asked as its anchor.
        fileprivate func systemSession() -> any RemoteSignInSession {
            SystemSignInSession(
                scheme: RemoteSignIn.callbackScheme(bundleIdentifier: Bundle.main.bundleIdentifier),
                anchor: signInWindow?.window)
        }

        private func launchChanged(_ state: RemoteLaunch.State) {
            // A closure that returns once the app is quitting, or its windows are gone, changes
            // nothing.
            guard !quitCoordinator.isQuitting, let first = windows.windows.first
            else { return }
            switch state {
            case .starting:
                first.showShellPage(RemotePolicy.startingPage(app: name))
            case .failed(let problem):
                first.showShellPage(
                    RemotePolicy.cantStartPage(
                        app: name, problem: problem,
                        opensSettings: hasSettings))
            case .ready:
                let cookie = launch.cookie
                Task { @MainActor in
                    if let cookie { await setCookie(cookie) }
                    // A restart while the cookie was being set has moved on.
                    guard launch.state == state, !quitCoordinator.isQuitting else {
                        return
                    }
                    first.installBridge()
                    first.load()
                }
            }
        }

        /// The session sent its menu bar: converted once, it's what the app shows while one of
        /// these windows is key.
        private func sessionSent(_ bar: RemoteMenuBar) {
            menuBar.sessionMenus = bar.layout { [weak self] id in
                self?.windows.choose(id)
            }
        }

        // MARK: The desktop cookie

        /// The cookie store every window's web view shares: the default website data store's.
        private static var cookieStore: WKHTTPCookieStore {
            WKWebsiteDataStore.default().httpCookieStore
        }

        /// Puts `cookie` in the store the windows' web views share, as a session cookie, so it
        /// goes with every request to its host, the WebSocket's upgrade included.
        package func setCookie(_ cookie: DesktopCookie) async {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: DesktopCookie.name,
                .value: cookie.value,
                .domain: cookie.host,
                .path: "/",
                .discard: "TRUE",
                HTTPCookiePropertyKey("HttpOnly"): "TRUE",
            ]
            properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict.rawValue
            guard let made = HTTPCookie(properties: properties) else { return }
            await Self.cookieStore.setCookie(made)
        }

        /// Removes `cookie` from the store, if it's there.
        package func removeCookie(_ cookie: DesktopCookie) async {
            let store = Self.cookieStore
            for stored in await store.allCookies()
            where stored.name == DesktopCookie.name && stored.domain == cookie.host {
                await store.deleteCookie(stored)
            }
        }

        fileprivate func didClose(_ window: RemoteWindow) {
            signIn.windowClosed(window)
            windows.remove(window)
            application?.remoteWindowClosed()
        }

        // MARK: Quitting

        /// The quit's first step: every page leaves, and the secret's cookie goes, best effort.
        func leaveForQuit(then done: @escaping @MainActor () -> Void) {
            signIn.stop()
            if let cookie = launch.cookie {
                Task { @MainActor in await removeCookie(cookie) }
            }
            leaveAll(then: done)
        }

        /// Tells every window's page it's leaving, so the session ends at once rather than
        /// waiting for pages that might come back, then runs `done`.
        private func leaveAll(then done: @escaping @MainActor () -> Void) {
            let open = windows.windows
            var remaining = open.count
            guard remaining > 0 else {
                done()
                return
            }
            var isDone = false
            let finish = {
                guard !isDone else { return }
                isDone = true
                done()
            }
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
    private final class Owner {
        weak var group: RemoteGroup?
    }

    /// One window of a ``RemoteGroup``: an `NSWindow` with a web view on the server's page.
    @MainActor
    package final class RemoteWindow: NSObject, NSWindowDelegate, WKNavigationDelegate,
        WKUIDelegate, RemoteShellWindow
    {
        package let window: NSWindow
        package let webView: WKWebView
        package var identity: RemoteWindowIdentity
        /// The session's window group it shows; `nil` for the first window.
        package let group: String?
        private let title: String
        private weak var remote: RemoteGroup?
        private var titleObservation: NSKeyValueObservation?
        /// Whether the page has been told it's leaving, so the window may close.
        private var hasLeft = false
        /// Whether it shows a page the app made itself, whose links to the app's own actions it
        /// follows; the server's pages can't.
        private var showsShellPage = false

        /// - Parameters:
        ///   - join: The session's window it is, for one the session opened; `nil` for the first.
        ///   - group: The session's window group it shows, whose first window saves its frame.
        fileprivate init(
            remote: RemoteGroup, join: RemoteWindowIdentity?, group: String?, title: String
        ) {
            self.remote = remote
            identity = join ?? .first
            self.group = group
            self.title = title
            // A configuration of its own, with no handler for the app's own `app` scheme.
            let configuration = WKWebViewConfiguration()
            // The server describes the session as a desktop app's by it.
            configuration.applicationNameForUserAgent = RemotePolicy.userAgentToken
            let content = configuration.userContentController
            webView = WKWebView(frame: .zero, configuration: configuration)
            #if DEBUG
                webView.isInspectable = true
            #endif
            let isFirstOfGroup = !remote.windows.windows.contains { $0.group == group }
            let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
            let contentRect =
                if join == nil, let size = remote.defaultSize {
                    // The scene's size is the whole window's, title bar included.
                    NSWindow.contentRect(
                        forFrameRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
                        styleMask: style)
                } else {
                    NSRect(x: 0, y: 0, width: join == nil ? 1100 : 800, height: 760)
                }
            window = NSWindow(
                contentRect: contentRect, styleMask: style, backing: .buffered, defer: false)
            super.init()
            content.add(WeakMessageHandler(self), name: "sparDesktop")
            installBridge()
            window.title = title
            window.isReleasedWhenClosed = false
            window.contentView = webView
            window.delegate = self
            window.center()
            if isFirstOfGroup {
                window.setFrameAutosaveName(
                    group.map { "Spar remote \(remote.name) \($0)" } ?? "Spar remote \(remote.name)"
                )
            }
            webView.navigationDelegate = self
            webView.uiDelegate = self
            titleObservation = webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let title = view.title ?? ""
                    self.window.title = title.isEmpty ? self.title : title
                }
            }
        }

        /// Loads the server's page, once its address is known.
        package func load() {
            guard let policy = remote?.policy else { return }
            hasLeft = false
            showsShellPage = false
            webView.load(URLRequest(url: policy.server))
        }

        /// Loads an address of the server's, as the sign-in's completion is.
        package func load(_ url: URL) {
            hasLeft = false
            showsShellPage = false
            webView.load(URLRequest(url: url))
        }

        /// Shows a page the app made itself, such as the starting page.
        package func showShellPage(_ html: String) {
            showsShellPage = true
            webView.loadHTMLString(html, baseURL: nil)
        }

        /// Gives the server's pages the bridge, once the server's address is known: the script
        /// runs at the start of each of its pages, before the page's own.
        fileprivate func installBridge() {
            let content = webView.configuration.userContentController
            content.removeAllUserScripts()
            guard let policy = remote?.policy else { return }
            content.addUserScript(
                WKUserScript(
                    source: policy.bridgeScript(
                        platform: "macOS", nativeMenus: true,
                        join: identity == .first ? nil : identity,
                        post:
                            "(message) => window.webkit.messageHandlers.sparDesktop.postMessage(message)"
                    ),
                    injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }

        // MARK: The page's bridge

        fileprivate func received(_ message: WKScriptMessage) {
            // Only the server's own page, in the top frame, speaks for the session.
            guard message.frameInfo.isMainFrame, let policy = remote?.policy,
                Self.isServer(message.frameInfo.securityOrigin, policy),
                let text = message.body as? String,
                let parsed = RemoteBridgeMessage(json: text)
            else { return }
            remote?.windows.received(parsed, from: self)
        }

        private static func isServer(_ origin: WKSecurityOrigin, _ policy: RemotePolicy) -> Bool {
            var components = URLComponents()
            components.scheme = origin.protocol
            components.host = origin.host
            if origin.port != 0 {
                components.port = origin.port
            }
            return policy.isServerPage(components.url)
        }

        package func deliver(_ message: [String: Any]) {
            guard remote?.policy?.isServerPage(webView.url) == true,
                let script = RemotePolicy.deliverScript(message)
            else { return }
            webView.evaluateJavaScript(script, in: nil, in: .page) { _ in }
        }

        package func bringToFront() {
            if remote?.showsWindows == true {
                window.makeKeyAndOrderFront(nil)
            }
        }

        package func close() {
            if windowShouldClose(window) {
                window.close()
            }
        }

        package func openPanel(types: [String], allowsMultiple: Bool) async -> [String] {
            await FilePanels.open(over: window, types: types, allowsMultiple: allowsMultiple)
        }

        package func savePanel(name: String, types: [String]) async -> String? {
            await FilePanels.save(over: window, name: name, types: types)
        }

        /// Tells the page it's leaving, then runs `done`.
        fileprivate func leave(then done: @escaping @MainActor () -> Void) {
            guard remote?.policy?.isServerPage(webView.url) == true,
                let script = RemotePolicy.deliverScript(["leaving": true])
            else {
                hasLeft = true
                done()
                return
            }
            webView.evaluateJavaScript(script, in: nil, in: .page) { [weak self] _ in
                self?.hasLeft = true
                done()
            }
        }

        // MARK: The window

        package func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard !hasLeft else { return true }
            // The page leaves first, so the session lets the window go at once.
            leave { [weak self] in self?.window.close() }
            return false
        }

        package func windowWillClose(_ notification: Notification) {
            webView.stopLoading()
            remote?.didClose(self)
        }

        package func windowDidBecomeKey(_ notification: Notification) {
            remote?.windows.keyChanged(self, isKey: true)
            // The session's menus own the bar while one of its windows is key.
            remote?.menuBar.showsSession = true
        }

        package func windowDidResignKey(_ notification: Notification) {
            remote?.windows.keyChanged(self, isKey: false)
        }

        // MARK: Navigation

        package func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            // A link the user followed to a new window, by a click on one with a target, a middle
            // click or a Command click, opens in the default browser, and the window stays where
            // it is, even for the server's own address.
            if navigationAction.navigationType == .linkActivated,
                navigationAction.targetFrame == nil || navigationAction.buttonNumber == 2
                    || navigationAction.modifierFlags.contains(.command)
            {
                openLink(navigationAction.request.url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(decide(navigationAction.request.url) ? .allow : .cancel)
        }

        /// A link the user followed to a new window opens outside; a script's window loads in
        /// this one if it may, and otherwise opens outside.
        package func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.navigationType == .linkActivated {
                openLink(navigationAction.request.url)
            } else if decide(navigationAction.request.url),
                let url = navigationAction.request.url
            {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        /// Opens a link the user followed to a new window in the default browser; one that is not
        /// a web page or a mail link is decided as any navigation is.
        private func openLink(_ url: URL?) {
            guard let url = RemotePolicy.outsideLink(url) else {
                _ = decide(url)
                return
            }
            guard let service = remote?.openURL else { return }
            Task { _ = await service.open(url, allowsFiles: false) }
        }

        /// Whether the web view may load `url`; a page it may not opens outside, if it's one.
        private func decide(_ url: URL?) -> Bool {
            switch RemotePolicy.hostLink(url, fromShellPage: showsShellPage) {
            case .retry:
                remote?.restart()
                return false
            case .settings:
                remote?.application?.openSettings()
                return false
            case .cancel:
                // Shows a page, so it waits for the handler that is cancelling this navigation.
                Task { @MainActor [weak remote] in remote?.signIn.cancel() }
                return false
            case nil:
                break
            }
            switch RemotePolicy.decide(url, under: remote?.policy) {
            case .allow:
                // A web page replaces the app's own.
                if let scheme = url?.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    showsShellPage = false
                }
                return true
            case .openOutside:
                if let url {
                    guard let service = remote?.openURL else { return false }
                    Task { _ = await service.open(url, allowsFiles: false) }
                }
                return false
            case .refuse:
                return false
            }
        }

        package func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: any Error
        ) {
            showUnreachable(error)
        }

        package func webView(
            _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error
        ) {
            showUnreachable(error)
        }

        /// Shows that the server can't be reached, unless the load was only cancelled, as a
        /// refused navigation or a newer load cancels it.
        private func showUnreachable(_ error: any Error) {
            let error = error as NSError
            if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
            if error.domain == "WebKitErrorDomain", error.code == 102 { return }
            guard let remote, let policy = remote.policy else { return }
            let retriesClosure =
                if case .closure = remote.launch.source { true } else { false }
            showShellPage(
                RemotePolicy.unreachablePage(
                    app: remote.name, server: policy.server,
                    problem: error.localizedDescription, retriesClosure: retriesClosure))
        }
    }

    /// Passes the page's messages to its window without the web view keeping the window alive.
    private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
        private weak var window: RemoteWindow?

        @MainActor init(_ window: RemoteWindow) {
            self.window = window
        }

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            MainActor.assumeIsolated {
                window?.received(message)
            }
        }
    }
#endif
