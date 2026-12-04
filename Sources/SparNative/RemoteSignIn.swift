// Signing a remote window in through the system's authentication session or default browser, so
// the user's passkeys and browser sign-ins are available: what every platform's shell does alike
// (docs/desktop.md, "Signing in to a server").

#if !os(WASI)
    import Foundation
    import SparBundleSigning

    /// The secrets of one sign-in attempt, and how its callback is checked: the native-app pattern
    /// of RFC 8252, with the state that ties the callback to the attempt and the PKCE verifier
    /// (RFC 7636) that ties the code to this app.
    ///
    /// Both come from the system's secure random source. Neither is logged, and an attempt is
    /// dropped when it ends, so nothing keeps them.
    package struct RemoteSignInAttempt: Sendable {
        /// Why a callback isn't a sign-in this app started, in words for the person using it.
        package enum Failure: Error, Equatable, Sendable {
            /// The sign-in page sent back an `error`, as when the user declined.
            case declined
            /// The callback's state isn't this attempt's, or is missing.
            case notThisAttempt
            /// The callback has no code.
            case noCode

            package var message: String {
                switch self {
                case .declined: "The sign-in was declined."
                case .notThisAttempt: "The sign-in didn't come back to this window."
                case .noCode: "The sign-in didn't finish."
                }
            }
        }

        /// 128 random bits, as base64url: it comes back with the callback.
        package let state: String
        /// 256 random bits, as base64url: it goes only to the server, with the code.
        package let verifier: String

        /// A new attempt, from the system's secure random source.
        package init() {
            state = Self.base64URL(Self.randomBytes(16))
            verifier = Self.base64URL(Self.randomBytes(32))
        }

        /// An attempt with these values, for tests.
        package init(state: String, verifier: String) {
            self.state = state
            self.verifier = verifier
        }

        /// The S256 challenge for the verifier: its SHA-256, as unpadded base64url.
        package var challenge: String {
            Self.base64URL(SHA256Digest.of(Data(verifier.utf8)))
        }

        /// The address that starts the sign-in on the server's own page, `path`, telling it where
        /// to send the user back to and what proves the callback is this app's. `nil` if `path`
        /// isn't a path on the server.
        package func startURL(server: URL, path: String, redirectURI: String) -> URL? {
            guard Self.isSignInPath(path),
                var components = URLComponents(url: server, resolvingAgainstBaseURL: false)
            else { return nil }
            components.percentEncodedPath = path
            components.percentEncodedQuery = [
                ("redirect_uri", redirectURI), ("state", state), ("code_challenge", challenge),
                ("code_challenge_method", "S256"),
            ].map { "\($0.0)=\(Self.encode($0.1))" }.joined(separator: "&")
            components.fragment = nil
            return components.url
        }

        /// The address that completes the sign-in in the window, once the callback came back:
        /// the server's `/spar/sign-in`, with the code and the verifier. The server answers it
        /// with the cookies that admit the window, set in its own store.
        package func completionURL(forCallback callback: URL, server: URL) -> Result<URL, Failure> {
            let items =
                URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? {
                let all = items.filter { $0.name == name }
                return all.count == 1 ? all[0].value : nil
            }
            guard !items.contains(where: { $0.name == "error" }) else { return .failure(.declined) }
            guard let state = value("state"), Self.isEqual(state, self.state) else {
                return .failure(.notThisAttempt)
            }
            guard let code = value("code"), !code.isEmpty else { return .failure(.noCode) }
            guard var components = URLComponents(url: server, resolvingAgainstBaseURL: false)
            else { return .failure(.noCode) }
            components.percentEncodedPath = "/spar/sign-in"
            components.percentEncodedQuery =
                "code=\(Self.encode(code))&code_verifier=\(Self.encode(verifier))"
            components.fragment = nil
            guard let url = components.url else { return .failure(.noCode) }
            return .success(url)
        }

        /// Whether `path` is a path the page may name: a single `/` first, no query, fragment,
        /// backslash, space or control character, and a sane length.
        package static func isSignInPath(_ path: String) -> Bool {
            let bytes = Array(path.utf8)
            guard !bytes.isEmpty, bytes.count <= 2048, bytes[0] == 0x2F else { return false }
            if bytes.count > 1, bytes[1] == 0x2F { return false }
            return bytes.allSatisfy {
                $0 > 0x20 && $0 < 0x7F && $0 != 0x5C && $0 != 0x3F && $0 != 0x23
            }
        }

        /// Whether two strings are equal, in time that depends only on their lengths.
        package static func isEqual(_ first: String, _ second: String) -> Bool {
            let first = Array(first.utf8)
            let second = Array(second.utf8)
            guard first.count == second.count, !second.isEmpty else { return false }
            var difference: UInt8 = 0
            for index in second.indices {
                difference |= first[index] ^ second[index]
            }
            return difference == 0
        }

        private static func randomBytes(_ count: Int) -> Data {
            var generator = SystemRandomNumberGenerator()
            return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        }

        private static func base64URL(_ data: Data) -> String {
            data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }

        /// Percent-encodes everything but letters, digits, `-`, `.`, `_` and `~`.
        private static func encode(_ text: String) -> String {
            var result = ""
            for byte in text.utf8 {
                if (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte)
                    || (0x61...0x7A).contains(byte) || byte == 0x2D || byte == 0x2E
                    || byte == 0x5F || byte == 0x7E
                {
                    result.unicodeScalars.append(Unicode.Scalar(byte))
                } else {
                    result +=
                        "%" + (byte < 16 ? "0" : "") + String(byte, radix: 16, uppercase: true)
                }
            }
            return result
        }
    }

    extension RemoteSignIn {
        /// The custom scheme the system's authentication session takes the callback on: `spar-`
        /// and the bundle identifier, lowercased, so it can't be another Spar app's. A character
        /// a scheme can't hold becomes `-`; an app with no bundle identifier is `spar-app`.
        nonisolated package static func callbackScheme(bundleIdentifier: String?) -> String {
            let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789.-")
            let identifier = String(
                (bundleIdentifier ?? "").lowercased().map { allowed.contains($0) ? $0 : "-" })
            return "spar-" + (identifier.isEmpty ? "app" : identifier)
        }
    }

    /// How a sign-in attempt ended, as its session saw it.
    package enum RemoteSignInResult: Equatable, Sendable {
        /// The sign-in page sent the user back, to this address.
        case callback(URL)
        /// The user dismissed it, or it was cancelled.
        case cancelled
        /// It couldn't run, for this reason.
        case failed(String)
    }

    /// The system's side of a sign-in: an authentication session, or the default browser with a
    /// listener on the loopback address. One per attempt.
    @MainActor
    package protocol RemoteSignInSession: AnyObject {
        /// The address the sign-in page sends the user back to.
        var redirectURI: String { get }
        /// Shows `url` to the user, and answers when the callback comes, or the user cancels, or
        /// it can't run. It answers once.
        func run(_ url: URL) async -> RemoteSignInResult
        /// Ends the session; `run` answers `cancelled`.
        func cancel()
        /// Brings the session's window or browser forward, as a second sign-in asks.
        func bringForward()
    }

    /// Signs a remote shell's window in, one attempt at a time.
    ///
    /// The window shows a page that says to continue in the browser, with a Cancel link, while the
    /// system's session runs. A callback that is this attempt's loads the server's completion
    /// address in the window, so its cookies land in the store the windows share; anything else,
    /// or a cancel or timeout, shows the can't-sign-in page. A window that closes, or an app that
    /// quits, ends the attempt without a page.
    @MainActor
    package final class RemoteSignIn {
        /// Makes the session for an attempt: the authentication session, or a loopback listener
        /// and the default browser. Tests replace it with one that answers the callback.
        package var makeSession: @MainActor () throws -> any RemoteSignInSession
        /// How long an attempt may take: 10 minutes.
        package var timeout: Duration
        private let appName: String
        private var current: Current?
        private var serial = 0
        /// When the waiting page was put up.
        private var waitingShownAt: ContinuousClock.Instant?
        /// The window of the latest attempt, whose closing drops a page waiting to be shown.
        private weak var attemptWindow: AnyObject?
        /// The page that replaces the waiting page once ``minimumWait`` has passed.
        private var pending: Task<Void, Never>?
        /// The least time the waiting page stays up before another page replaces it: a page that
        /// replaces one still loading can abort it, and a host may then show its unreachable
        /// page over both. A sign-in the browser finishes at once waits this long.
        package var minimumWait: Duration = .seconds(1)

        private struct Current {
            let id: Int
            let attempt: RemoteSignInAttempt
            let window: any RemoteShellWindow
            let server: URL
            let session: any RemoteSignInSession
            let timer: Task<Void, Never>
        }

        package init(
            appName: String, timeout: Duration = .seconds(10 * 60),
            makeSession: @escaping @MainActor () throws -> any RemoteSignInSession
        ) {
            self.appName = appName
            self.timeout = timeout
            self.makeSession = makeSession
        }

        /// Whether an attempt is running.
        package var isActive: Bool { current != nil }

        /// Starts signing `window` in at the server's page `path`, or, with an attempt running,
        /// brings its browser or session forward.
        package func begin(path: String, server: URL, in window: any RemoteShellWindow) {
            if let current {
                current.session.bringForward()
                return
            }
            let attempt = RemoteSignInAttempt()
            let session: any RemoteSignInSession
            do {
                session = try makeSession()
            } catch {
                show(
                    problem: "The system couldn't start signing in: \(error.localizedDescription)",
                    server: server, in: window)
                return
            }
            guard
                let start = attempt.startURL(
                    server: server, path: path, redirectURI: session.redirectURI)
            else {
                session.cancel()
                show(
                    problem: "The server named a sign-in page that isn't a path.", server: server,
                    in: window)
                return
            }
            pending?.cancel()
            pending = nil
            serial += 1
            let id = serial
            let timer = Task { [weak self, timeout] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.timedOut(id)
            }
            current = Current(
                id: id, attempt: attempt, window: window, server: server, session: session,
                timer: timer)
            window.showShellPage(RemotePolicy.signInWaitingPage(app: appName))
            waitingShownAt = .now
            attemptWindow = window
            Task { [weak self] in
                let result = await session.run(start)
                self?.finished(id, result)
            }
        }

        /// The user chose Cancel on the waiting page.
        package func cancel() {
            guard let current = end() else { return }
            present {
                self.show(
                    problem: "The sign-in was cancelled.", server: current.server,
                    in: current.window)
            }
        }

        /// A window closed: its attempt, if it has one, ends, with no page to show.
        package func windowClosed(_ window: any RemoteShellWindow) {
            if attemptWindow === window {
                // A page still waiting to replace the waiting page has no window to go to.
                pending?.cancel()
                pending = nil
            }
            guard current?.window === window else { return }
            end()
        }

        /// The app is quitting or starting over: the attempt ends, with no page.
        package func stop() {
            pending?.cancel()
            pending = nil
            end()
        }

        @discardableResult
        private func end() -> Current? {
            guard let current else { return nil }
            self.current = nil
            pending?.cancel()
            pending = nil
            current.timer.cancel()
            current.session.cancel()
            return current
        }

        /// Runs `work` once the waiting page has been up for ``minimumWait``, unless another
        /// attempt began or this one ended in the meantime.
        private func present(_ work: @escaping @MainActor () -> Void) {
            let remaining = waitingShownAt.map { minimumWait - $0.duration(to: .now) } ?? .zero
            waitingShownAt = nil
            guard remaining > .zero else { return work() }
            pending?.cancel()
            pending = Task { [weak self] in
                try? await Task.sleep(for: remaining)
                guard !Task.isCancelled, let self else { return }
                self.pending = nil
                work()
            }
        }

        /// Whether a page is waiting for the waiting page's moment to pass.
        package var hasPageWaiting: Bool { pending != nil }

        private func timedOut(_ id: Int) {
            guard current?.id == id, let current = end() else { return }
            present {
                self.show(
                    problem: "The sign-in took too long.", server: current.server,
                    in: current.window)
            }
        }

        private func finished(_ id: Int, _ result: RemoteSignInResult) {
            // An attempt that was cancelled, or timed out, has been answered already.
            guard let current, current.id == id else { return }
            self.current = nil
            current.timer.cancel()
            let server = current.server
            let window = current.window
            switch result {
            case .callback(let callback):
                switch current.attempt.completionURL(forCallback: callback, server: server) {
                case .success(let url):
                    present { window.load(url) }
                case .failure(let failure):
                    present { self.show(problem: failure.message, server: server, in: window) }
                }
            case .cancelled:
                present {
                    self.show(problem: "The sign-in was cancelled.", server: server, in: window)
                }
            case .failed(let problem):
                present { self.show(problem: problem, server: server, in: window) }
            }
        }

        private func show(problem: String, server: URL, in window: any RemoteShellWindow) {
            window.showShellPage(
                RemotePolicy.cantSignInPage(app: appName, server: server, problem: problem))
        }
    }
#endif
