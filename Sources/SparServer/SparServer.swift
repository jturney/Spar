// SparServer: runs a Spar app's Swift on a server, with one session per client, streaming its
// patch frames to the page's renderer over a WebSocket (docs/server.md).

#if !os(WASI) && !os(Windows)
    import Foundation
    import SparApp

    /// Runs a Spar app on a server.
    ///
    /// The process that `run(_:configuration:)` starts is the supervisor: it serves the page and
    /// the renderer, and for each client that opens the page's WebSocket, it starts this same
    /// executable again as that client's session process. The session runs the app as the
    /// browser does, with the first ``WindowGroup`` without a value type and the app's commands
    /// in a page menu bar, and its frames and the page's messages pass through the supervisor
    /// unread. Clients share nothing: each session has its own process, memory and models.
    ///
    /// ```swift
    /// import SparServer
    /// import WorkspaceCore
    ///
    /// SparServer.run(
    ///     WorkspaceApp.self,
    ///     configuration: .init(
    ///         port: 8080,
    ///         authenticate: { request in
    ///             guard let cookie = request.cookies["session"] else { return nil }
    ///             return await accounts.user(signedInWith: cookie)
    ///         },
    ///         routes: [
    ///             .folder(signInFolder, at: "/sign-in", index: "index.html"),
    ///             .post("/auth/verify") { request in
    ///                 let session = try await accounts.verify(request.body)
    ///                 return try .json(
    ///                     ["ok": true],
    ///                     cookies: [ServerCookie(name: "__Host-session", value: session)])
    ///             },
    ///         ]))
    /// ```
    @MainActor
    public enum SparServer {
        /// Decides who a client is, from the request that opens or reopens its session: the
        /// user to admit, or `nil` to refuse. It runs in the supervisor, for every connection.
        public typealias Authenticate = @Sendable (ServerRequest) async -> ServerUser?

        /// Says where an admitted user must wait, if anywhere: a path of the server's own origin
        /// to suspend their session at, or `nil` to let them in. It runs in the supervisor,
        /// after ``Authenticate`` has admitted the user. See ``Configuration/suspendPath``.
        public typealias SuspendPath = @Sendable (ServerRequest, ServerUser) async -> String?

        /// How the server runs: where it listens, who it admits, and its limits.
        public struct Configuration: Sendable {
            /// The address to listen on. The default, `127.0.0.1`, takes connections from this
            /// machine only, as a reverse proxy in front of the server does.
            public var host: String
            /// The port to listen on.
            public var port: Int
            /// How long a session waits for its client to come back after the connection drops,
            /// before it ends. A page that closes on purpose, as closing its tab does, ends its
            /// session at once.
            public var reconnectWindow: Duration
            /// The origins, such as `https://app.example`, whose pages may open sessions,
            /// besides the server's own. A browser names its page's origin when it opens the
            /// WebSocket; a request that names none isn't from a browser, and is admitted only
            /// by ``authenticate``.
            public var allowedOrigins: [String]
            /// The addresses of the reverse proxies in front of the server: IPv4 and IPv6
            /// addresses, and CIDR ranges such as `"10.0.0.0/8"`. Empty by default.
            ///
            /// A connection from one of these may carry the client's address in
            /// ``forwardedHeader``, and the server reads it; a connection from anywhere else is
            /// the client, whatever headers it sends. An entry that isn't an address or a range,
            /// or a range that covers every address, stops the server at startup.
            public var trustedProxies: [String]
            /// The header the trusted proxies write the client's address in. `.xForwardedFor`
            /// by default. The other header is never read.
            public var forwardedHeader: ForwardedHeader
            /// Who the server admits. It runs for every connection, new or reconnecting, and a
            /// reconnect must be the same user. Without it, everyone is admitted as
            /// ``ServerUser/anonymous``: for development only.
            public var authenticate: Authenticate?
            /// How often to run ``authenticate`` again for each connected session, with the
            /// request its connection opened with; a session it refuses, or that's become
            /// someone else, ends. `nil` checks only when a connection opens.
            public var reauthenticateEvery: Duration?
            /// Where an admitted user must wait, if anywhere: a same-origin path the server
            /// suspends their session at, as ``ServerSession/suspend(toPath:)`` does, or `nil`
            /// to let them in. It is asked only for a user ``authenticate`` admitted, in every
            /// place ``authenticate`` runs, so an app whose lock lives in its own store holds it
            /// across new connections, reloads, the reauthentication pass and resumes.
            ///
            /// What an answer means depends on the request's ``ServerRequest/Purpose``:
            ///
            /// | Request | `nil` | A path |
            /// |---|---|---|
            /// | `.session`, a new connection | the session starts as usual | the session starts suspended at the path: its page is told to suspend before it is sent any frame |
            /// | `.session`, a reconnect or reauthentication of a running session | nothing changes | the session is suspended at the path |
            /// | `.session`, a reauthentication of a suspended session | it stays suspended until its page resumes | it stays suspended, and isn't ended |
            /// | `.resume` | the resume is admitted | the resume is refused, and the session stays suspended |
            /// | `.page` | the page is served | the page is served |
            ///
            /// A user ``authenticate`` refuses, or whose id changed, still ends the session. A
            /// session already suspended keeps its path. A path that isn't a same-origin path, as
            /// ``ServerSession/suspend(toPath:)`` requires, is reported on standard error and
            /// treated as `nil`. A page that can't be suspended ends its session instead.
            ///
            /// An app's Lock command can mark the lock in its own store and call
            /// ``ServerSession/suspend(toPath:)``; this hook then answers with the lock page's
            /// path while the store says locked, and `nil` once it says unlocked. `nil` by
            /// default: nothing is suspended but by the app itself.
            public var suspendPath: SuspendPath?
            /// What a client may use.
            public var limits: Limits
            /// The extensions the server runs for its pages, as helper processes beside each
            /// session; `nil` runs none, and an extension's slot fails, saying why.
            public var extensions: ServerExtensions?
            /// A secret every session must present as the `spar-desktop` cookie, compared in
            /// constant time. A desktop app that starts this server on its own machine gives it
            /// the secret its `RemoteApp` `server` closure received, and the app's web views send
            /// it; no other process on the machine has it. `nil` by default: only
            /// ``authenticate`` decides.
            ///
            /// It's checked before ``authenticate``, for every connection, reconnect and
            /// reauthentication. Without a hook, a client that presents it is admitted as
            /// ``ServerUser/anonymous``; with one, the hook then decides. A client that doesn't
            /// present it is refused as one nobody signed in, and what it presented is never
            /// written anywhere. An empty secret stops the server at startup.
            public var desktopSecret: String?
            /// Whether the server exits when its standard input closes: as the desktop app that
            /// started it with a pipe on its standard input quits, or dies, even by `SIGKILL`.
            /// Its sessions end with it. `false` by default; a server whose standard input isn't
            /// a pipe its parent holds, such as one a service manager starts, would exit at once.
            public var exitWithParent: Bool
            /// Work to finish before the server exits because its standard input closed, such as
            /// stopping something it started that would otherwise outlive it.
            ///
            /// It runs once, when standard input reaches its end with ``exitWithParent`` on, and
            /// then the server exits with status 0. It gets at most 5 seconds, a fixed limit: if
            /// it hasn't returned by then, the server writes
            /// `[Spar] warning: onParentExit overran its 5 seconds` to standard error and exits
            /// anyway. Sessions are still running while it runs, and end when the server exits.
            ///
            /// It needs ``exitWithParent``: setting it without that stops the server at startup.
            /// It doesn't run when the server itself is killed by `SIGKILL`, or when the server
            /// exits any other way, such as a signal it handles or a failure at startup.
            public var onParentExit: (@Sendable () async -> Void)?
            /// The folder that keeps each signed-in user's ``AppStorage`` values, as a JSON file
            /// of their own named from their ``ServerUser/id``, so a user has the same settings
            /// on every device. The server creates it when it first writes there.
            ///
            /// `nil` by default: settings are then kept in memory, and last as long as the
            /// session. They are in memory too for ``ServerUser/anonymous``, which is everyone
            /// when there is no ``authenticate`` hook: anonymous users have nothing to tell them
            /// apart by, so they must not share a file. A relative folder is taken from the
            /// directory the server starts in.
            ///
            /// The id is escaped into a safe file name, so no id can name a file outside the
            /// folder. The folder holds personal data: keep it where the server's other user
            /// data is, and back it up with that.
            public var settingsDirectory: URL?
            /// The app's own HTTP routes, answered by the supervisor and never by a session
            /// process: endpoints and a folder of static files beside the session's WebSocket,
            /// for what can't be a session, such as a sign-in that ends in a cookie. Empty by
            /// default.
            ///
            /// Routes don't run ``authenticate``; see ``ServerRoute``. A route that overlaps
            /// another, or a path the server answers itself, or is not a valid path, stops the
            /// server at startup.
            public var routes: [ServerRoute]
            /// How the app's users sign in, when its sign-in page is served beside the session;
            /// `nil` by default. With it, the page's own request runs ``authenticate`` too and
            /// sends a client it refuses to the sign-in page, a session refused as not signed in
            /// tells its page the same, and a desktop app's window can sign in through the
            /// system's browser, completing it at `/spar/sign-in`, a path the server answers
            /// itself. See ``SignIn``.
            public var signIn: SignIn?

            /// Creates a configuration.
            public init(
                host: String = "127.0.0.1", port: Int = 8080,
                reconnectWindow: Duration = .seconds(60),
                allowedOrigins: [String] = [],
                trustedProxies: [String] = [],
                forwardedHeader: ForwardedHeader = .xForwardedFor,
                authenticate: Authenticate? = nil,
                reauthenticateEvery: Duration? = nil,
                suspendPath: SuspendPath? = nil,
                limits: Limits = Limits(),
                extensions: ServerExtensions? = nil,
                desktopSecret: String? = nil,
                exitWithParent: Bool = false,
                onParentExit: (@Sendable () async -> Void)? = nil,
                settingsDirectory: URL? = nil,
                routes: [ServerRoute] = [],
                signIn: SignIn? = nil
            ) {
                self.signIn = signIn
                self.routes = routes
                self.settingsDirectory = settingsDirectory?.absoluteURL.standardizedFileURL
                self.desktopSecret = desktopSecret
                self.exitWithParent = exitWithParent
                self.onParentExit = onParentExit
                self.host = host
                self.port = port
                self.reconnectWindow = reconnectWindow
                self.allowedOrigins = allowedOrigins
                self.trustedProxies = trustedProxies
                self.forwardedHeader = forwardedHeader
                self.authenticate = authenticate
                self.reauthenticateEvery = reauthenticateEvery
                self.suspendPath = suspendPath
                self.limits = limits
                self.extensions = extensions
            }
        }

        /// The header a trusted proxy writes the client's address in.
        ///
        /// Only the named header is read, so a client can't pass a header the proxy doesn't set.
        public enum ForwardedHeader: Sendable, Hashable {
            /// `X-Forwarded-For`, a comma-separated list of addresses, the client's first.
            /// What Caddy's `reverse_proxy` and nginx's `$proxy_add_x_forwarded_for` write.
            case xForwardedFor
            /// RFC 7239 `Forwarded`, read through its `for` parameters.
            case forwarded
        }

        /// What a client may use. A client past one of them is refused, or its session ends.
        public struct Limits: Sendable {
            /// The largest message a page may send, in bytes; a larger one closes its
            /// connection.
            public var messageSize: Int
            /// How many messages a page may send a second, on average; more ends its session.
            public var messagesPerSecond: Int
            /// How many messages a page may send at once, over the average.
            public var messageBurst: Int
            /// How many sessions one user may have open; another is refused. Without an
            /// authentication hook, it doesn't apply, since every client is anonymous.
            public var sessionsPerUser: Int
            /// How many sessions the server runs at once; another is refused.
            public var sessions: Int
            /// How long a session may go without a message from its page before it ends.
            public var idleTime: Duration
            /// How much memory a session may have resident, in bytes, its extension helpers
            /// included, before it ends.
            public var memoryPerSession: Int
            /// How many bytes a second a session reads from the files its user opens, on
            /// average; its reads wait once it's past the rate, and a page sending far more than
            /// it was asked for ends its session.
            public var fileBytesPerSecond: Int
            /// How many files a session may have open at once: those its user chose that the app
            /// still holds, and saves under way. The app opens or saves no more until it lets
            /// one go.
            public var openFiles: Int
            /// How many route handlers run at once: a request over it is answered 503. A buffered
            /// body is held until its handler returns, so this bounds the memory routes use to
            /// this many times the largest ``ServerRoute/maxBodySize``. A server with routes
            /// needs at least 1.
            public var routeRequests: Int
            /// How long a session that ``ServerSession/suspend(toPath:)`` hid its windows is
            /// kept, from the moment it was suspended; then it ends, and its pages start new
            /// sessions. While it's suspended, ``idleTime`` and ``SparServer/Configuration/reconnectWindow``
            /// don't end it, so this is its only time limit. An app with a lock limit of its
            /// own sets the two to agree.
            public var suspendTime: Duration

            /// Creates limits.
            public init(
                messageSize: Int = 1 << 20,
                messagesPerSecond: Int = 200,
                messageBurst: Int = 400,
                sessionsPerUser: Int = 10,
                sessions: Int = 500,
                idleTime: Duration = .seconds(30 * 60),
                memoryPerSession: Int = 1 << 30,
                fileBytesPerSecond: Int = 8 << 20,
                openFiles: Int = 32,
                routeRequests: Int = 64,
                suspendTime: Duration = .seconds(8 * 60 * 60)
            ) {
                self.suspendTime = suspendTime
                self.routeRequests = routeRequests
                self.messageSize = messageSize
                self.messagesPerSecond = messagesPerSecond
                self.messageBurst = messageBurst
                self.sessionsPerUser = sessionsPerUser
                self.sessions = sessions
                self.idleTime = idleTime
                self.memoryPerSession = memoryPerSession
                self.fileBytesPerSecond = fileBytesPerSecond
                self.openFiles = openFiles
            }
        }

        /// The environment variable that starts the executable as a session process, with the
        /// session's description and its client's address as JSON (``SessionStart``).
        nonisolated static let sessionVariable = "SPAR_SERVER_SESSION"

        /// Runs the app's server until the process is stopped, or, started by the server, one
        /// client's session until the client goes away.
        public static func run<Application: App>(
            _ app: Application.Type, configuration: Configuration = Configuration()
        ) -> Never {
            Application.registerAssetsSource()
            if let session = ProcessInfo.processInfo.environment[sessionVariable] {
                SessionProcess.run(
                    app, session: session, extensions: configuration.extensions,
                    limits: configuration.limits, settingsDirectory: configuration.settingsDirectory
                )
            }
            Supervisor.run(configuration)
        }

        /// Ends every session of a user, as when they sign out or lose access; their pages are
        /// told why, and the authentication hook decides whether they're let back in. In a
        /// session's own code, ``ServerSession/endSessions(of:)`` does the same.
        public nonisolated static func endSessions(of user: ServerUser.ID) {
            Supervisor.registry?.endSessions(of: user, reason: SessionRegistry.signedOut)
        }
    }

    /// The extensions a server runs: a folder of extension bundles, `<id>.sparextension`, each
    /// sealed with its publisher's Ed25519 key (`docs/extensions.md`), and that key.
    ///
    /// Each session runs the helpers its page asks for, as processes of its own, so clients
    /// share no extension state, and an extension's code never reaches the browser. A bundle the
    /// key didn't seal, or one that's changed since, isn't run.
    public struct ServerExtensions: Sendable {
        /// The folder the bundles are in.
        public var folder: URL
        /// The publisher's public key, base64, as `spar-sign keys` prints it.
        public var publicKey: String

        /// Creates the server's extensions. A relative folder is taken from the directory the
        /// server starts in.
        public init(folder: URL, publicKey: String) {
            // The helpers launch from it, and a session might not resolve a relative path the
            // way the supervisor did.
            self.folder = folder.absoluteURL.standardizedFileURL
            self.publicKey = publicKey
        }
    }

    /// The request that opens or reopens a session's WebSocket, for the authentication hook.
    public struct ServerRequest: Sendable {
        /// The path and query the client asked for.
        public var uri: String
        /// The request's headers, in order; a name can appear more than once.
        public var headers: [(name: String, value: String)]
        /// The client's address: the connection's address, or, when it came from one of
        /// ``SparServer/Configuration/trustedProxies``, the address the proxy says it came
        /// from. Without trusted proxies, the same as ``peerAddress``. Only the address, with no
        /// port; IPv6 in its compressed lowercase form. Personal data: see the server guide.
        public var remoteAddress: String?
        /// The connection's own address: the client's, or the proxy's in front of it.
        public var peerAddress: String?
        /// When the user last did something in the session, during a pass of
        /// ``SparServer/Configuration/reauthenticateEvery``; `nil` when a connection opens or
        /// reconnects, and for a session with no input since it opened.
        ///
        /// Input is a click, a key press, typing, a paste, a wheel scroll, a drag or a menu
        /// command in a desktop app; hovering, focus, size reports and reconnecting aren't. An
        /// app that ends a session after a period of inactivity compares it with the clock in
        /// its hook, and with its own sign-in time when it is `nil`. It differs from
        /// ``SparServer/Limits/idleTime``, which counts every message from the page, so that it
        /// reclaims abandoned sessions.
        public package(set) var lastUserInput: Date?
        /// What the request is for.
        public var purpose: Purpose

        /// What a request is for, so a hook that is costly or counts attempts can tell them apart.
        public enum Purpose: Sendable, Hashable {
            /// A session's WebSocket, as it opens or reopens, or a reauthentication of one.
            case session
            /// The page's own request, when the server has a ``SignIn``.
            case page
            /// A suspended window's page reconnecting to come back, once its user has unlocked
            /// it: refuse it until they have, and the session stays suspended.
            case resume
        }

        /// Creates a request. `peerAddress` is `remoteAddress` unless given, and the purpose is a
        /// session's.
        public init(
            uri: String, headers: [(name: String, value: String)], remoteAddress: String?,
            peerAddress: String? = nil, purpose: Purpose = .session
        ) {
            self.purpose = purpose
            self.uri = uri
            self.headers = headers
            self.remoteAddress = remoteAddress
            self.peerAddress = peerAddress ?? remoteAddress
        }

        /// The first value of a header, by its name in any case.
        public func header(_ name: String) -> String? {
            headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }

        /// The request's cookies, by name; the first of a name wins.
        public var cookies: [String: String] {
            var cookies: [String: String] = [:]
            for header in headers
            where header.name.caseInsensitiveCompare("Cookie") == .orderedSame {
                for pair in header.value.split(separator: ";") {
                    let parts = pair.split(
                        separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    guard parts.count == 2 else { continue }
                    let name = parts[0].trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty, cookies[name] == nil {
                        cookies[name] = parts[1].trimmingCharacters(in: .whitespaces)
                    }
                }
            }
            return cookies
        }
    }
#endif
