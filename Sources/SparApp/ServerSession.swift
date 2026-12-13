// What an app's code knows of its session when its Swift runs on a server (docs/server.md).
// Here, not in SparServer, so an app's views can read it in every build, Wasm included, where
// it's always nil.

// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

#if !os(WASI)
    import SparNative
#endif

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

    /// The client's address, as the server resolved it: the connection's, or, behind a
    /// trusted reverse proxy, the address the proxy reports (see
    /// ``SparServer/Configuration/trustedProxies``). `nil` outside a server, and when the
    /// connection has no address.
    ///
    /// It is the address of the client's latest connection: when the client reconnects from
    /// another address, this changes, and a view or model that read it is updated, as it
    /// is for an `@Observable` model. Read it where you record something, so the entry
    /// carries the address in force at that moment.
    ///
    /// An address is personal data, and it is not a credential: don't use it to decide what
    /// a user may do.
    ///
    /// A session process serves one client, so every ``ServerSession`` value reports the same
    /// address.
    @MainActor public var remoteAddress: String? { Self.connection.address }

    /// When the user last did something in the session: a click, a key press, typing, a paste, a
    /// wheel scroll, a drag, or a menu command in a desktop app. `nil` outside a server and until
    /// the first input; hovering, focus, size reports and a reconnect aren't input.
    ///
    /// It changes as the user works, and a view or model that read it is updated, as it is for an
    /// `@Observable` model, so an app can warn before an inactivity limit its server's
    /// authentication hook enforces (its request's `lastUserInput`). The session process
    /// serves one client, so every ``ServerSession`` value reports the same time.
    @MainActor public var lastUserInput: Date? { Self.connection.lastUserInput }

    /// The time zone of the person using the session, as their page reported it: the zone to
    /// show times and calendar days in, for code that runs outside a view's body, such as a model
    /// or a job. A view reads it as `@Environment(\.timeZone)`, which also updates the view when
    /// it changes.
    ///
    /// It is the zone the latest `hello` or time zone report from any of the session's windows
    /// named, so it follows the person to a new zone when a window's page notices the change,
    /// which it does when the window gets the focus and when its tab becomes visible. A page
    /// that reported a zone this server can't use, or none, gives UTC. Before any page has said,
    /// and outside a server, it is `TimeZone.current`.
    ///
    /// A change updates a view or model that read it, as it is for an `@Observable` model. The
    /// session process serves one client, so every ``ServerSession`` value reports the same
    /// zone.
    @MainActor public var timeZone: TimeZone { Self.connection.timeZone }

    /// The state of the session's connection that changes while the session runs, which
    /// ``remoteAddress`` reads so that what read it is told of a change.
    @MainActor package static let connection = ServerConnection()

    /// Asks the server to end every session of a user, this one included if it's theirs, as
    /// when they sign out or lose access; their pages start over, and the server's
    /// authentication hook decides whether they're let back in. Does nothing outside a server.
    @MainActor public func endSessions(of user: ServerUser.ID) {
        Self.endSessionsOf?(user)
    }

    /// How a session process passes ``endSessions(of:)`` to its server.
    @MainActor package static var endSessionsOf: ((ServerUser.ID) -> Void)?

    /// Sends the session's first window, which is the only one in a browser tab, to a path on
    /// the server's own origin, as a Sign Out command sends it to the page whose route clears a
    /// cookie the session can't touch. The page tells the session it's leaving, so the session
    /// ends, then loads the path in place of itself.
    ///
    /// `path` must begin with a single `/`, with no backslash, scheme or `//`, and may have a
    /// query. Any other path is refused with a warning, and nothing happens. It does nothing
    /// outside a server session, with a warning in debug builds. In a desktop app, the session's
    /// other windows close as the session ends, as they do when a session goes.
    @MainActor public static func navigate(toPath path: String) {
        guard let navigateTo else {
            #if DEBUG && !os(WASI)
                StandardError.write(
                    "[Spar] warning: navigate(toPath:) does nothing outside a server\n")
            #endif
            return
        }
        guard isSameOriginPath(path) else {
            #if !os(WASI)
                StandardError.write(
                    "[Spar] warning: navigate(toPath:) refused a path that isn't on this server\n")
            #endif
            return
        }
        navigateTo(path)
    }

    /// How a session process passes ``navigate(toPath:)`` to its server.
    @MainActor package static var navigateTo: ((String) -> Void)?

    /// Hides every window of the session behind a page the server serves, such as a lock screen,
    /// while the session's process, state and unsaved edits stay alive. Each window's page
    /// removes the app from the document, shows the page at `path` in a frame that fills it, and
    /// closes its connection; the session sends no frames and hears no events until a window
    /// comes back.
    ///
    /// The page in the frame brings the window back by calling `parent.sparSession.resume()`,
    /// which only a page of the server's own origin can reach. The server then asks its
    /// authentication hook, with a ``SparServer/ServerRequest/Purpose/resume`` request, whether to
    /// admit it; a refusal leaves the session suspended, so the page can try again. The first
    /// window admitted ends the suspension, and each window that comes back gets the whole tree
    /// again, from the session's current state.
    ///
    /// While suspended, ``SparServer/Limits/suspendTime`` is the session's only time limit, and
    /// reauthentication still runs, so ending a user's sessions ends it. A window the session
    /// opens while suspended starts suspended. A page that is too old to suspend ends the
    /// session instead.
    ///
    /// `path` must begin with a single `/`, with no backslash, scheme or `//`, and may have a
    /// query. Any other path is refused with a warning, and nothing happens. It does nothing
    /// outside a server session, with a warning in debug builds, and does nothing in a session
    /// that is already suspended.
    @MainActor public static func suspend(toPath path: String) {
        guard let suspendTo else {
            #if DEBUG && !os(WASI)
                StandardError.write(
                    "[Spar] warning: suspend(toPath:) does nothing outside a server\n")
            #endif
            return
        }
        guard isSameOriginPath(path) else {
            #if !os(WASI)
                StandardError.write(
                    "[Spar] warning: suspend(toPath:) refused a path that isn't on this server\n")
            #endif
            return
        }
        guard !connection.isSuspended else { return }
        connection.isSuspended = true
        suspendTo(path)
    }

    /// How a session process passes ``suspend(toPath:)`` to its server.
    @MainActor package static var suspendTo: ((String) -> Void)?

    /// Whether the session is suspended: its windows are hidden behind the page
    /// ``suspend(toPath:)`` named, and nothing is sent to them.
    ///
    /// It changes when the session is suspended and when its first window comes back, and a view
    /// or model that read it is updated, as it is for an `@Observable` model. The session
    /// process serves one client, so every ``ServerSession`` value reports the same state.
    @MainActor public var isSuspended: Bool { Self.connection.isSuspended }

    /// Whether `path` begins with a single `/`, and has no backslash, scheme, `//`, space or
    /// control character, as the server and the page also require.
    package static func isSameOriginPath(_ path: String) -> Bool {
        let bytes = Array(path.utf8)
        guard bytes.count >= 1, bytes.count <= 2048, bytes[0] == 0x2F else { return false }
        if bytes.count > 1, bytes[1] == 0x2F { return false }
        let path = bytes.prefix { $0 != 0x3F }
        return !String(decoding: path, as: UTF8.self).contains("//")
            && bytes.allSatisfy { $0 > 0x20 && $0 != 0x7F && $0 != 0x5C }
    }
}

/// What changes in a session's connection while it runs: the client's address, as an
/// observable value, since ``ServerSession`` itself is an immutable value.
@MainActor @Observable
package final class ServerConnection {
    package var address: String?
    package var lastUserInput: Date?
    package var isSuspended = false
    package var timeZone = TimeZone.current

    package init() {}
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
