// A desktop app on macOS whose page, and the app behind it, come from a Spar server: a window
// with a web view on the server's page, and nothing of the app's own code.

#if os(macOS)
    import AppKit
    import SparNative
    import WebKit

    /// A macOS app that shows a Spar server's app in a window of its own.
    ///
    /// The window loads the server's page, signs in on the server's own pages as a browser does,
    /// and goes nowhere else: other links open in the user's browser. When the server can't be
    /// reached, it says so, with a button that tries again. The menu bar has the standard menus;
    /// the app's own commands are in the page's menu bar.
    @MainActor
    package final class RemoteApplication: NSObject, NSWindowDelegate, WKNavigationDelegate,
        WKUIDelegate
    {
        /// The running app, kept alive for as long as it runs.
        private static var running: RemoteApplication?

        package let name: String
        package let policy: RemotePolicy
        package let window: NSWindow
        package let webView: WKWebView
        private let menuBar: MenuBar
        private var titleObservation: NSKeyValueObservation?
        /// Opens a page outside the app; tests watch it instead.
        package var openOutside: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }

        package init(name: String, policy: RemotePolicy) {
            self.name = name
            self.policy = policy
            let configuration = WKWebViewConfiguration()
            // The server describes the session as a desktop app's by it.
            configuration.applicationNameForUserAgent = RemotePolicy.userAgentToken
            webView = WKWebView(frame: .zero, configuration: configuration)
            #if DEBUG
                webView.isInspectable = true
            #endif
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false)
            menuBar = MenuBar(appName: name, commandSources: [])
            super.init()
            window.title = name
            window.isReleasedWhenClosed = false
            window.contentView = webView
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("Spar remote \(name)")
            webView.navigationDelegate = self
            webView.uiDelegate = self
            titleObservation = webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let title = view.title ?? ""
                    self.window.title = title.isEmpty ? self.name : title
                }
            }
        }

        /// Runs the app until the user quits. Doesn't return.
        package static func run(name: String, policy: RemotePolicy) -> Never {
            let application = NSApplication.shared
            application.setActivationPolicy(.regular)
            let remote = RemoteApplication(name: name, policy: policy)
            running = remote
            application.delegate = remote.delegate
            remote.menuBar.install(in: application)
            remote.load()
            remote.window.makeKeyAndOrderFront(nil)
            application.activate()
            application.run()
            exit(0)
        }

        private let delegate = QuitsWithLastWindow()

        /// Loads the server's page.
        package func load() {
            webView.load(URLRequest(url: policy.server))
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
                    app: name, server: policy.server, problem: error.localizedDescription),
                baseURL: nil)
        }

        // MARK: The window

        package func windowWillClose(_ notification: Notification) {
            webView.stopLoading()
        }
    }

    /// Quits the app when its window closes.
    private final class QuitsWithLastWindow: NSObject, NSApplicationDelegate {
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
            true
        }
    }
#endif
