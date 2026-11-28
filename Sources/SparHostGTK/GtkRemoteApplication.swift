// A desktop app on Linux whose page, and the app behind it, come from a Spar server: a GTK window
// with a WebKitGTK web view on the server's page, and nothing of the app's own code.

#if os(Linux)
    import CGtk
    import Foundation
    import SparNative

    /// A Linux app that shows a Spar server's app in a window of its own.
    ///
    /// The window loads the server's page, signs in on the server's own pages as a browser does,
    /// and goes nowhere else: other links open in the user's browser. When the server can't be
    /// reached, it says so, with a button that tries again. The app's commands are in the
    /// page's menu bar.
    @MainActor
    package final class GtkRemoteApplication {
        /// The running app, made when GTK first activates it.
        private static var running: GtkRemoteApplication?
        private static var launch: (name: String, policy: RemotePolicy)?
        /// Each live app, by its web view, for the signals.
        private static var apps: [UnsafeMutableRawPointer: GtkRemoteApplication] = [:]

        package let name: String
        package let policy: RemotePolicy
        package let window: UnsafeMutableRawPointer
        /// The `WebKitWebView`.
        package let webView: UnsafeMutableRawPointer
        /// Opens a page outside the app; tests watch it instead.
        package var openOutside: @MainActor (URL) -> Void = { url in
            spar_open_uri(url.absoluteString)
        }

        package init(name: String, policy: RemotePolicy, application: UnsafeMutableRawPointer?) {
            self.name = name
            self.policy = policy
            #if DEBUG
                let inspectable: gboolean = 1
            #else
                let inspectable: gboolean = 0
            #endif
            guard let view = spar_web_view_new(inspectable),
                let window = spar_window_new(application)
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
            Self.apps[view] = self
            spar_signal_connect(
                view, "decide-policy",
                unsafeBitCast(GtkRemoteApplication.decidePolicy, to: GCallback.self), view)
            // A window the page's script asks for comes here, not to "decide-policy".
            spar_signal_connect(
                view, "create", unsafeBitCast(GtkRemoteApplication.create, to: GCallback.self),
                view)
            spar_signal_connect(
                view, "load-failed",
                unsafeBitCast(GtkRemoteApplication.loadFailed, to: GCallback.self), view)
            spar_signal_connect(
                view, "notify::title",
                unsafeBitCast(GtkRemoteApplication.titleChanged, to: GCallback.self), view)
        }

        /// Runs the app until the user quits. Doesn't return.
        package static func run(name: String, policy: RemotePolicy) -> Never {
            launch = (name, policy)
            MainLoop.runMainQueueInGTK()
            let identifier = ApplicationID.forApp(named: name)
            let status = spar_application_run(
                identifier, unsafeBitCast(activate, to: GCallback.self))
            exit(status)
        }

        private static let activate:
            @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = {
                application, _ in
                let address = application.map { UInt(bitPattern: $0) }
                MainActor.assumeIsolated {
                    if let running {
                        spar_window_present(running.window)
                        return
                    }
                    guard let launch,
                        let application = address.flatMap({
                            UnsafeMutableRawPointer(bitPattern: $0)
                        })
                    else { return }
                    let program = CommandLine.arguments.first.map {
                        URL(fileURLWithPath: $0).lastPathComponent
                    }
                    spar_set_application_name(launch.name, program ?? launch.name)
                    let remote = GtkRemoteApplication(
                        name: launch.name, policy: launch.policy, application: application)
                    running = remote
                    remote.show()
                }
            }

        /// Shows the window, and loads the server's page in it.
        package func show() {
            spar_window_show(window, webView, name, 1100, 760)
            load()
        }

        /// Loads the server's page.
        package func load() {
            spar_web_view_load(webView, policy.server.absoluteString)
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

        /// Closes the window, as the app quits.
        package func close() {
            Self.apps[webView] = nil
            spar_window_destroy(window)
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

        private func showUnreachable(_ problem: String) {
            spar_web_view_load_html(
                webView,
                RemotePolicy.unreachablePage(app: name, server: policy.server, problem: problem))
        }

        // MARK: Signals

        // GTK calls these on the main thread. Their pointers cross into the main actor as
        // addresses, which are Sendable, and C strings become Swift strings before the hop.

        private static func app(at address: UInt) -> GtkRemoteApplication? {
            UnsafeMutableRawPointer(bitPattern: address).flatMap { apps[$0] }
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
                let allowed = MainActor.assumeIsolated { () -> Bool in
                    guard let app = app(at: address) else { return false }
                    let allowed = app.decide(url)
                    // A link that would open a new window loads in this one if it may.
                    if allowed, !inWindow, let url {
                        spar_web_view_load(app.webView, url.absoluteString)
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
                MainActor.assumeIsolated {
                    guard let app = app(at: address), app.decide(url), let url else { return }
                    spar_web_view_load(app.webView, url.absoluteString)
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
                MainActor.assumeIsolated { app(at: address)?.showUnreachable(problem) }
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
                    guard let app = app(at: address) else { return }
                    spar_window_set_title(app.window, title.isEmpty ? app.name : title)
                }
            }
    }

    /// A script's completion, kept until WebKit calls back.
    private final class RemoteEvaluation {
        let done: @MainActor (String?) -> Void

        init(_ done: @escaping @MainActor (String?) -> Void) {
            self.done = done
        }
    }
#endif
