// An app's RemoteWindowGroup on Windows: Win32 windows with WebView2 on a Spar server's page,
// beside the app's own, whose session sends the menus the app splices its own into, and nothing
// of the server's app's code in this process.

#if os(Windows)
    import CWebView2
    import Foundation
    import SparCore
    import SparMenus
    import SparNative
    import WinSDK

    /// The windows of an app's `RemoteWindowGroup`, which show a Spar server's app.
    ///
    /// Each window loads the server's page, signs in on the server's own pages as a browser does,
    /// and goes nowhere else: other links open in the user's browser. When the server can't be
    /// reached, it says so, with a button that tries again. The server's pages get a bridge to the
    /// app, `window.sparDesktop`, through which the session asks for more windows, each of which
    /// joins the session. Each window's page draws the menu bar, as the Windows host does, and
    /// asks the app to carry out its standard commands, such as Cut or Exit; the app tells the
    /// session which window is active. The page's bar is the session's menus merged with the
    /// app's own, as macOS and Linux show, which the app merges and hands back to every page
    /// (``MergedMenuBar``) and runs the app's items of when the page asks.
    ///
    /// The server's address is fixed, or comes from a closure, while the first window shows a
    /// starting page (``RemoteLaunch``). The app's quit tells every page it's leaving before its
    /// quit handlers run (``QuitCoordinator``).
    ///
    /// The windows' web views share a WebView2 environment of their own, apart from the one the
    /// app's own windows use and where the `app` scheme is registered and served, with a folder
    /// of its own for its profile, so a server's page can't reach the app's pages or what they
    /// serve. The windows share that profile, so the session's cookies, the desktop cookie among
    /// them, are shared among them.
    @MainActor
    package final class Win32RemoteGroup {
        /// The app's name, which the shell's own pages show.
        package let name: String
        /// The windows' title until the page sets one.
        package let title: String
        /// Where the server is, and whether that's known yet.
        package let launch: RemoteLaunch
        /// Where the web views may go; `nil` until the server's address is known.
        package var policy: RemotePolicy? { launch.policy }
        package let windows: RemoteWindows<Win32RemoteWindow>
        /// Signs a window in through the default browser, with a listener on the loopback
        /// address for the callback. The browser is opened through ``openURL``, so a test that
        /// replaces its `launch` stands in for it.
        package let signIn: RemoteSignIn
        /// The size the first window opens at the first time, from the scene's `.defaultSize`.
        package let defaultSize: Size?
        package private(set) weak var application: Win32DesktopApplication?
        /// Opens the links a page opens outside the app, and the URLs its session asks for; tests
        /// replace its `launch` to watch it instead.
        package let openURL: OpenURLService
        /// The folder every window's WebView2 keeps its profile in, apart from the app's own
        /// windows' so the two share nothing.
        package let userData: URL
        private let quitCoordinator: QuitCoordinator
        private let hasSettings: Bool
        /// The session's menus merged with the app's own, for every page to draw.
        private let mergedBar: MergedMenuBar

        /// The window the group starts with.
        package var firstWindow: Win32RemoteWindow { windows.windows[0] }

        /// Whether WebView2 made the first window's web view; `nil` until it answers.
        package var isReady: Bool? { firstWindow.isReady }

        init(
            name: String, scene: any RemoteWindowGroupProtocol, defaultSize: Size?,
            application: Win32DesktopApplication
        ) {
            self.name = name
            title = scene.remoteTitle ?? name
            self.defaultSize = defaultSize
            self.application = application
            openURL = application.openURL
            quitCoordinator = application.quitCoordinator
            hasSettings = application.scenes.settings != nil
            // Beside the app's own profile, never in it: a folder holds one environment's.
            userData = application.userData.deletingLastPathComponent()
                .appendingPathComponent(
                    application.userData.lastPathComponent + " Remote", isDirectory: true)
            launch = RemoteLaunch(scene.remoteServer, allowedOrigins: scene.remoteAllowedNavigation)
            // The windows' callbacks reach the group through a box, set once it exists.
            let owner = Win32RemoteOwner()
            var openSettings: (@MainActor () -> Void)?
            if hasSettings {
                openSettings = { [weak application] in application?.openSettings() }
            }
            mergedBar = MergedMenuBar(
                commandSources: application.scenes.commandSources, keyWindow: KeyWindowValues(),
                openSettings: openSettings, send: { bar in owner.group?.sendBar(bar) })
            let browser = application.openURL
            signIn = RemoteSignIn(appName: name) {
                try LoopbackSignInSession { url in await browser.open(url, allowsFiles: false) }
            }
            windows = RemoteWindows(
                openURL: application.openURL,
                makeWindow: { identity, group, title in
                    guard let remote = owner.group else { return nil }
                    let window = Win32RemoteWindow(
                        remote: remote, join: identity, group: group, title: title)
                    window.show()
                    return window
                },
                // The server's page draws the menu bar, which has the session's menus merged
                // with the app's own, and asks the app to carry out its standard commands, such
                // as Cut or Exit, and its own items.
                showMenus: { bar in owner.group?.mergedBar.update(session: bar) },
                perform: { command, window in owner.group?.perform(command, in: window) },
                // It shows a page, so it waits for the handler of the message that asked: WebView2
                // can drop a navigation begun inside one.
                signIn: { path, window in
                    Task { @MainActor in owner.group?.beginSignIn(path: path, in: window) }
                },
                appCommand: { id, _ in owner.group?.perform(appCommand: id) })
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
            let first = Win32RemoteWindow(remote: self, join: nil, group: nil, title: title)
            windows.add(first)
            first.present()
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
        fileprivate func beginSignIn(path: String, in window: Win32RemoteWindow) {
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
        func leaveForQuit(then done: @escaping @MainActor () -> Void) {
            signIn.stop()
            if let cookie = launch.cookie {
                removeCookie(cookie)
            }
            // The first window saves where it is, as the app's own windows do when they close.
            for window in windows.windows {
                window.savePlacement()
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

        /// Loads the server's page in the first window.
        package func load() {
            firstWindow.load()
        }

        /// Runs a script in the first window's page, and hands its result to `done` as text.
        package func evaluate(_ script: String, done: @escaping @MainActor (String?) -> Void) {
            firstWindow.evaluate(script, done: done)
        }

        /// The first window's title.
        package var windowTitle: String { firstWindow.title }

        /// Closes every window at once.
        package func close() {
            for window in windows.windows {
                window.destroy()
            }
        }

        fileprivate func didClose(_ window: Win32RemoteWindow) {
            signIn.windowClosed(window)
            windows.remove(window)
            application?.remoteWindowClosed()
        }

        /// The remote window that is the application's active window, if one is.
        package var activeWindow: Win32RemoteWindow? {
            windows.windows.first { $0.isActive }
        }

        /// Carries out a standard command chosen in a window's menu bar: an editing command in
        /// that window's page, or the app's own.
        package func perform(_ command: StandardCommand, in window: Win32RemoteWindow) {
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

        // MARK: The menu bar

        /// Hands every remote window's page the merged menu bar to draw, which passes it to its
        /// session.
        fileprivate func sendBar(_ bar: RemoteMenuBar) {
            guard let data = try? JSONEncoder().encode(bar),
                let object = try? JSONSerialization.jsonObject(with: data)
            else { return }
            for window in windows.windows {
                window.deliver(["bar": object])
            }
        }

        /// Runs one of the app's own items, which a page's drawn bar asks for by the id the
        /// merged bar gave it; an id that isn't in the last two bars is reported and ignored.
        fileprivate func perform(appCommand id: String) {
            if !mergedBar.perform(id) {
                StandardError.write(
                    "[Spar] warning: ignoring a menu command that isn't in the menu bar: \(id)\n")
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
    }

    /// The group, for callbacks made before it exists.
    @MainActor
    private final class Win32RemoteOwner {
        weak var group: Win32RemoteGroup?
    }

    /// One window of a ``Win32RemoteGroup``: a Win32 window with WebView2 on the server's page.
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
        private unowned let remote: Win32RemoteGroup
        /// The shim's page.
        private var page: UnsafeMutableRawPointer?
        private let number: Int
        private var isClosed = false
        /// Whether the page has been told it's leaving, so the window may close.
        private var hasLeft = false
        /// Whether it shows a page the app made itself, whose links to the app's own actions it
        /// follows; the server's pages can't.
        private var showsShellPage = false
        /// Whether it saves its size as its group's, which its first window does.
        private let autosaves: Bool
        /// Whether it opened maximized, as it was left.
        private let opensMaximized: Bool
        /// Whether WebView2 made the web view; `nil` until it answers.
        package private(set) var isReady: Bool?

        fileprivate init(
            remote: Win32RemoteGroup, join: RemoteWindowIdentity?, group: String?, title: String
        ) {
            self.remote = remote
            // The first window of a group opens where the user left it, and saves where it was.
            autosaves = !remote.windows.windows.contains { $0.group == group }
            identity = join ?? .first
            self.group = group
            defaultTitle = title
            number = Self.nextNumber
            Self.nextNumber += 1
            // A saved placement is in pixels already; a size in points becomes pixels at the
            // display's scale.
            let saved =
                autosaves ? remote.application?.placements[Self.placementKey(of: group)] : nil
            let opening = SavedWindowPlacement(
                group == nil
                    ? remote.defaultSize ?? Size(width: 1100, height: 760)
                    : Size(width: 800, height: 640),
                scale: spar_win_scale())
            opensMaximized = saved?.isMaximized == true
            guard
                let handle = spar_win_new(
                    title, Int32(saved?.x ?? Int(Int32.min)), Int32(saved?.y ?? Int(Int32.min)),
                    Int32(saved?.width ?? opening.width), Int32(saved?.height ?? opening.height),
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
            // A web view in the environment for a server's pages, where the app's own scheme
            // isn't registered.
            page = spar_wv2_remote_page_new(handle, remote.userData.path, &callbacks)
            if let page {
                // The server describes the session as a desktop app's by it.
                spar_wv2_add_user_agent(page, RemotePolicy.userAgentToken)
                installBridge()
            }
        }

        /// Shows the window, and loads the server's page in it.
        package func show() {
            present()
            load()
        }

        /// The key its group's first window's size is saved under.
        private static func placementKey(of group: String?) -> String {
            group.map { "Spar remote \($0)" } ?? "Spar remote"
        }

        /// Shows the window.
        fileprivate func present() {
            spar_win_show(handle, opensMaximized ? 1 : 0)
        }

        /// Where the window is when it isn't maximized, and whether it is.
        package var placement: SavedWindowPlacement {
            var x: Int32 = 0
            var y: Int32 = 0
            var width: Int32 = 0
            var height: Int32 = 0
            var maximized: Int32 = 0
            spar_win_placement(handle, &x, &y, &width, &height, &maximized)
            return SavedWindowPlacement(
                x: Int(x), y: Int(y), width: Int(width), height: Int(height),
                isMaximized: maximized != 0)
        }

        /// Saves where the window is, as its group's, while it still has it.
        fileprivate func savePlacement() {
            guard autosaves, !isClosed else { return }
            remote.application?.placements[Self.placementKey(of: group)] = placement
        }

        /// Loads the server's page, once its address is known.
        package func load() {
            guard let page, let policy = remote.policy else { return }
            hasLeft = false
            showsShellPage = false
            started("the server's page", spar_wv2_navigate(page, policy.server.absoluteString))
        }

        /// Loads an address of the server's, as the sign-in's completion is.
        package func load(_ url: URL) {
            guard let page else { return }
            hasLeft = false
            showsShellPage = false
            started("the server's page", spar_wv2_navigate(page, url.absoluteString))
        }

        /// Shows a page the app made itself, such as the starting page.
        package func showShellPage(_ html: String) {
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
            guard let policy = remote.policy else {
                withCStrings([Self.shellLinksScript]) { pointers in
                    spar_wv2_set_scripts(page, pointers, 1)
                }
                return
            }
            let bridge = policy.bridgeScript(
                platform: "windows", nativeMenus: false, drawsBar: true,
                join: identity == .first ? nil : identity,
                post: "(message) => window.chrome.webview.postMessage(message)")
            withCStrings([bridge, Self.shellLinksScript]) { pointers in
                spar_wv2_set_scripts(page, pointers, 2)
            }
        }

        /// Makes the app's own pages ask for Try Again and for Settings through the message
        /// channel rather than by following ``RemotePolicy/retryLink`` or
        /// ``RemotePolicy/settingsLink``, so no navigation has to be cancelled and a new one
        /// begun in its place. A page this doesn't reach still follows the link.
        private static let shellLinksScript = """
            document.addEventListener('click', (event) => {
              const link = event.target instanceof Element
                ? event.target.closest('a[href="\(RemotePolicy.retryLink)"], a[href="\(RemotePolicy.settingsLink)"], a[href="\(RemotePolicy.cancelLink)"]') : null;
              if (!link) return;
              event.preventDefault();
              window.chrome.webview.postMessage(link.getAttribute('href'));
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
        package var address: URL? {
            guard let page, let raw = spar_wv2_source(page) else { return nil }
            defer { spar_free(raw) }
            return URL(string: String(cString: raw))
        }

        /// Which WebView2 environment the page is in: 1 for a server's pages; -1 without a web
        /// view.
        package var environmentRole: Int32 {
            page.map { spar_wv2_page_role($0) } ?? -1
        }

        /// The folder the page's environment keeps its profile in.
        package var userDataFolder: String? {
            guard let page, let raw = spar_wv2_page_user_data(page) else { return nil }
            defer { spar_free(raw) }
            return String(cString: raw)
        }

        /// Whether the window is the active one.
        package var isActive: Bool { spar_win_is_active(handle) != 0 }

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
        package func edit(_ command: String) {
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
            guard remote.policy?.isServerPage(address) == true,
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

        /// Whether the web view may load `url`; a page it may not opens outside, if it's one.
        private func decide(_ url: URL?) -> Bool {
            switch RemotePolicy.hostLink(url, fromShellPage: showsShellPage) {
            case .retry:
                // The restart navigates, at once for a server that's up, and WebView2 mustn't be
                // asked to load a page from inside the handler that is cancelling a navigation:
                // it can drop the new one, leaving the starting page up for good.
                let remote = remote
                Task { @MainActor in remote.restart() }
                return false
            case .settings:
                let remote = remote
                Task { @MainActor in _ = remote.application?.openSettings() }
                return false
            case .cancel:
                // Shows a page, so it waits for the handler that is cancelling this navigation.
                let remote = remote
                Task { @MainActor in remote.signIn.cancel() }
                return false
            case nil:
                break
            }
            let decision = RemotePolicy.decide(url, under: remote.policy)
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
                    let service = remote.openURL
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
            remote.didClose(self)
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
                        // The app's own pages ask for their buttons through the channel: Try
                        // Again, and Settings.
                        if let window = windows[number], window.showsShellPage {
                            let remote = window.remote
                            if posted == RemotePolicy.retryLink {
                                Task { @MainActor in remote.restart() }
                                return
                            }
                            if posted == RemotePolicy.settingsLink {
                                Task { @MainActor in _ = remote.application?.openSettings() }
                                return
                            }
                            if posted == RemotePolicy.cancelLink {
                                Task { @MainActor in remote.signIn.cancel() }
                                return
                            }
                        }
                        // WebView2 doesn't say which frame posted here, so only a page showing
                        // the server's own document is heard; the server's page has no frames,
                        // and the bridge is only ever in the top frame.
                        guard let window = windows[number],
                            window.remote.policy?.isServerPage(window.address) == true,
                            let message = RemoteBridgeMessage(json: posted)
                        else { return }
                        window.remote.windows.received(message, from: window)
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
                    let service = window.remote.openURL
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
                    // A page of the app's own that fails to load isn't the server's being
                    // unreachable, and showing another such page would only fail the same way.
                    guard let window = windows[number], let policy = window.remote.policy,
                        !window.showsShellPage
                    else {
                        return
                    }
                    let retriesClosure =
                        if case .closure = window.remote.launch.source { true } else { false }
                    window.showShellPage(
                        RemotePolicy.unreachablePage(
                            app: window.remote.name, server: policy.server,
                            problem: Win32RemoteGroup.describe(status),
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
                            window.remote.application?.sessionEnding()
                        }
                        return 0
                    case UInt32(SPAR_WM_SIZE):
                        if let page = window.page { spar_wv2_fit(page) }
                    case UInt32(SPAR_WM_SETFOCUS):
                        if let page = window.page { spar_wv2_focus(page) }
                    case UInt32(SPAR_WM_ACTIVATE):
                        // The low word is WA_INACTIVE (0) when the window stops being active.
                        window.remote.windows.keyChanged(window, isKey: wparam & 0xFFFF != 0)
                    case UInt32(SPAR_WM_SETTINGCHANGE):
                        spar_win_follow_theme(window.handle)
                    case UInt32(SPAR_WM_CLOSE) where !window.hasLeft:
                        // The page leaves first, so the session lets the window go at once; the
                        // window closes once it has.
                        window.savePlacement()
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

    extension Win32RemoteGroup {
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
