// What an app's code knows of its session when its Swift runs on a server (docs/server.md).
// Here, not in SparServer, so an app's views can read it in every build, Wasm included, where
// it's always nil.

/// Someone a Spar server admitted: what its authentication hook returned for their request.
public struct ServerUser: Sendable, Hashable, Codable {
    /// Who they are, as the app's sign-in knows them; the server compares users by it.
    public var id: String
    /// A name to show them by, if the app has one.
    public var name: String?

    /// Creates a user.
    public init(id: String, name: String? = nil) {
        self.id = id
        self.name = name
    }

    /// The user a server without an authentication hook admits everyone as.
    public static let anonymous = ServerUser(id: "anonymous")
}

/// The session an app runs in on a Spar server: one client's, in a process of its own.
///
/// Views read it with `@Environment(\.serverSession)`, and models with ``current``. It's `nil`
/// in the browser's Wasm build and on the desktop. Build what each screen shows from what
/// ``user`` may see, and check the user again where data is read: the page can only act on
/// what its session rendered for it.
public struct ServerSession: Sendable, Hashable, Codable {
    /// What kind of client the session serves.
    public enum Client: String, Sendable, Hashable, Codable {
        /// A browser page.
        case browser
        /// A desktop app whose page connects to the server.
        case desktop
    }

    /// The session's id, for logs; it's not a secret, and it can't reconnect to the session.
    public var id: String
    /// Who the server admitted.
    public var user: ServerUser
    /// What kind of client it serves.
    public var client: Client

    /// Creates a session's description.
    public init(id: String, user: ServerUser, client: Client) {
        self.id = id
        self.user = user
        self.client = client
    }

    /// This process's session, on a server; `nil` anywhere else. A session process serves one
    /// client, so it has one session.
    @MainActor public package(set) static var current: ServerSession?

    /// Asks the server to end every session of a user, this one included if it's theirs, as
    /// when they sign out or lose access; their pages start over, and the server's
    /// authentication hook decides whether they're let back in. Does nothing outside a server.
    @MainActor public func endSessions(of user: ServerUser.ID) {
        Self.endSessionsOf?(user)
    }

    /// How a session process passes ``endSessions(of:)`` to its server.
    @MainActor package static var endSessionsOf: ((ServerUser.ID) -> Void)?
}

extension ServerUser: Identifiable {}

private struct ServerSessionKey: EnvironmentKey {
    static var defaultValue: ServerSession? { nil }
}

extension EnvironmentValues {
    /// The session the app runs in on a Spar server, or `nil` in the browser's Wasm build and on
    /// the desktop. See ``ServerSession``.
    public var serverSession: ServerSession? {
        get { self[ServerSessionKey.self] }
        set { self[ServerSessionKey.self] = newValue }
    }
}
