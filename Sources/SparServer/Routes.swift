// The app's own HTTP routes: ordinary requests answered by the supervisor beside the session's
// WebSocket, and a folder of static files (docs/server.md, "Routes").

#if !os(WASI) && !os(Windows)
    import Foundation

    /// An HTTP endpoint the app serves beside the session's WebSocket, or a folder of static
    /// files.
    ///
    /// A route runs in the supervisor, before and apart from any session, and it is not
    /// authenticated: ``SparServer/Configuration/authenticate`` decides who may open a session and
    /// does not run for a route, so a sign-in endpoint can be reached by someone who isn't signed
    /// in yet. A route that serves signed-in users checks the request itself;
    /// ``RouteRequest/serverRequest`` is the value the authentication hook takes, so one function
    /// can serve both.
    ///
    /// A route's path is exact, or a prefix that matches at segment boundaries. Matching works on
    /// the path as the client wrote it: a path with an encoded separator, a dot segment, an empty
    /// segment or a trailing slash matches no route, and is a 404. No two routes may match the
    /// same method and path, and none may cover a path the server answers itself (`/`,
    /// `/session`, `/assets`, `/plugins`, `/plugins.json` and the renderer's files); a route that
    /// does stops the server at startup.
    ///
    /// ```swift
    /// SparServer.run(
    ///     LibraryApp.self,
    ///     configuration: .init(
    ///         routes: [
    ///             .folder(signInFolder, at: "/sign-in", index: "index.html"),
    ///             .post("/auth/verify") { request in
    ///                 let session = try await passkeys.verify(request.body)
    ///                 return try .json(
    ///                     ["ok": true],
    ///                     cookies: [ServerCookie(name: "__Host-session", value: session)])
    ///             },
    ///         ]))
    /// ```
    ///
    /// Routes run off the main actor. Nothing from a request is written to a log.
    public struct ServerRoute: Sendable {
        /// A request method a route can answer. Any other method is a 405.
        public enum Method: String, Sendable, Hashable, CaseIterable {
            case get, head, post, put, patch, delete, options
        }

        /// How a route's path matches a request's.
        public enum Match: Sendable, Hashable {
            /// Only the route's own path.
            case exact
            /// The route's path, and any longer path whose next character is `/`, so `/files`
            /// matches `/files` and `/files/a/b`, and not `/filesystem`. The rest of the path is
            /// ``RouteRequest/pathComponents``.
            case prefix
        }

        /// When the server checks that a browser's page is from the server's own origin.
        public enum OriginCheck: Sendable, Hashable {
            /// For `POST`, `PUT`, `PATCH` and `DELETE`: a request whose `Origin` is neither the
            /// server's own nor in ``SparServer/Configuration/allowedOrigins``, including
            /// `Origin: null`, is a 403 and never reaches the handler. A request that names no
            /// origin isn't from a browser, and passes.
            case unsafeMethods
            /// Never. The route checks for itself.
            case never
        }

        /// What answers a request.
        enum Kind: Sendable {
            case handler(Handler)
            case folder(URL, index: String?, policy: String?)
        }

        /// What a route does with a request: the answer, or an error, which the client sees as a
        /// 500 with no detail.
        public typealias Handler = @Sendable (RouteRequest) async throws -> RouteResponse

        /// The largest ``maxBodySize`` a route may have.
        public static let largestBodySize = 16 << 20

        /// The methods it answers. `HEAD` runs a `GET` route's handler with the body dropped, unless
        /// the route lists `head`.
        public var methods: Set<Method>
        /// Where it is, such as `/auth/verify`: it begins with `/`, has no trailing `/`, and each
        /// segment is made of ASCII letters, digits, `.`, `_`, `-` and `~`, and isn't `.` or `..`.
        public var path: String
        /// Whether `path` matches only itself, or what's under it too.
        public var match: Match
        /// The most bytes of body a request may have, 64 KiB by default and 16 MiB at most. A
        /// request with more is a 413, and the connection closes.
        public var maxBodySize: Int
        /// When the server checks the request's origin.
        public var originCheck: OriginCheck
        /// Whether the request must carry the server's desktop secret as its `spar-desktop`
        /// cookie, when the server has one: a request without it is a 403. `true` by default.
        public var requiresDesktopSecret: Bool
        /// How long a request may take, from its head to its answer, before the client gets a 503
        /// and the handler's task is cancelled. A handler that doesn't check for cancellation
        /// keeps running; the limit bounds the client's wait, not the handler's work.
        public var timeout: Duration
        var kind: Kind

        /// Creates a route.
        public init(
            methods: Set<Method>, path: String, match: Match = .exact,
            maxBodySize: Int = 64 << 10, originCheck: OriginCheck = .unsafeMethods,
            requiresDesktopSecret: Bool = true, timeout: Duration = .seconds(30),
            handler: @escaping Handler
        ) {
            self.methods = methods
            self.path = path
            self.match = match
            self.maxBodySize = maxBodySize
            self.originCheck = originCheck
            self.requiresDesktopSecret = requiresDesktopSecret
            self.timeout = timeout
            kind = .handler(handler)
        }

        /// A route for `GET`, and so for `HEAD`.
        public static func get(
            _ path: String, match: Match = .exact, handler: @escaping Handler
        ) -> ServerRoute {
            ServerRoute(methods: [.get], path: path, match: match, handler: handler)
        }

        /// A route for `POST`.
        public static func post(
            _ path: String, match: Match = .exact, maxBodySize: Int = 64 << 10,
            originCheck: OriginCheck = .unsafeMethods, handler: @escaping Handler
        ) -> ServerRoute {
            ServerRoute(
                methods: [.post], path: path, match: match, maxBodySize: maxBodySize,
                originCheck: originCheck, handler: handler)
        }

        /// A folder of files, read when the server starts, served under `prefix`.
        ///
        /// Only files whose names are plain (letters, digits, `.`, `_`, `-`, no leading dot) in
        /// folders whose names are plain, and that, with symbolic links followed, stay inside the
        /// folder, are served; a request that names anything else is 404. The folder may have
        /// subfolders, to a depth of 8 and at most 2,000 files; a folder with more stops the server
        /// at startup. Files are listed once, so adding or removing one needs a restart; a file
        /// edited in place is served as it is.
        ///
        /// Each file is streamed from disk when asked for, with no size limit, for `GET` and
        /// `HEAD`. It is served with its type from its extension, `nosniff`, a weak `ETag` from
        /// its size, modification time and inode, and `Cache-Control: no-cache`, so a changed file
        /// is fetched again and an unchanged one answers `304`. A `Range` request gets the whole
        /// file.
        ///
        /// With `index`, the file of that name serves `prefix` itself and `prefix/`. A page served
        /// there should use URLs that begin with `/`, since a relative one resolves against the
        /// page's own path.
        ///
        /// The files are served with a policy that allows only the server's own origin, so a
        /// page's script and styles are files, not inline:
        /// `default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'`.
        /// `policy` replaces it, for a page that needs more; the app that writes one chose to
        /// weaken it.
        ///
        /// Like every route, the folder is open to a client nobody has signed in; with a
        /// ``SparServer/Configuration/desktopSecret`` it requires the secret's cookie.
        public static func folder(
            _ folder: URL, at prefix: String, index: String? = nil, policy: String? = nil
        ) -> ServerRoute {
            var route = ServerRoute(
                methods: [.get, .head], path: prefix, match: .prefix, originCheck: .never,
                handler: { _ in RouteResponse.status(404) })
            route.kind = .folder(folder, index: index, policy: policy)
            return route
        }
    }

    /// A request to a route.
    public struct RouteRequest: Sendable {
        /// The request's method.
        public var method: ServerRoute.Method
        /// The request's path, percent-decoded, after the server checked it holds no `..`,
        /// encoded separator, empty segment or NUL.
        public var path: String
        /// The path's segments after the route's own path, for a prefix route, each
        /// percent-decoded and so never holding a `/`.
        public var pathComponents: [String]
        /// The query's items, percent-decoded.
        public var queryItems: [URLQueryItem]
        /// The request's headers, in order; a name can appear more than once.
        public var headers: [(name: String, value: String)]
        /// The body, at most the route's ``ServerRoute/maxBodySize`` bytes.
        public var body: Data
        /// The client's address as the server resolved it (``ServerRequest/remoteAddress``).
        public var remoteAddress: String?
        /// The connection's own address (``ServerRequest/peerAddress``).
        public var peerAddress: String?
        /// The path and query as the client wrote them.
        let uri: String

        init(
            method: ServerRoute.Method, uri: String, path: String, pathComponents: [String],
            headers: [(name: String, value: String)], body: Data, remoteAddress: String?,
            peerAddress: String?
        ) {
            self.method = method
            self.uri = uri
            self.path = path
            self.pathComponents = pathComponents
            self.headers = headers
            self.body = body
            self.remoteAddress = remoteAddress
            self.peerAddress = peerAddress
            let query = uri.firstIndex(of: "?").map { String(uri[uri.index(after: $0)...]) }
            queryItems = query.flatMap { URLComponents(string: "?\($0)")?.queryItems } ?? []
        }

        /// The first value of a header, by its name in any case.
        public func header(_ name: String) -> String? {
            serverRequest.header(name)
        }

        /// The cookies the request sent, by name; the first of a name wins.
        public var cookies: [String: String] {
            serverRequest.cookies
        }

        /// The same request as the authentication hook takes, so one function can check who a
        /// client is for both.
        public var serverRequest: ServerRequest {
            ServerRequest(
                uri: uri, headers: headers, remoteAddress: remoteAddress,
                peerAddress: peerAddress)
        }
    }

    /// A route's answer.
    ///
    /// Unless the handler sets its own, the server adds `X-Content-Type-Options: nosniff`,
    /// `Referrer-Policy: no-referrer`, `Cache-Control: no-store` and a policy that allows nothing
    /// (`default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'`), enough
    /// for a script to read JSON or text; a handler that returns a page sets its own policy, or
    /// better serves the page from a ``ServerRoute/folder(_:at:index:policy:)``. A body with no
    /// `Content-Type` is `application/octet-stream`. The server writes `Content-Length`,
    /// `Connection` and `Transfer-Encoding` itself, and ignores a handler's own, and sets cookies
    /// only from ``cookies``, so every one is checked. A header whose name isn't a token, or whose
    /// value holds a CR, LF or NUL, makes the answer a 500; so does a status outside 200 to 599.
    public struct RouteResponse: Sendable {
        /// The status code.
        public var status: Int
        /// The headers to send, in order.
        public var headers: [(name: String, value: String)]
        /// The body.
        public var body: Data
        /// Cookies to set, each as its own `Set-Cookie` header.
        public var cookies: [ServerCookie]

        /// Creates a response.
        public init(
            status: Int = 200, headers: [(name: String, value: String)] = [],
            body: Data = Data(), cookies: [ServerCookie] = []
        ) {
            self.status = status
            self.headers = headers
            self.body = body
            self.cookies = cookies
        }

        /// A response whose body is `value` as JSON, with `Content-Type: application/json`.
        public static func json<Value: Encodable>(
            _ value: Value, status: Int = 200, cookies: [ServerCookie] = []
        ) throws -> RouteResponse {
            RouteResponse(
                status: status, headers: [("Content-Type", "application/json")],
                body: try JSONEncoder().encode(value), cookies: cookies)
        }

        /// A response whose body is `text`, with `Content-Type: text/plain; charset=utf-8`.
        public static func text(
            _ text: String, status: Int = 200, cookies: [ServerCookie] = []
        ) -> RouteResponse {
            RouteResponse(
                status: status, headers: [("Content-Type", "text/plain; charset=utf-8")],
                body: Data(text.utf8), cookies: cookies)
        }

        /// A response with a status and nothing else.
        public static func status(_ status: Int) -> RouteResponse {
            RouteResponse(status: status)
        }
    }

    /// A cookie to set. Its attributes are checked when it is made.
    ///
    /// A cookie that starts with `__Host-` must be `secure`, have path `/` and no domain; one that
    /// starts with `__Secure-` must be `secure`; `SameSite=None` needs `secure`. A cookie that
    /// breaks one of these, or whose name or value isn't made of the characters a cookie may hold,
    /// throws, rather than being sent for a browser to discard. A handler has no reason to catch
    /// it: the client then gets a 500 with no detail.
    ///
    /// The defaults are `Path=/`, `Secure`, `HttpOnly` and `SameSite=Lax`. `Strict` would drop the
    /// cookie on the first navigation from another site, so a link from an email would look
    /// signed out. `secure: false` is for a development server on plain HTTP; a `__Host-` name
    /// refuses it. There is no `Expires`: `Max-Age` is enough.
    public struct ServerCookie: Sendable {
        /// When a browser sends the cookie with a request from another site.
        public enum SameSite: Sendable {
            case strict, lax, none
        }

        /// The cookie's name.
        public let name: String
        /// The cookie's value, made of the characters a cookie value may hold: an app that wants
        /// arbitrary bytes encodes them, as base64url.
        public let value: String
        /// How long the browser keeps it, or `nil` for as long as the browser session.
        public let maxAge: Duration?
        /// The path it is sent for.
        public let path: String
        /// The domain it is sent to, or `nil` for the host that set it only.
        public let domain: String?
        /// Whether the browser sends it only over HTTPS.
        public let secure: Bool
        /// Whether a page's script can't read it.
        public let httpOnly: Bool
        /// When it is sent with a request from another site.
        public let sameSite: SameSite

        /// Makes a cookie, or throws if its attributes break a rule.
        public init(
            name: String, value: String, maxAge: Duration? = nil, path: String = "/",
            domain: String? = nil, secure: Bool = true, httpOnly: Bool = true,
            sameSite: SameSite = .lax
        ) throws {
            guard Self.isToken(name) else { throw RouteCookieError.name }
            guard value.utf8.allSatisfy(Self.isCookieOctet) else { throw RouteCookieError.value }
            guard !Self.hasControlOrSemicolon(path), !path.isEmpty,
                domain.map({ !Self.hasControlOrSemicolon($0) && !$0.isEmpty }) ?? true
            else { throw RouteCookieError.attribute }
            if name.hasPrefix("__Host-") {
                guard secure, path == "/", domain == nil else { throw RouteCookieError.hostPrefix }
            }
            if name.hasPrefix("__Secure-"), !secure { throw RouteCookieError.securePrefix }
            if sameSite == .none, !secure { throw RouteCookieError.sameSiteNone }
            if let maxAge, maxAge < .zero { throw RouteCookieError.maxAge }
            guard name.utf8.count + value.utf8.count <= 4096 else { throw RouteCookieError.size }
            self.name = name
            self.value = value
            self.maxAge = maxAge
            self.path = path
            self.domain = domain
            self.secure = secure
            self.httpOnly = httpOnly
            self.sameSite = sameSite
        }

        /// A cookie that removes the one with this name and path.
        public static func expired(_ name: String, path: String = "/") throws -> ServerCookie {
            try ServerCookie(name: name, value: "", maxAge: .zero, path: path)
        }

        /// The `Set-Cookie` header's value.
        var headerValue: String {
            var text = "\(name)=\(value); Path=\(path)"
            if let domain { text += "; Domain=\(domain)" }
            if let maxAge { text += "; Max-Age=\(maxAge.components.seconds)" }
            if secure { text += "; Secure" }
            if httpOnly { text += "; HttpOnly" }
            switch sameSite {
            case .strict: text += "; SameSite=Strict"
            case .lax: text += "; SameSite=Lax"
            case .none: text += "; SameSite=None"
            }
            return text
        }

        /// An RFC 6265 token: ASCII letters, digits and `!#$%&'*+-.^_`|~`.
        static func isToken(_ text: String) -> Bool {
            !text.isEmpty && text.utf8.allSatisfy(RouteHeaders.isTokenCharacter)
        }

        /// A cookie-octet: printable ASCII except space, `"`, `,`, `;` and `\`.
        private static func isCookieOctet(_ byte: UInt8) -> Bool {
            byte == 0x21 || (0x23...0x2B).contains(byte) || (0x2D...0x3A).contains(byte)
                || (0x3C...0x5B).contains(byte) || (0x5D...0x7E).contains(byte)
        }

        private static func hasControlOrSemicolon(_ text: String) -> Bool {
            text.utf8.contains { $0 < 0x20 || $0 == 0x7F || $0 == 0x3B }
        }
    }

    /// Why a cookie can't be made.
    enum RouteCookieError: Error, Equatable {
        case name, value, attribute, hostPrefix, securePrefix, sameSiteNone, maxAge, size
    }
#endif
