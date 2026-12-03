// SparWebKit: a page server's web view where WebKit is the system's, on macOS and iOS: the
// WKWebView, its app:// scheme handler, its message channel and its navigation guard.

#if os(macOS) || os(iOS)
    import Foundation
    import SparNative
    import WebKit

    /// A `WKWebView` showing a ``PageServer``'s page.
    ///
    /// The web view loads only what the server answers for `app://`; it refuses every other
    /// navigation, and any link that would open a new window.
    @MainActor
    package final class WebKitPage: PageView {
        /// The web view the app renders into.
        package let webView: WKWebView
        package let server: PageServer
        private let schemeHandler = SchemeHandler()
        private let messageHandler = MessageHandler()
        private let navigationGuard = NavigationGuard()

        package init(server: PageServer) {
            self.server = server
            let configuration = WKWebViewConfiguration()
            configuration.setURLSchemeHandler(schemeHandler, forURLScheme: "app")
            configuration.userContentController.add(messageHandler, name: "spar")
            webView = WKWebView(frame: .zero, configuration: configuration)
            webView.navigationDelegate = navigationGuard
            webView.uiDelegate = navigationGuard
            #if DEBUG
                webView.isInspectable = true
            #endif
            schemeHandler.server = server
            messageHandler.server = server
            navigationGuard.server = server
            server.attach(self)
        }

        /// Loads the page; the app mounts when the renderer says `hello`.
        package func load() {
            if let url = PageServer.pageURL {
                webView.load(URLRequest(url: url))
            }
        }

        package func setPageScripts(_ scripts: [String], runningNow latest: String?) {
            let controller = webView.configuration.userContentController
            controller.removeAllUserScripts()
            for script in scripts {
                controller.addUserScript(
                    WKUserScript(
                        source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            if let latest {
                webView.evaluateJavaScript(latest, completionHandler: nil)
            }
        }
    }

    /// A WebKit scheme task as the server sees it. The handler keeps one per task, so the task's
    /// start and stop reach the server as the same request.
    @MainActor
    private final class WebKitRequest: SchemeRequest {
        let task: any WKURLSchemeTask
        /// Runs once the request is answered, so the handler forgets it.
        var onAnswered: (@MainActor () -> Void)?

        init(_ task: any WKURLSchemeTask) {
            self.task = task
        }

        var url: URL? { task.request.url }

        func respond(status: Int, headers: [String: String], body: Data) {
            guard let url,
                let response = HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
            else { return }
            task.didReceive(response)
            task.didReceive(body)
            task.didFinish()
            onAnswered?()
            onAnswered = nil
        }
    }

    // WebKit keeps strong references to these, so each holds the server weakly.

    @MainActor
    private final class SchemeHandler: NSObject, WKURLSchemeHandler {
        weak var server: PageServer?
        /// The request made for each task that is neither answered nor stopped.
        private var requests: [ObjectIdentifier: WebKitRequest] = [:]

        func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
            let key = ObjectIdentifier(urlSchemeTask)
            let request = WebKitRequest(urlSchemeTask)
            request.onAnswered = { [weak self] in self?.requests[key] = nil }
            requests[key] = request
            server?.start(request)
        }

        func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
            guard let request = requests.removeValue(forKey: ObjectIdentifier(urlSchemeTask))
            else { return }
            server?.stop(request)
        }
    }

    @MainActor
    private final class MessageHandler: NSObject, WKScriptMessageHandler {
        weak var server: PageServer?

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            // The app's session posts its messages as they are; an extension instance's session
            // posts each with its session id.
            if let text = message.body as? String {
                server?.receive(text)
            } else if let tagged = message.body as? [String: Any],
                let session = tagged["session"] as? String, let text = tagged["message"] as? String
            {
                server?.receive(text, session: session)
            }
        }
    }

    @MainActor
    private final class NavigationGuard: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var server: PageServer?

        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            // A link the user followed to a new window, by a click, a middle click or a Command
            // click, opens in the default browser; the window stays where it is.
            if navigationAction.navigationType == .linkActivated,
                navigationAction.targetFrame == nil || navigationAction.buttonNumber == 2
                    || navigationAction.modifierFlags.contains(.command)
            {
                server?.openLink(navigationAction.request.url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(
                server?.allows(navigationAction.request.url) == true ? .allow : .cancel)
        }

        /// Links that would open a new window open outside, and a script's window is refused.
        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.navigationType == .linkActivated {
                server?.openLink(navigationAction.request.url)
            } else {
                _ = server?.allows(navigationAction.request.url)
            }
            return nil
        }
    }
#endif
