// SparUI: the umbrella module apps import: SparApp, and the hosts that run an app in the
// browser and on the desktop, with `App.main()` to pick one.

@_exported import SparApp

#if os(WASI)
    import SparWasm
#elseif os(macOS)
    import SparHostAppKit
    import SparNative
#elseif os(Linux)
    import SparHostGTK
    import SparNative
#elseif os(Windows)
    import SparHostWin32
    import SparNative
#endif

extension App {
    /// Runs the app on the current platform's backend.
    ///
    /// In WebAssembly, the page shows the first ``WindowGroup`` without a value type. On macOS,
    /// the app opens that group's window and the others on request, with the app's commands in
    /// the menu bar. On Linux, it does the same with GTK and WebKitGTK, and on Windows with Win32
    /// and WebView2.
    @MainActor public static func main() {
        #if os(WASI)
            guard let root = browserRoot() else { return }
            WasmHost.run(plugins: Self.plugins, appName: Self.appName, withRuntime: root)
        #elseif os(macOS)
            registerAssetsSource()
            SettingsBackend.current = UserDefaultsSettings()
            DesktopApplication.run(
                name: Self.appName, plugins: Self.plugins, prepare: RemoteConnection.follow
            ) { Self().body }
        #elseif os(Linux)
            registerAssetsSource()
            SettingsBackend.current = SettingsFile(
                file: SettingsFile.configFile(appName: Self.appName))
            GtkApplicationHost.run(
                name: Self.appName, plugins: Self.plugins, prepare: RemoteConnection.follow
            ) { Self().body }
        #elseif os(Windows)
            registerAssetsSource()
            SettingsBackend.current = SettingsFile(
                file: SettingsFile.appDataFile(appName: Self.appName))
            Win32ApplicationHost.run(
                name: Self.appName, plugins: Self.plugins, prepare: RemoteConnection.follow
            ) { Self().body }
        #else
            print(
                "\(Self.self) runs in the browser: build it with the Swift SDK for WebAssembly "
                    + "(see docs/examples.md)")
        #endif
    }
}

// Not in the browser's Wasm build, which has no desktop to run on.
#if !os(WASI)
    import Foundation
    import Observation

    /// A desktop app whose page, and the app behind it, come from a Spar server: it has none of the
    /// app's own code, only the server's address (`docs/server.md`, "Desktop apps on a server").
    ///
    /// ```swift
    /// RemoteApp.run(name: "Field Stations", server: URL(string: "https://stations.example")!)
    /// ```
    ///
    /// Its window loads the server's page and signs in on the server's own pages, as a browser
    /// does; `allowedNavigation` names the other origins the user may need, such as a single-sign-on
    /// provider's, as `https://login.example`. Every other link opens in the user's browser. When
    /// the server can't be reached, the window says so, with a button that tries again.
    public enum RemoteApp {
        /// Runs the app until the user quits. Doesn't return.
        ///
        /// - Parameters:
        ///   - name: The app's name, which its windows and its pages show.
        ///   - server: The server's address, whose page the first window loads.
        ///   - allowedNavigation: The origins the windows may load besides the server's, such
        ///     as a single-sign-on provider's.
        ///   - onQuit: Runs when the app is about to quit, after every window's page has told its
        ///     session it's leaving; the app waits for it, up to `quitTimeout`. See
        ///     ``run(name:allowedNavigation:server:onQuit:quitTimeout:)``.
        ///   - quitTimeout: How long the app waits for `onQuit`; then it's cancelled and the app
        ///     quits.
        @MainActor public static func run(
            name: String, server: URL, allowedNavigation: [String] = [],
            onQuit: (@MainActor () async -> Void)? = nil, quitTimeout: Duration = .seconds(3)
        ) -> Never {
            run(
                name: name,
                source: .fixed(server), allowedNavigation: allowedNavigation,
                onQuit: onQuit, quitTimeout: quitTimeout)
        }

        /// Runs the app until the user quits, with a server the app starts or finds itself.
        /// Doesn't return.
        ///
        /// The window opens at once and says it's starting; it loads the server's page when
        /// `server` returns its address, and shows why, with a Try Again button, if it throws.
        ///
        /// ```swift
        /// RemoteApp.run(
        ///     name: "Library",
        ///     server: { secret in try await LocalServer.start(secret: secret) },
        ///     onQuit: { await LocalServer.stop() })
        /// ```
        ///
        /// - Parameters:
        ///   - name: The app's name, which its windows and its pages show.
        ///   - allowedNavigation: The origins the windows may load besides the server's. Don't
        ///     list another server on this machine: the secret's cookie would go to it too.
        ///   - server: Starts or finds the server and returns its address, once the server
        ///     accepts connections. It runs on the main actor when the app has started, and again
        ///     whenever the user chooses Try Again or the app calls
        ///     ``RemoteConnection/restart()``. Bound any wait for the server inside it, and
        ///     throw an error that says what went wrong: the app shows it, and Spar sets no
        ///     timeout of its own. `secret` is a new random string each time, 64 hexadecimal
        ///     digits made by Spar: give it to the server, which must refuse sessions that don't
        ///     present it (`SparServer.Configuration.desktopSecret`). For an address on this
        ///     machine, the app sends it with every request as the `spar-desktop` cookie. Hand it
        ///     to the server through a pipe on its standard input or its environment, never its
        ///     command line, which other users can read.
        ///   - onQuit: Runs when the app is about to quit, whether by Quit, the last window
        ///     closing, a signal or the session ending, once, after every window's page has
        ///     told its session it's leaving. Use it to stop what the app started, such as the
        ///     server. The app waits for it, up to `quitTimeout`, then cancels it and quits; it
        ///     can't stop the quit. Work that blocks belongs off the main actor, such as in
        ///     `Task.detached`: a handler that blocks the main actor past `quitTimeout` and a
        ///     second more ends the app without waiting.
        ///   - quitTimeout: How long the app waits for `onQuit`. On Windows, when the user's
        ///     session ends, the app waits at most 2 seconds, since Windows gives an app 5.
        @MainActor public static func run(
            name: String, allowedNavigation: [String] = [],
            server: @escaping @MainActor (_ secret: String) async throws -> URL,
            onQuit: (@MainActor () async -> Void)? = nil, quitTimeout: Duration = .seconds(3)
        ) -> Never {
            run(
                name: name,
                source: .closure(server), allowedNavigation: allowedNavigation,
                onQuit: onQuit, quitTimeout: quitTimeout)
        }

        /// The connection to the server of the app ``run(name:allowedNavigation:server:onQuit:quitTimeout:)``
        /// runs, or of an app's ``RemoteWindowGroup`` on macOS, Linux and Windows: what its windows
        /// show, and a way to start the server again. Before the app runs, it's `starting`, and
        /// ``RemoteConnection/restart()`` does nothing.
        @MainActor public static var connection: RemoteConnection { RemoteConnection.shared }

        @MainActor private static func run(
            name: String, source: RemoteServerSource, allowedNavigation: [String],
            onQuit: (@MainActor () async -> Void)?, quitTimeout: Duration
        ) -> Never {
            // An app whose only scene is a remote window group, with the handler on it.
            let group = RemoteWindowGroup(
                nil, source: source, allowedNavigation: allowedNavigation)
            let scene: @MainActor () -> any Scene = {
                if let onQuit {
                    return group.onQuit(timeout: quitTimeout, perform: onQuit)
                }
                return group
            }
            #if os(macOS)
                DesktopApplication.run(name: name, prepare: RemoteConnection.follow, scene)
                exit(0)
            #elseif os(Linux)
                GtkApplicationHost.run(name: name, prepare: RemoteConnection.follow, scene)
            #else
                Win32ApplicationHost.run(name: name, prepare: RemoteConnection.follow, scene)
            #endif
        }
    }

    /// What a ``RemoteApp``'s windows show of its server, and a way to start it again.
    ///
    /// ```swift
    /// Button("Restart Server") { RemoteApp.connection.restart() }
    /// ```
    ///
    /// It's observable, so a view that reads ``state`` follows it.
    @MainActor @Observable
    public final class RemoteConnection {
        /// What the windows show.
        public enum State: Equatable, Sendable {
            /// The app's `server` closure is running; the window shows that the app is starting.
            case starting
            /// The closure returned this address, or the app's address is fixed; the window
            /// shows the server's page. It means the closure returned, not that the server
            /// answers.
            case ready(URL)
            /// The closure threw, saying this; the window shows it, with Try Again.
            case failed(String)
        }

        /// What the windows show.
        public private(set) var state: State = .starting

        @ObservationIgnored private var launch: RemoteLaunch?

        static let shared = RemoteConnection()

        private init() {}

        func connect(to launch: RemoteLaunch) {
            self.launch = launch
            state = Self.state(launch.state)
            launch.observe { [weak self] state in self?.state = Self.state(state) }
        }

        #if os(macOS)
            /// Follows `application`'s remote window group's server, if it has one.
            static func follow(_ application: DesktopApplication) {
                if let launch = application.remote?.launch {
                    shared.connect(to: launch)
                }
            }
        #elseif os(Linux)
            /// Follows `application`'s remote window group's server, if it has one.
            static func follow(_ application: GtkDesktopApplication) {
                if let launch = application.remote?.launch {
                    shared.connect(to: launch)
                }
            }
        #elseif os(Windows)
            /// Follows `application`'s remote window group's server, if it has one.
            static func follow(_ application: Win32DesktopApplication) {
                if let launch = application.remote?.launch {
                    shared.connect(to: launch)
                }
            }
        #endif

        private static func state(_ state: RemoteLaunch.State) -> State {
            switch state {
            case .starting: .starting
            case .ready(let url): .ready(url)
            case .failed(let problem): .failed(problem)
            }
        }

        /// Runs the app's `server` closure again, with a new secret, and reloads the windows:
        /// every page tells its session it's leaving, the windows the session opened close, as
        /// when a session ends, and the first window shows the starting page, then the server's
        /// page or why it couldn't start. With a fixed address, the first window loads it again.
        ///
        /// Call it when the server's address changes, or when the app sees that the server it
        /// started has stopped.
        public func restart() {
            guard let launch else { return }
            if let restart = launch.restart {
                restart()
            } else {
                launch.start()
            }
        }

        /// Signs the user in again, for a "Sign In Again" or "Switch Account" command: the
        /// frontmost window shows that the system's browser or authentication session continues
        /// the sign-in, and loads the server's page once it's done, as when the server's own
        /// sign-in page asked for it.
        ///
        /// It uses the sign-in page the server last named when one of its pages asked to sign in
        /// through the system, and does nothing until one has. A sign-in that's already running
        /// is brought forward instead.
        ///
        /// ```swift
        /// Button("Sign In Again") { RemoteApp.connection.signIn() }
        /// ```
        public func signIn() {
            launch?.beginSignIn?()
        }
    }

    private struct RemoteConnectionKey: EnvironmentKey {
        static var defaultValue: RemoteConnection? {
            RemoteConnection.shared.isConnected ? RemoteConnection.shared : nil
        }
    }

    extension RemoteConnection {
        fileprivate var isConnected: Bool { launch != nil }
    }

    extension EnvironmentValues {
        /// The connection to the server of the ``RemoteApp`` this view runs in, or of its app's
        /// ``RemoteWindowGroup`` on macOS, Linux and Windows, which the app's own windows,
        /// settings included, see too; `nil` in any other app.
        public var remoteConnection: RemoteConnection? {
            self[RemoteConnectionKey.self]
        }
    }
#endif
