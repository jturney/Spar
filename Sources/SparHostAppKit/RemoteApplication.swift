// A desktop app on macOS whose pages, and the app behind them, come from a Spar server: windows
// with web views on the server's page, a native menu bar the server's session sends, and nothing
// of the app's own code.

#if os(macOS)
    import AppKit
    import SparMenus
    import SparNative
    import WebKit

    /// A macOS app that shows a Spar server's app in windows of its own.
    ///
    /// Each window loads the server's page, signs in on the server's own pages as a browser does,
    /// and goes nowhere else: other links open in the user's browser. When the server can't be
    /// reached, it says so, with a button that tries again. The server's pages get a bridge to the
    /// app, `window.sparDesktop`, through which the session sends the menu bar, which the app
    /// draws natively, and asks for more windows, each of which joins the session; the app tells
    /// the session which window is key and which command the user chose.
    ///
    /// The server's address is fixed, or comes from a closure, while the first window shows a
    /// starting page (``RemoteLaunch``). Quitting tells every page it's leaving, then runs the
    /// app's quit handlers, then ends (``QuitCoordinator``); SIGTERM and SIGINT quit the same way.
    @MainActor
    package final class RemoteApplication {
        /// The running app, kept alive for as long as it runs.
        private static var running: RemoteApplication?

        package let name: String
        /// Where the server is, and whether that's known yet.
        package let launch: RemoteLaunch
        /// Where the web views may go; `nil` until the server's address is known.
        package var policy: RemotePolicy? { launch.policy }
        /// How the app quits.
        package let quitCoordinator: QuitCoordinator
        /// Answers AppKit's question whether to terminate, once the quit has run; tests watch it
        /// instead.
        package var replyToTerminate: @MainActor (Bool) -> Void = {
            NSApplication.shared.reply(toApplicationShouldTerminate: $0)
        }
        /// Asks AppKit to quit, as a signal does; tests watch it instead.
        package var terminate: @MainActor () -> Void = { NSApplication.shared.terminate(nil) }
        private var signalSources: [DispatchSourceSignal] = []
        /// Whether windows appear on screen; tests keep them offscreen.
        package let showsWindows: Bool
        package let windows: RemoteWindows<RemoteWindow>
        /// The standard menus, until the session sends its menu bar.
        private let standardMenus: MenuBar
        /// The targets of the session's commands in the menu bar drawn last.
        private var commands: [RemoteCommand] = []
        /// The menu bar drawn last.
        package private(set) var menu: NSMenu?
        /// Opens the links a page opens outside the app, and the URLs its session asks for; tests
        /// replace its `launch` to watch it instead.
        package let openURL = OpenURLService.system()
        package let delegate = RemoteApplicationDelegate()

        /// The window the app starts with.
        package var firstWindow: RemoteWindow { windows.windows[0] }
        /// The first window's NSWindow and web view.
        package var window: NSWindow { firstWindow.window }
        package var webView: WKWebView { firstWindow.webView }

        /// An app on the server at a fixed address.
        package convenience init(name: String, policy: RemotePolicy, showsWindows: Bool = false) {
            self.init(
                name: name,
                launch: RemoteLaunch(.fixed(policy.server), allowedOrigins: policy.allowedOrigins),
                showsWindows: showsWindows)
        }

        package init(
            name: String, launch: RemoteLaunch, quitHandlers: [QuitHandler] = [],
            showsWindows: Bool = false
        ) {
            self.name = name
            self.launch = launch
            self.showsWindows = showsWindows
            standardMenus = MenuBar(appName: name, commandSources: [])
            // The windows' callbacks reach the app through a box, set once the app exists.
            let owner = Owner()
            quitCoordinator = QuitCoordinator(
                handlers: quitHandlers,
                leave: { done in
                    guard let application = owner.application else { return done() }
                    application.leaveForQuit(then: done)
                },
                quit: { owner.application?.replyToTerminate(true) })
            windows = RemoteWindows(
                openURL: openURL,
                makeWindow: { identity, group, title in
                    guard let application = owner.application else { return nil }
                    let window = RemoteWindow(
                        application: application, join: identity, group: group, title: title)
                    window.load()
                    if showsWindows {
                        window.window.makeKeyAndOrderFront(nil)
                    }
                    return window
                },
                showMenus: { bar in owner.application?.draw(bar) },
                // macOS draws the menu bar itself, so the page never asks.
                perform: { _, _ in })
            owner.application = self
            windows.add(RemoteWindow(application: self, join: nil, group: nil, title: name))
            delegate.application = self
            launch.restart = { owner.application?.restart() }
            launch.observe { state in owner.application?.launchChanged(state) }
        }

        /// Runs the app until the user quits. Doesn't return.
        package static func run(
            name: String, launch: RemoteLaunch, quitHandlers: [QuitHandler]
        ) -> Never {
            let application = NSApplication.shared
            application.setActivationPolicy(.regular)
            let remote = RemoteApplication(
                name: name, launch: launch, quitHandlers: quitHandlers, showsWindows: true)
            running = remote
            application.delegate = remote.delegate
            remote.standardMenus.install(in: application)
            remote.handleSignals()
            remote.start()
            remote.window.makeKeyAndOrderFront(nil)
            application.activate()
            application.run()
            exit(0)
        }

        /// Loads the server's page in the first window.
        package func load() {
            firstWindow.load()
        }

        /// Starts the server, or loads its fixed address: the first window shows the starting
        /// page while the server's closure runs, then the server's page, or why it couldn't
        /// start.
        package func start() {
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

        // MARK: Signals

        /// Quits on SIGTERM and SIGINT as Quit does, through ``terminate``; a second one while
        /// the quit runs ends the app at once.
        package func handleSignals() {
            for number in [SIGTERM, SIGINT] {
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
                source.setEventHandler { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.quitCoordinator.signalled(number) { [weak self] in
                            self?.terminateOutsideTheMainQueue()
                        }
                    }
                }
                source.resume()
                signalSources.append(source)
            }
        }

        /// Calls ``terminate`` from the run loop, not from the main queue's callout that the
        /// signal source's handler runs in. `terminate:` answers `.terminateLater` by running a
        /// nested loop until the quit replies, and a nested loop can't drain the main queue
        /// while it is inside one of its callouts: the quit's main-actor work, a second signal
        /// and everything else on the queue would wait for a loop that is waiting for them.
        /// A run loop block isn't a main queue callout, so the main queue drains in the nested
        /// loop; the common modes cover the modal and tracking modes a menu or sheet leaves it
        /// in.
        private func terminateOutsideTheMainQueue() {
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.terminate() }
            }
        }

        /// Stops handling SIGTERM and SIGINT, which end the process again; for tests.
        package func stopHandlingSignals() {
            for source in signalSources {
                source.cancel()
            }
            signalSources = []
            signal(SIGTERM, SIG_DFL)
            signal(SIGINT, SIG_DFL)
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
            windows.remove(window)
        }

        // MARK: The menu bar

        /// Draws the session's menu bar as the app's main menu.
        private func draw(_ bar: RemoteMenuBar) {
            var commands: [RemoteCommand] = []
            let main = NSMenu()
            for described in bar.menus {
                let menu = NSMenu(title: described.title)
                menu.autoenablesItems = false
                for item in described.items {
                    menu.addItem(self.item(item, &commands))
                }
                let holder = NSMenuItem(title: described.title, action: nil, keyEquivalent: "")
                holder.submenu = menu
                main.addItem(holder)
            }
            self.commands = commands
            menu = main
            guard showsWindows else { return }
            let application = NSApplication.shared
            application.mainMenu = main
            application.windowsMenu = main.item(withTitle: "Window")?.submenu
            application.helpMenu = main.item(withTitle: "Help")?.submenu
        }

        private func item(_ item: RemoteMenuBar.Item, _ commands: inout [RemoteCommand])
            -> NSMenuItem
        {
            switch item {
            case .separator:
                return .separator()
            case .standard(let command, let title, let shortcut):
                let menuItem = NSMenuItem(
                    title: title, action: MenuBar.selector(command), keyEquivalent: "")
                if let shortcut = shortcut?.keyboardShortcut {
                    MenuBar.apply(shortcut, to: menuItem)
                }
                return menuItem
            case .command(let id, let title, let shortcut, let isEnabled, let isOn):
                let target = RemoteCommand { [weak self] in self?.windows.choose(id) }
                commands.append(target)
                let menuItem = NSMenuItem(
                    title: title, action: #selector(RemoteCommand.choose(_:)), keyEquivalent: "")
                menuItem.target = target
                menuItem.isEnabled = isEnabled
                menuItem.state = isOn ? .on : .off
                if let shortcut = shortcut?.keyboardShortcut {
                    MenuBar.apply(shortcut, to: menuItem)
                }
                return menuItem
            }
        }

        /// Runs the command a menu item names, as the user choosing it does.
        package func choose(_ title: String) -> Bool {
            guard let item = menu.flatMap({ Self.find(title, in: $0) }), item.isEnabled,
                let action = item.action
            else { return false }
            return NSApplication.shared.sendAction(action, to: item.target, from: item)
        }

        private static func find(_ title: String, in menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.title == title { return item }
                if let submenu = item.submenu, let found = find(title, in: submenu) {
                    return found
                }
            }
            return nil
        }

        // MARK: Quitting

        /// The quit's first step: every page leaves, and the secret's cookie goes, best effort.
        private func leaveForQuit(then done: @escaping @MainActor () -> Void) {
            if let cookie = launch.cookie {
                Task { @MainActor in await removeCookie(cookie) }
            }
            leaveAll(then: done)
        }

        /// Tells every window's page it's leaving, so the session ends at once rather than
        /// waiting for pages that might come back, then runs `done`.
        fileprivate func leaveAll(then done: @escaping @MainActor () -> Void) {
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

    /// The app, for callbacks made before it exists.
    @MainActor
    private final class Owner {
        weak var application: RemoteApplication?
    }

    /// One window of a ``RemoteApplication``: an `NSWindow` with a web view on the server's page.
    @MainActor
    package final class RemoteWindow: NSObject, NSWindowDelegate, WKNavigationDelegate,
        WKUIDelegate, RemoteShellWindow
    {
        package let window: NSWindow
        package let webView: WKWebView
        package var identity: RemoteWindowIdentity
        /// The window group it shows; `nil` for the first window.
        package let group: String?
        private let title: String
        private unowned let application: RemoteApplication
        private var titleObservation: NSKeyValueObservation?
        /// Whether the page has been told it's leaving, so the window may close.
        private var hasLeft = false
        /// Whether it shows a page the app made itself, whose links to the app's own actions it
        /// follows; the server's pages can't.
        private var showsShellPage = false

        /// - Parameters:
        ///   - join: The session's window it is, for one the session opened; `nil` for the first.
        ///   - group: The window group it shows, whose first window saves its frame.
        fileprivate init(
            application: RemoteApplication, join: RemoteWindowIdentity?, group: String?,
            title: String
        ) {
            self.application = application
            identity = join ?? .first
            self.group = group
            self.title = title
            let configuration = WKWebViewConfiguration()
            // The server describes the session as a desktop app's by it.
            configuration.applicationNameForUserAgent = RemotePolicy.userAgentToken
            let content = configuration.userContentController
            webView = WKWebView(frame: .zero, configuration: configuration)
            #if DEBUG
                webView.isInspectable = true
            #endif
            let isFirstOfGroup = !application.windows.windows.contains { $0.group == group }
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: join == nil ? 1100 : 800, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false)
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
                    group.map { "Spar remote \(application.name) \($0)" }
                        ?? "Spar remote \(application.name)")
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
            guard let policy = application.policy else { return }
            hasLeft = false
            showsShellPage = false
            webView.load(URLRequest(url: policy.server))
        }

        /// Shows a page the app made itself, such as the starting page.
        fileprivate func showShellPage(_ html: String) {
            showsShellPage = true
            webView.loadHTMLString(html, baseURL: nil)
        }

        /// Gives the server's pages the bridge, once the server's address is known: the script
        /// runs at the start of each of its pages, before the page's own.
        fileprivate func installBridge() {
            let content = webView.configuration.userContentController
            content.removeAllUserScripts()
            guard let policy = application.policy else { return }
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
            guard message.frameInfo.isMainFrame, let policy = application.policy,
                Self.isServer(message.frameInfo.securityOrigin, policy),
                let text = message.body as? String,
                let parsed = RemoteBridgeMessage(json: text)
            else { return }
            application.windows.received(parsed, from: self)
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
            guard application.policy?.isServerPage(webView.url) == true,
                let script = RemotePolicy.deliverScript(message)
            else { return }
            webView.evaluateJavaScript(script, in: nil, in: .page) { _ in }
        }

        package func bringToFront() {
            if application.showsWindows {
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
            guard application.policy?.isServerPage(webView.url) == true,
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
            application.didClose(self)
        }

        package func windowDidBecomeKey(_ notification: Notification) {
            application.windows.keyChanged(self, isKey: true)
        }

        package func windowDidResignKey(_ notification: Notification) {
            application.windows.keyChanged(self, isKey: false)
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
            let service = application.openURL
            Task { _ = await service.open(url, allowsFiles: false) }
        }

        /// Whether the web view may load `url`; a page it may not opens outside, if it's one.
        private func decide(_ url: URL?) -> Bool {
            if RemotePolicy.hostLink(url, fromShellPage: showsShellPage) == .retry {
                application.restart()
                return false
            }
            switch RemotePolicy.decide(url, under: application.policy) {
            case .allow:
                // A web page replaces the app's own.
                if let scheme = url?.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    showsShellPage = false
                }
                return true
            case .openOutside:
                if let url {
                    let service = application.openURL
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
            guard let policy = application.policy else { return }
            let retriesClosure =
                if case .closure = application.launch.source { true } else { false }
            showShellPage(
                RemotePolicy.unreachablePage(
                    app: application.name, server: policy.server,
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

    /// The target of one of the session's commands in the menu bar.
    @MainActor
    private final class RemoteCommand: NSObject {
        private let action: @MainActor () -> Void

        init(_ action: @escaping @MainActor () -> Void) {
            self.action = action
        }

        @objc func choose(_ sender: Any?) {
            action()
        }
    }

    /// Quits the app when its last window closes, after telling every page it's leaving.
    @MainActor
    package final class RemoteApplicationDelegate: NSObject, NSApplicationDelegate {
        weak var application: RemoteApplication?

        package func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication)
            -> Bool
        {
            true
        }

        /// Starts the quit, which answers once the pages have left and the handlers have run.
        package func applicationShouldTerminate(_ sender: NSApplication)
            -> NSApplication.TerminateReply
        {
            guard let application else { return .terminateNow }
            application.quitCoordinator.requestQuit()
            return .terminateLater
        }
    }
#endif
