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
    @MainActor
    package final class RemoteApplication {
        /// The running app, kept alive for as long as it runs.
        private static var running: RemoteApplication?

        package let name: String
        package let policy: RemotePolicy
        /// Whether windows appear on screen; tests keep them offscreen.
        package let showsWindows: Bool
        package let windows: RemoteWindows<RemoteWindow>
        /// The standard menus, until the session sends its menu bar.
        private let standardMenus: MenuBar
        /// The targets of the session's commands in the menu bar drawn last.
        private var commands: [RemoteCommand] = []
        /// The menu bar drawn last.
        package private(set) var menu: NSMenu?
        /// Opens a page outside the app; tests watch it instead.
        package var openOutside: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
        private let delegate = RemoteApplicationDelegate()

        /// The window the app starts with.
        package var firstWindow: RemoteWindow { windows.windows[0] }
        /// The first window's NSWindow and web view.
        package var window: NSWindow { firstWindow.window }
        package var webView: WKWebView { firstWindow.webView }

        package init(name: String, policy: RemotePolicy, showsWindows: Bool = false) {
            self.name = name
            self.policy = policy
            self.showsWindows = showsWindows
            standardMenus = MenuBar(appName: name, commandSources: [])
            // The windows' callbacks reach the app through a box, set once the app exists.
            let owner = Owner()
            windows = RemoteWindows(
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
        }

        /// Runs the app until the user quits. Doesn't return.
        package static func run(name: String, policy: RemotePolicy) -> Never {
            let application = NSApplication.shared
            application.setActivationPolicy(.regular)
            let remote = RemoteApplication(name: name, policy: policy, showsWindows: true)
            running = remote
            application.delegate = remote.delegate
            remote.standardMenus.install(in: application)
            remote.load()
            remote.window.makeKeyAndOrderFront(nil)
            application.activate()
            application.run()
            exit(0)
        }

        /// Loads the server's page in the first window.
        package func load() {
            firstWindow.load()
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

        /// Removes the `spar-desktop` cookie for `host` from the store, if it's there.
        package func removeCookie(host: String) async {
            let store = Self.cookieStore
            for cookie in await store.allCookies()
            where cookie.name == DesktopCookie.name && cookie.domain == host {
                await store.deleteCookie(cookie)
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

        /// Tells every window's page it's leaving, so the session ends at once rather than
        /// waiting for pages that might come back, then lets the app quit.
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
            content.addUserScript(
                WKUserScript(
                    source: application.policy.bridgeScript(
                        platform: "macOS", nativeMenus: true, join: join,
                        post:
                            "(message) => window.webkit.messageHandlers.sparDesktop.postMessage(message)"
                    ),
                    injectionTime: .atDocumentStart, forMainFrameOnly: true))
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

        /// Loads the server's page.
        package func load() {
            webView.load(URLRequest(url: application.policy.server))
        }

        // MARK: The page's bridge

        fileprivate func received(_ message: WKScriptMessage) {
            // Only the server's own page, in the top frame, speaks for the session.
            guard message.frameInfo.isMainFrame,
                Self.isServer(message.frameInfo.securityOrigin, application.policy),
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
            guard application.policy.isServerPage(webView.url),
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
            guard application.policy.isServerPage(webView.url),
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
            decisionHandler(decide(navigationAction.request.url) ? .allow : .cancel)
        }

        /// A link that would open a new window loads in this one if it may, and otherwise opens
        /// outside.
        package func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if decide(navigationAction.request.url), let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        /// Whether the web view may load `url`; a page it may not opens outside, if it's one.
        private func decide(_ url: URL?) -> Bool {
            switch application.policy.decide(url) {
            case .allow:
                return true
            case .openOutside:
                if let url { application.openOutside(url) }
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
            webView.loadHTMLString(
                RemotePolicy.unreachablePage(
                    app: application.name, server: application.policy.server,
                    problem: error.localizedDescription),
                baseURL: nil)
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
    private final class RemoteApplicationDelegate: NSObject, NSApplicationDelegate {
        weak var application: RemoteApplication?

        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
            true
        }

        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            guard let application else { return .terminateNow }
            application.leaveAll { sender.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        }
    }
#endif
