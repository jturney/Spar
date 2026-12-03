// SparHostAppKit: the macOS host. Swift runs as a normal process and drives a WKWebView that
// loads the renderer from the app:// scheme; SparNative serves the page and SparWebKit shows it.

#if os(macOS)
    import AppKit
    import Foundation
    import SparCore
    import SparNative
    import SparRuntime
    import SparWebKit
    import WebKit

    #if DEBUG
        import SparDevTools
    #endif

    /// Runs a Spar app in a native `WKWebView`, with Swift in this process.
    ///
    /// The web view loads only `app://spar/`, which this host serves: the page, the renderer and
    /// its stylesheet come from SparNative's resources, under a Content Security Policy that
    /// allows nothing else. `docs/desktop.md` describes the transport.
    @MainActor
    public final class DesktopHost {
        private let page: WebKitPage
        private var server: PageServer { page.server }

        /// The web view the app renders into.
        public var webView: WKWebView { page.webView }

        /// Creates a host for the app whose root view `makeRoot` returns. Call ``load()`` to
        /// start it.
        ///
        /// - Parameters:
        ///   - scheduler: Decides when update passes run.
        ///   - logRenders: Whether to report each view that re-renders, and why.
        ///   - makeRoot: Makes the root view, once the renderer has said `hello`.
        public convenience init(
            scheduler: any FrameScheduler = TaskFrameScheduler(),
            logRenders: Bool = false,
            makeRoot: @escaping @MainActor () -> any View
        ) {
            self.init(
                scheduler: scheduler, logRenders: logRenders, focusedValues: nil,
                makeRoot: makeRoot)
        }

        /// Creates a host whose views publish `.focusedSceneValue`s to a window's store.
        package init(
            scheduler: any FrameScheduler = TaskFrameScheduler(),
            logRenders: Bool = false,
            focusedValues: FocusedValueStore?,
            plugins: [any FrameworkPlugin.Type] = [],
            pluginDirectory: URL? = nil,
            extensions: DesktopExtensions? = nil,
            appAssets: AppAssets? = AppAssets.discover(),
            openURL: OpenURLService? = nil,
            makeRoot: @escaping @MainActor () -> any View
        ) {
            page = WebKitPage(
                server: PageServer(
                    scheduler: scheduler, logRenders: logRenders, focusedValues: focusedValues,
                    plugins: plugins, pluginDirectory: pluginDirectory, extensions: extensions,
                    appAssets: appAssets, openURL: openURL, makeRoot: makeRoot))
        }

        /// Loads the page; the app mounts when the renderer says `hello`.
        public func load() {
            page.load()
        }

        /// Tells the page how much of its top the window's title bar covers, so content starts
        /// below it.
        package func setSafeAreaTop(_ points: Double) {
            server.setSafeAreaTop(points)
        }

        /// Stops the web view drawing its own background, so a window's vibrancy shows wherever
        /// the page is clear.
        ///
        /// WebKit has no public API for this. Like other web-view shells, it sets the web view's
        /// `drawsBackground` through key-value coding, after checking the web view still
        /// answers to it, so a future WebKit can't crash the app over it. Key-value coding finds
        /// the setter as `setDrawsBackground:` or `_setDrawsBackground:`, which WebKit uses today.
        ///
        /// - Returns: Whether the background is off.
        @discardableResult
        package func clearBackground() -> Bool {
            let setters = ["setDrawsBackground:", "_setDrawsBackground:"]
            guard setters.contains(where: { webView.responds(to: NSSelectorFromString($0)) }) else {
                server.report(
                    .warning, "this WebKit can't draw a clear background; sidebars will be opaque")
                return false
            }
            webView.setValue(false, forKey: "drawsBackground")
            return webView.value(forKey: "drawsBackground") as? Bool == false
        }

        /// The navigation history of this host's page.
        package var navigationHistory: NavigationHistory? { server.navigationHistory }

        /// Whether this host's page shows the layout overlay.
        package var layoutOverlay: LayoutOverlay? { server.layoutOverlay }

        #if DEBUG
            /// The graph inspector of this host's page, once the app is running.
            package var graphInspector: GraphInspector? { server.graphInspector }
        #endif

        /// Receives each message an extension instance's session sends, with its session id.
        package var onInstanceMessage: (@MainActor (_ session: String, _ message: String) -> Void)?
        {
            get { server.onInstanceMessage }
            set { server.onInstanceMessage = newValue }
        }

        /// How long the host waits before answering a fetch for frames, for tests.
        package var frameDelay: Duration {
            get { server.frameDelay }
            set { server.frameDelay = newValue }
        }

        /// Navigations the host refused, newest last.
        package var blockedNavigations: [URL] { server.blockedNavigations }

        /// What the connection and the host reported, newest last.
        package var reports: [(level: RendererConnection.Level, message: String)] {
            server.reports
        }

        /// Sends encoded frames to an extension instance's session.
        package func send(_ bytes: [UInt8], toSession session: String) {
            server.send(bytes, toSession: session)
        }

        /// Ends an extension instance's session.
        package func closeSession(_ session: String, failure: String? = nil) {
            server.closeSession(session, failure: failure)
        }

        /// How many extension helpers have been launched, for tests.
        package var extensionLaunchCount: Int { server.extensionLaunchCount }

        /// The process id of an extension's running helper, for tests.
        package func extensionProcessID(_ id: String) -> Int32? { server.extensionProcessID(id) }

        /// Ends this page's extension instances, as its window closes.
        package func detachExtensions() { server.detachExtensions() }
    }
#endif
