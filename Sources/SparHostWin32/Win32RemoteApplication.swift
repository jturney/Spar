// A desktop app on Windows whose page, and the app behind it, come from a Spar server: a Win32
// window with WebView2 on the server's page, and nothing of the app's own code.

#if os(Windows)
    import CWebView2
    import Foundation
    import SparNative
    import WinSDK

    /// A Windows app that shows a Spar server's app in a window of its own.
    ///
    /// The window loads the server's page, signs in on the server's own pages as a browser does,
    /// and goes nowhere else: other links open in the user's browser. When the server can't be
    /// reached, it says so, with a button that tries again. The app's commands are in the
    /// page's menu bar.
    @MainActor
    package final class Win32RemoteApplication {
        /// The running app.
        private static var running: Win32RemoteApplication?
        /// Each live app, by the number its callbacks carry.
        private static var apps: [Int: Win32RemoteApplication] = [:]
        private static var nextNumber = 1

        package let name: String
        package let policy: RemotePolicy
        /// The `HWND`.
        package let handle: UnsafeMutableRawPointer
        /// The shim's page.
        private var page: UnsafeMutableRawPointer?
        private let number: Int
        private var isClosed = false
        /// Whether WebView2 made the web view; `nil` until it answers.
        package private(set) var isReady: Bool?
        /// Opens a page outside the app; tests watch it instead.
        package var openOutside: @MainActor (URL) -> Void = { url in
            _ = url.absoluteString.withCString(encodedAs: UTF16.self) { address in
                "open".withCString(encodedAs: UTF16.self) { verb in
                    ShellExecuteW(nil, verb, address, nil, nil, SW_SHOWNORMAL)
                }
            }
        }
        /// Called once the window is gone.
        package var onDestroy: (@MainActor () -> Void)?

        package init(name: String, policy: RemotePolicy, userData: URL) {
            self.name = name
            self.policy = policy
            number = Self.nextNumber
            Self.nextNumber += 1
            guard
                let handle = spar_win_new(
                    name, Int32.min, Int32.min, 1100, 760, Self.procedure,
                    UnsafeMutableRawPointer(bitPattern: number))
            else {
                fatalError("Windows couldn't make a window: \(String(cString: spar_wv2_error()))")
            }
            self.handle = handle
            Self.apps[number] = self
            spar_win_follow_theme(handle)
            guard Win32Page.loadWebView2() else {
                isReady = false
                return
            }
            var callbacks = spar_wv2_callbacks()
            callbacks.context = UnsafeMutableRawPointer(bitPattern: number)
            callbacks.ready = Self.ready
            callbacks.allows = Self.allows
            callbacks.new_window = Self.newWindow
            callbacks.title = Self.titleChanged
            callbacks.navigation_failed = Self.navigationFailed
            callbacks.process_failed = Self.processFailed
            page = spar_wv2_page_new(handle, userData.path, &callbacks)
            // The server describes the session as a desktop app's by it.
            if let page {
                spar_wv2_add_user_agent(page, RemotePolicy.userAgentToken)
            }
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

        /// Shows the window, and loads the server's page in it.
        package func show() {
            spar_win_show(handle, 0)
            load()
        }

        /// Loads the server's page.
        package func load() {
            if let page {
                spar_wv2_navigate(page, policy.server.absoluteString)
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

        /// Closes the window at once.
        package func close() {
            guard !isClosed else { return }
            spar_win_destroy(handle)
        }

        /// Whether the web view may load `url`; a page it may not opens outside, if it's one.
        private func decide(_ url: URL?) -> Bool {
            switch policy.decide(url) {
            case .allow:
                return true
            case .openOutside:
                if let url { openOutside(url) }
                return false
            case .refuse:
                return false
            }
        }

        private func finish() {
            guard !isClosed else { return }
            isClosed = true
            Self.apps[number] = nil
            if let page {
                spar_wv2_close(page)
            }
            page = nil
            onDestroy?()
        }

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

        // MARK: Callbacks

        // WebView2 calls these on the thread that made the page, the main thread. Their pointers
        // cross into the main actor as numbers, and C strings become Swift strings before the hop.

        private static let ready: @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void =
            { context, ok, _ in
                let number = Int(bitPattern: context)
                MainActor.assumeIsolated {
                    guard let app = apps[number] else { return }
                    app.isReady = ok != 0
                    if ok == 0 {
                        FileHandle.standardError.write(
                            Data(
                                "[Spar] error: WebView2 couldn't make the web view: \(String(cString: spar_wv2_error()))\n"
                                    .utf8))
                    }
                }
            }

        private static let allows:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Int32 = {
                context, uri in
                let number = Int(bitPattern: context)
                let url = uri.flatMap { URL(string: String(cString: $0)) }
                return MainActor.assumeIsolated { apps[number]?.decide(url) == true ? 1 : 0 }
            }

        /// A link that would open a new window loads in this one if it may.
        private static let newWindow:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void = {
                context, uri in
                let number = Int(bitPattern: context)
                let url = uri.flatMap { URL(string: String(cString: $0)) }
                MainActor.assumeIsolated {
                    guard let app = apps[number], app.decide(url), let url, let page = app.page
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
                    guard let app = apps[number] else { return }
                    // A document without a title of its own is titled by its address.
                    let shown = title.isEmpty || title.contains("://") ? app.name : title
                    spar_win_set_title(app.handle, shown)
                }
            }

        private static let navigationFailed:
            @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void = { context, status in
                let number = Int(bitPattern: context)
                MainActor.assumeIsolated {
                    guard let app = apps[number], let page = app.page else { return }
                    spar_wv2_navigate_to_string(
                        page,
                        RemotePolicy.unreachablePage(
                            app: app.name, server: app.policy.server,
                            problem: describe(status)))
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
                    box.done(json.flatMap(CompletionBox.text))
                }
            }

        // MARK: Messages

        private static let procedure:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32, UInt, Int,
                UnsafeMutablePointer<Int32>?
            ) -> Int = { context, _, message, _, _, _ in
                // Every message also goes on to Windows' default handling.
                let number = Int(bitPattern: context)
                return MainActor.assumeIsolated {
                    guard let app = apps[number] else { return 0 }
                    switch message {
                    case UInt32(SPAR_WM_SIZE):
                        if let page = app.page { spar_wv2_fit(page) }
                    case UInt32(SPAR_WM_SETFOCUS):
                        if let page = app.page { spar_wv2_focus(page) }
                    case UInt32(SPAR_WM_SETTINGCHANGE):
                        spar_win_follow_theme(app.handle)
                    case UInt32(SPAR_WM_DESTROY):
                        app.finish()
                    default:
                        break
                    }
                    return 0
                }
            }
    }
#endif
