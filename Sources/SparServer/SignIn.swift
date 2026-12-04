// Signing a user in through the system's browser: what a server's app gives Spar to turn a
// one-time code into cookies, the helpers its sign-in page uses, and the route that completes the
// sign-in for a desktop app's window (docs/server.md, "Signing in").

#if !os(WASI) && !os(Windows)
    import Crypto
    import Foundation
    import NIOConcurrencyHelpers

    /// How an app's users sign in, when its sign-in page is served beside the session.
    ///
    /// With it set, the server checks the page's own request as it does a session's: a client
    /// ``SparServer/Configuration/authenticate`` refuses is sent to ``path`` with `?return=` the
    /// page it asked for, and a session refused as not signed in tells its page where to go (the
    /// `signIn` field of the `refused` control message, `docs/protocol.md`). A desktop app's
    /// window signs in through the system's authentication session or default browser instead of
    /// its own web view, so a passkey works; the server completes that sign-in at
    /// `/spar/sign-in`, which it serves itself.
    ///
    /// The sign-in page and its routes are the app's. The routes the system's browser reaches
    /// don't carry the desktop app's cookie, so they set `requiresDesktopSecret` to `false`; they
    /// are the one place a desktop app's server accepts requests from outside the app.
    public struct SignIn: Sendable {
        /// The app's sign-in page, served by one of its routes or its static folder.
        public var path: String
        /// Turns a one-time code from the app's sign-in page into the cookies that admit the user;
        /// `nil` refuses it.
        public var exchange: @Sendable (SignInCode) async -> [ServerCookie]?

        /// Creates the app's sign-in.
        public init(
            path: String, exchange: @escaping @Sendable (SignInCode) async -> [ServerCookie]?
        ) {
            self.path = path
            self.exchange = exchange
        }

        /// Whether the server can send a client to its path: a route's path, or, with a trailing
        /// slash such as `/sign-in/`, the index of a folder the table serves there, since a
        /// trailing slash names nothing else. The site's root isn't one: the app's page is there.
        func hasValidPath(in table: RouteTable) -> Bool {
            guard path.hasSuffix("/") else {
                return RouteTable.segments(ofRoutePath: path) != nil
            }
            guard RouteTable.segments(ofRoutePath: String(path.dropLast())) != nil,
                let request = RequestPath(uri: path)
            else { return false }
            return table.candidates(for: request).contains { $0.isIndex }
        }
    }

    /// What a desktop app's window brings back from the system's browser: the code the app's
    /// sign-in page issued, and the proof that the window is the one that started the sign-in.
    public struct SignInCode: Sendable {
        /// The one-time code the app's sign-in page put in the callback.
        public var code: String
        /// The PKCE verifier the desktop app sent; `nil` when a browser tab completes sign-in.
        public var verifier: String?
        /// The request that brought them.
        public var request: RouteRequest

        /// Whether `verifier` matches a `code_challenge` the app stored with the code (S256).
        /// A request with no verifier matches nothing.
        public func verifies(challenge: String) -> Bool {
            guard let verifier else { return false }
            return SessionRegistry.isSecret(Sign.challenge(forVerifier: verifier), challenge)
        }
    }

    /// What the app's sign-in page is asked to do: the request the desktop app's authentication
    /// session or browser makes to it, as `?redirect_uri=…&state=…&code_challenge=…&code_challenge_method=S256`.
    ///
    /// The redirect must be `http://127.0.0.1:<port>/spar-callback` or
    /// `http://[::1]:<port>/spar-callback`, or a custom scheme of the form `spar-<id>:/signin`; a
    /// request with another redirect, a missing or repeated parameter, or a method other than
    /// `S256` isn't one, so the page can't be made to send a code anywhere else.
    public struct SignInStart: Sendable {
        /// The challenge the app stores with the code it issues, and later checks with
        /// ``SignInCode/verifies(challenge:)``.
        public let codeChallenge: String
        private let redirectURI: String
        private let state: String

        /// The request's sign-in start, or `nil` if it isn't a good one.
        public init?(request: RouteRequest) {
            let items = request.queryItems
            func one(_ name: String) -> String? {
                let values = items.filter { $0.name == name }
                guard values.count == 1 else { return nil }
                return values[0].value
            }
            guard let redirect = one("redirect_uri"), Sign.isRedirect(redirect),
                let state = one("state"), Sign.isState(state),
                let challenge = one("code_challenge"), Sign.isChallenge(challenge),
                one("code_challenge_method") == "S256"
            else { return nil }
            redirectURI = redirect
            self.state = state
            codeChallenge = challenge
        }

        /// The address that takes the user back to the desktop app, with `code` and the `state`
        /// the app sent.
        public func redirect(code: String) -> URL {
            URL(string: "\(redirectURI)?code=\(Sign.encode(code))&state=\(Sign.encode(state))")
                ?? URL(fileURLWithPath: "/")
        }

        /// Where the sign-in page goes once the user is signed in, from the request's `return`:
        /// a path that begins with a single `/`, and so stays on the server; otherwise `/`.
        public static func returnPath(from request: RouteRequest) -> String {
            let values = request.queryItems.filter { $0.name == "return" }
            guard values.count == 1, let path = values[0].value, Sign.isSameOriginPath(path)
            else { return "/" }
            return path
        }
    }

    /// The rules the sign-in types share.
    enum Sign {
        /// The challenge for a verifier: its SHA-256, as unpadded base64url.
        static func challenge(forVerifier verifier: String) -> String {
            base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        }

        static func base64URL(_ data: Data) -> String {
            data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }

        private static func isUnreserved(_ byte: UInt8) -> Bool {
            (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte)
                || (0x61...0x7A).contains(byte) || byte == 0x2D || byte == 0x2E || byte == 0x5F
                || byte == 0x7E
        }

        /// A value the callback carries as it is: letters, digits, `-`, `.`, `_` and `~`.
        static func isState(_ text: String) -> Bool {
            !text.isEmpty && text.utf8.count <= 256 && text.utf8.allSatisfy(isUnreserved)
        }

        /// An S256 challenge: 43 characters of base64url.
        static func isChallenge(_ text: String) -> Bool {
            text.utf8.count == 43
                && text.utf8.allSatisfy { isUnreserved($0) && $0 != 0x2E && $0 != 0x7E }
        }

        /// A verifier RFC 7636 allows: 43 to 128 unreserved characters.
        static func isVerifier(_ text: String) -> Bool {
            (43...128).contains(text.utf8.count) && text.utf8.allSatisfy(isUnreserved)
        }

        static func isPort(_ text: Substring) -> Bool {
            guard (1...5).contains(text.utf8.count),
                text.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
                let port = Int(text)
            else { return false }
            return port >= 1 && port <= 65535 && !text.hasPrefix("0")
        }

        /// The loopback callback of a desktop app on Linux or Windows, or the custom scheme of one
        /// on macOS.
        static func isRedirect(_ text: String) -> Bool {
            for prefix in ["http://127.0.0.1:", "http://[::1]:"] where text.hasPrefix(prefix) {
                let rest = text.dropFirst(prefix.count)
                guard let slash = rest.firstIndex(of: "/") else { return false }
                return isPort(rest[..<slash]) && rest[slash...] == "/spar-callback"
            }
            let scheme = "spar-"
            guard text.hasPrefix(scheme), text.hasSuffix(":/signin") else { return false }
            let identifier = text.dropFirst(scheme.count).dropLast(":/signin".count)
            return !identifier.isEmpty && identifier.utf8.count <= 200
                && identifier.utf8.allSatisfy {
                    (0x30...0x39).contains($0) || (0x61...0x7A).contains($0) || $0 == 0x2D
                        || $0 == 0x2E
                }
        }

        /// A path that begins with a single `/`, and holds no backslash or control character.
        static func isSameOriginPath(_ text: String) -> Bool {
            let bytes = Array(text.utf8)
            guard bytes.count >= 1, bytes.count <= 2048, bytes[0] == 0x2F else { return false }
            if bytes.count > 1, bytes[1] == 0x2F || bytes[1] == 0x5C { return false }
            return bytes.allSatisfy { $0 > 0x20 && $0 != 0x7F && $0 != 0x5C }
        }

        /// Percent-encodes everything but unreserved characters.
        static func encode(_ text: String) -> String {
            var result = ""
            for byte in text.utf8 {
                if isUnreserved(byte) {
                    result.unicodeScalars.append(Unicode.Scalar(byte))
                } else {
                    result +=
                        "%" + (byte < 16 ? "0" : "") + String(byte, radix: 16, uppercase: true)
                }
            }
            return result
        }
    }

    /// The codes the completion route has seen lately, kept as digests, so a repeat is refused
    /// without calling the app's hook.
    final class SignInLedger: Sendable {
        /// How long a code is remembered.
        static let lifetime: TimeInterval = 10 * 60
        /// The most codes remembered; past it the oldest go first.
        static let capacity = 10_000

        private let seen = NIOLockedValueBox<[String: Date]>([:])
        private let now: @Sendable () -> Date

        init(now: @escaping @Sendable () -> Date = { Date() }) {
            self.now = now
        }

        /// Notes `code` as seen, and says whether this is the first time within its lifetime.
        func claim(_ code: String) -> Bool {
            let key = SHA256.hash(data: Data(code.utf8)).map { String(format: "%02x", $0) }
                .joined()
            let moment = now()
            return seen.withLockedValue { seen in
                seen = seen.filter { moment.timeIntervalSince($0.value) < Self.lifetime }
                if seen[key] != nil { return false }
                if seen.count >= Self.capacity,
                    let oldest = seen.min(by: { $0.value < $1.value })?.key
                {
                    seen[oldest] = nil
                }
                seen[key] = moment
                return true
            }
        }
    }

    /// The route Spar serves itself at `/spar/sign-in`, where a desktop app's window brings the
    /// code back from the system's browser.
    enum SignInCompletion {
        static let path = "/spar/sign-in"

        /// The route, which runs ``respond(to:signIn:ledger:)``.
        static func route(_ signIn: SignIn, ledger: SignInLedger) -> ServerRoute {
            ServerRoute(
                methods: [.get], path: path, originCheck: .never,
                handler: { request in await respond(to: request, signIn: signIn, ledger: ledger) })
        }

        /// Exchanges the code for cookies and sends the window to `/`, or says the link has
        /// expired. Nothing from the request is written anywhere.
        static func respond(
            to request: RouteRequest, signIn: SignIn, ledger: SignInLedger
        ) async -> RouteResponse {
            let items = request.queryItems
            let codes = items.filter { $0.name == "code" }
            let verifiers = items.filter { $0.name == "code_verifier" }
            guard codes.count == 1, verifiers.count <= 1, let code = codes[0].value,
                !code.isEmpty, code.utf8.count <= 512,
                verifiers.first.map({ $0.value.map(Sign.isVerifier) ?? false }) ?? true,
                ledger.claim(code),
                let cookies = await signIn.exchange(
                    SignInCode(code: code, verifier: verifiers.first?.value, request: request))
            else { return expired(signIn) }
            return RouteResponse(
                status: 303,
                headers: [
                    ("Location", "/"), ("Cache-Control", "no-store"),
                    ("Referrer-Policy", "no-referrer"),
                ],
                cookies: cookies)
        }

        /// Spar's own page for a link that can't be used, with a way back to the sign-in page.
        private static func expired(_ signIn: SignIn) -> RouteResponse {
            let page = """
                <!doctype html>
                <html lang="en"><head><meta charset="utf-8"><title>Sign-in expired</title>
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <style>body{font-family:system-ui,sans-serif;margin:0;min-height:100vh;display:flex;\
                flex-direction:column;align-items:center;justify-content:center;gap:12px;\
                text-align:center;padding:24px}a{color:inherit}</style></head>
                <body><h1>Sign-in expired</h1>
                <p>This sign-in link has expired or was already used.</p>
                <p><a href="\(escaped(signIn.path))">Sign in again</a></p></body></html>
                """
            return RouteResponse(
                status: 400,
                headers: [
                    ("Content-Type", "text/html; charset=utf-8"),
                    ("Cache-Control", "no-store"), ("Referrer-Policy", "no-referrer"),
                    (
                        "Content-Security-Policy",
                        "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; "
                            + "base-uri 'none'; form-action 'none'"
                    ),
                ], body: Data(page.utf8))
        }

        private static func escaped(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
    }
#endif
