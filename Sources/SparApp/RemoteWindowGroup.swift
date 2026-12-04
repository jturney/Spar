// A scene of windows whose pages, and the app behind them, come from a Spar server, beside the
// app's own scenes (docs/desktop.md, "Remote windows beside local ones").

#if !os(WASI)
    import Foundation

    /// Windows that show a Spar server's app, beside the app's own windows.
    ///
    /// ```swift
    /// @main
    /// struct ViewerApp: App {
    ///     var body: some Scene {
    ///         RemoteWindowGroup(server: { secret in try await LocalServer.start(secret: secret) })
    ///             .onQuit { await LocalServer.stop() }
    ///         Settings { ConnectionSettingsView() }
    ///     }
    /// }
    /// ```
    ///
    /// Each window loads the server's page and signs in on the server's own pages, as a browser
    /// does; `allowedNavigation` names the other origins the user may need, such as a
    /// single-sign-on provider's, as `https://login.example`. Every other link opens in the
    /// user's browser. When the server can't be reached, or its closure throws, the window says
    /// so, with a button that tries again, and, when the app has a ``Settings`` scene, one that
    /// opens it. `@Environment(\.remoteConnection)` and `RemoteApp.connection` follow the
    /// group's server, as they do for `RemoteApp.run`.
    ///
    /// The first window opens when the app starts, if this is the app's first scene, as the
    /// first ``WindowGroup`` does. The other windows are the ones the server's session opens;
    /// ``EnvironmentValues/openWindow`` names the app's own groups only.
    /// ``Scene/defaultSize(width:height:)`` sizes the first window, and the first window
    /// remembers where the user left it.
    ///
    /// The menu bar is the session's while one of its windows is key, with the app's own
    /// ``CommandMenu``s before its Window menu, a `CommandGroup(after: .appInfo)` after its About
    /// item, and the Settings item where the platform puts it; while one of the app's own
    /// windows is key, it's the app's. A command's ``FocusedValue`` is `nil` while a remote window is key:
    /// those windows publish no focused values to this process.
    ///
    /// The app quits when its last window closes, counting the remote windows and the app's own
    /// but not the settings window, unless a ``MenuBarExtra`` is in the menu bar. The remote
    /// windows' pages can't reach the app's own pages or anything they serve.
    ///
    /// An app has one `RemoteWindowGroup`; a second is ignored, with a warning. macOS, Linux and
    /// Windows show it. The browser, WebAssembly and a server's sessions ignore it, so an app
    /// whose only scene is a `RemoteWindowGroup` has nothing to show there.
    public struct RemoteWindowGroup: Scene {
        package let title: String?
        package let allowedNavigation: [String]
        package let server: RemoteServerSource

        /// A group of windows on a server at a fixed address.
        ///
        /// - Parameters:
        ///   - title: The windows' title until the page sets one; by default, the app's name.
        ///   - server: The server's address, whose page the first window loads.
        ///   - allowedNavigation: The origins the windows may load besides the server's, such
        ///     as a single-sign-on provider's.
        public init(_ title: String? = nil, server: URL, allowedNavigation: [String] = []) {
            self.title = title
            self.allowedNavigation = allowedNavigation
            self.server = .fixed(server)
        }

        /// A group of windows on a server the app starts or finds itself.
        ///
        /// The first window opens at once and says it's starting; it loads the server's page
        /// when `server` returns its address, and shows why, with a Try Again button, if it
        /// throws.
        ///
        /// - Parameters:
        ///   - title: The windows' title until the page sets one; by default, the app's name.
        ///   - allowedNavigation: The origins the windows may load besides the server's. Don't
        ///     list another server on this machine: the secret's cookie would go to it too.
        ///   - server: Starts or finds the server and returns its address, once the server
        ///     accepts connections. It runs on the main actor when the first window opens, and
        ///     again whenever the user chooses Try Again or the app calls
        ///     `RemoteConnection.restart()`. Bound any wait for the server inside it, and throw an
        ///     error that says what went wrong: the window shows it, and Spar sets no timeout of
        ///     its own. `secret` is a new random string each time, 64 hexadecimal digits made by
        ///     Spar: give it to the server, which must refuse sessions that don't present it
        ///     (`SparServer.Configuration.desktopSecret`). For an address on this machine, the
        ///     app sends it with every request as the `spar-desktop` cookie. Hand it to the
        ///     server through a pipe on its standard input or its environment, never its command
        ///     line, which other users can read.
        public init(
            _ title: String? = nil, allowedNavigation: [String] = [],
            server: @escaping @MainActor (_ secret: String) async throws -> URL
        ) {
            self.title = title
            self.allowedNavigation = allowedNavigation
            self.server = .closure(server)
        }

        /// A group of windows on the server `source` names.
        package init(
            _ title: String?, source: RemoteServerSource, allowedNavigation: [String]
        ) {
            self.title = title
            self.allowedNavigation = allowedNavigation
            server = source
        }

        /// Primitive scenes have no body.
        public var body: Never { primitiveBody(of: Self.self) }
    }

    extension RemoteWindowGroup: RemoteWindowGroupProtocol {
        package var remoteTitle: String? { title }
        package var remoteAllowedNavigation: [String] { allowedNavigation }
        package var remoteServer: RemoteServerSource { server }
    }
#endif
