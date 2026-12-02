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
        package let policy: RemotePolicy
        /// The folder every window's WebView2 keeps its profile in, so they share sign-ins.
        package let userData: URL
        package let windows: RemoteWindows<Win32RemoteWindow>
        /// Opens a page outside the app; tests watch it instead.
        package var openOutside: @MainActor (URL) -> Void = { url in
            _ = url.absoluteString.withCString(encodedAs: UTF16.self) { address in
                "open".withCString(encodedAs: UTF16.self) { verb in
                    ShellExecuteW(nil, verb, address, nil, nil, SW_SHOWNORMAL)
                }
            }
        }
        /// Called once the last window is gone.
        package var onDestroy: (@MainActor () -> Void)?

        package init(name: String, policy: RemotePolicy, userData: URL) {
            self.name = name
            self.policy = policy
            self.userData = userData
            // The windows' callbacks reach the app through a box, set once the app exists.
            let owner = Win32RemoteOwner()
            windows = RemoteWindows(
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
        }

        /// Runs the app until the user quits. Doesn't return.
        package static func run(name: String, policy: RemotePolicy) -> Never {
            let remote = Win32RemoteApplication(
                name: name, policy: policy,
                userData: Win32AppWindow.userDataFolder(appName: name))
            remote.onDestroy = { spar_win_quit(0) }
            running = remote
            remote.show()
            exit(MainLoop.run())
        }

        /// The window the app starts with.
        package var firstWindow: Win32RemoteWindow { windows.windows[0] }

        /// Whether WebView2 made the first window's web view; `nil` until it answers.
        package var isReady: Bool? { firstWindow.isReady }

        /// Shows the first window, and loads the server's page in it.
        package func show() {
            firstWindow.show()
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
            firstWindow.setCookie(cookie)
        }

        /// Removes the `spar-desktop` cookie for `host` from the shared profile.
        package func removeCookie(host: String) {
            firstWindow.removeCookie(host: host)
        }

        /// The cookies the shared profile would send to `url`, a line each, as
        /// `name=value domain=<host> httponly=<0|1> session=<0|1> samesite=<0|1|2>`; for tests.
        package func cookies(for url: URL) async -> String {
            await firstWindow.cookies(for: url)
        }

        fileprivate func didClose(_ window: Win32RemoteWindow) {
            windows.remove(window)
            if windows.windows.isEmpty {
                onDestroy?()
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
                for open in windows.windows {
                    open.close()
                }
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
            callbacks.title = Self.titleChanged
            callbacks.navigation_failed = Self.navigationFailed
            callbacks.process_failed = Self.processFailed
            page = spar_wv2_page_new(handle, app.userData.path, &callbacks)
            guard let page else { return }
            // The server describes the session as a desktop app's by it.
            spar_wv2_add_user_agent(page, RemotePolicy.userAgentToken)
            // The server's pages get the bridge, which posts through WebView2's message channel.
            let bridge = app.policy.bridgeScript(
                platform: "windows", nativeMenus: false, join: join,
                post: "(message) => window.chrome.webview.postMessage(message)")
            withCStrings([bridge]) { pointers in
                spar_wv2_set_scripts(page, pointers, 1)
            }
        }

        /// Shows the window, and loads the server's page in it.
        package func show() {
            spar_win_show(handle, 0)
            load()
        }

        /// Loads the server's page.
        package func load() {
            if let page {
                spar_wv2_navigate(page, app.policy.server.absoluteString)
            }
        }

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

        fileprivate func removeCookie(host: String) {
            guard let page else { return }
            spar_wv2_delete_cookie(page, DesktopCookie.name, host)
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
            guard app.policy.isServerPage(address), let script = RemotePolicy.deliverScript(message)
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
        private func leave(then done: @escaping @MainActor () -> Void) {
            guard !hasLeft, app.policy.isServerPage(address),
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
            switch app.policy.decide(url) {
            case .allow:
                return true
            case .openOutside:
                if let url { app.openOutside(url) }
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
                        FileHandle.standardError.write(
                            Data(
                                "[Spar] error: WebView2 couldn't make the web view: \(String(cString: spar_wv2_error()))\n"
                                    .utf8))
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
                        // WebView2 doesn't say which frame posted here, so only a page showing
                        // the server's own document is heard; the server's page has no frames,
                        // and the bridge is only ever in the top frame.
                        guard let window = windows[number],
                            window.app.policy.isServerPage(window.address),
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
                    spar_wv2_navigate(page, url.absoluteString)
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
                    guard let window = windows[number], let page = window.page else { return }
                    spar_wv2_navigate_to_string(
                        page,
                        RemotePolicy.unreachablePage(
                            app: window.app.name, server: window.app.policy.server,
                            problem: Win32RemoteApplication.describe(status)))
                }
            }

        private static let processFailed: @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void =
            { _, kind in
                MainActor.assumeIsolated {
                    FileHandle.standardError.write(
                        Data("[Spar] error: a WebView2 process failed (kind \(kind))\n".utf8))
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
                let isHandled = MainActor.assumeIsolated { () -> Bool in
                    guard let window = windows[number] else { return false }
                    switch message {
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
                        return true
                    case UInt32(SPAR_WM_DESTROY):
                        window.finish()
                    default:
                        break
                    }
                    return false
                }
                if isHandled {
                    handled?.pointee = 1
                }
                return 0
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
