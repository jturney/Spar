// Where a remote shell's server is: a fixed address, or one a closure finds or starts, with a
// secret for it, each time the app starts or restarts it (docs/server.md, "Desktop apps on a
// server").

#if !os(WASI)
    import Foundation
    import SparCore

    /// The server a remote shell shows, and whether it's known yet.
    ///
    /// With a fixed address, the server is known from the start. With a closure, the shell shows a
    /// starting page while the closure runs, and the server's page when it returns its address,
    /// or the can't-start page with why when it throws; ``start()`` runs it again, with a new
    /// secret.
    @MainActor
    package final class RemoteLaunch {
        /// Where the server comes from: a fixed address, or a closure that starts or finds it.
        package typealias Source = RemoteServerSource

        /// What the shell shows.
        package enum State: Equatable, Sendable {
            /// The closure is running: the starting page.
            case starting
            /// The server's address is known: its page.
            case ready(URL)
            /// The closure threw, for this reason: the can't-start page.
            case failed(String)
        }

        package let source: Source
        /// The origins the web view may load besides the server's.
        package let allowedOrigins: [String]
        package private(set) var state: State
        /// Where the web view may go; `nil` until the server's address is known.
        package private(set) var policy: RemotePolicy?
        /// The cookie that carries the secret, for a loopback server the closure returned.
        package private(set) var cookie: DesktopCookie?
        /// What the shell does to start again: tell its pages they're leaving, close the
        /// session's other windows, then ``start()``. Without it, ``start()`` is called alone.
        package var restart: (@MainActor () -> Void)?
        /// The server's sign-in page its pages last asked to sign in through, for the app's own
        /// "Sign In Again"; `nil` until one has.
        package var signInPath: String?
        /// Starts signing in again through the system's browser, from the app's own code: the
        /// shell sets it, and it does nothing before ``signInPath`` is known.
        package var beginSignIn: (@MainActor () -> Void)?
        /// Makes each new secret; tests may replace it.
        package var makeSecret: @MainActor () -> String = RemoteLaunch.newSecret
        private var observers: [@MainActor (State) -> Void] = []
        /// Which run of the closure is current, so a slower earlier one is ignored.
        private var generation = 0

        package init(_ source: Source, allowedOrigins: [String] = []) {
            self.source = source
            self.allowedOrigins = allowedOrigins
            switch source {
            case .fixed(let url):
                state = .ready(url)
                policy = RemotePolicy(server: url, allowedOrigins: allowedOrigins)
            case .closure:
                state = .starting
            }
        }

        /// Calls `observer` with each state the launch enters.
        package func observe(_ observer: @escaping @MainActor (State) -> Void) {
            observers.append(observer)
        }

        /// Starts the server, or starts it again: with a closure, the state becomes `starting`
        /// and the closure runs with a new secret; with a fixed address, the state is `ready`
        /// again, so the shell loads it again.
        package func start() {
            generation += 1
            switch source {
            case .fixed(let url):
                enter(.ready(url))
            case .closure(let server):
                let current = generation
                let secret = makeSecret()
                policy = nil
                cookie = nil
                enter(.starting)
                Task { @MainActor in
                    let result: Result<URL, any Error>
                    do {
                        result = .success(try await server(secret))
                    } catch {
                        result = .failure(error)
                    }
                    guard current == generation else { return }
                    switch result {
                    case .success(let url):
                        policy = RemotePolicy(server: url, allowedOrigins: allowedOrigins)
                        cookie = DesktopCookie(secret: secret, for: url)
                        enter(.ready(url))
                    case .failure(let error):
                        enter(.failed(error.localizedDescription))
                    }
                }
            }
        }

        private func enter(_ state: State) {
            self.state = state
            for observer in observers {
                observer(state)
            }
        }

        /// A new secret: 32 bytes from the system's generator, as 64 lowercase hexadecimal
        /// digits.
        package nonisolated static func newSecret() -> String {
            var generator = SystemRandomNumberGenerator()
            return (0..<32).map { _ in
                let byte = UInt8.random(in: .min ... .max, using: &generator)
                let digits = String(byte, radix: 16)
                return digits.count == 1 ? "0" + digits : digits
            }.joined()
        }
    }
#endif
