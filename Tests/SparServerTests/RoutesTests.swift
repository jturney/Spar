#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOCore
    import NIOHTTP1
    import Testing

    @testable import SparServer

    private let ok: ServerRoute.Handler = { _ in .status(200) }

    private func route(
        _ path: String, _ methods: Set<ServerRoute.Method> = [.get],
        match: ServerRoute.Match = .exact
    ) -> ServerRoute {
        ServerRoute(methods: methods, path: path, match: match, handler: ok)
    }

    /// What a server with routes checks before it listens, and how a request's path finds its
    /// route: no sockets.
    @Suite struct RouteTableTests {
        private let assets: PageAssets

        init() throws {
            assets = try PageAssets()
        }

        private func table(_ routes: [ServerRoute]) throws -> RouteTable {
            try RouteTable(routes, assets: assets)
        }

        private func message(_ routes: [ServerRoute]) -> String? {
            do {
                _ = try table(routes)
                return nil
            } catch {
                return "\(error)"
            }
        }

        // MARK: A route's path

        @Test func aRoutePathIsASlashAndPlainSegments() throws {
            for path in ["/a", "/auth/verify", "/a.b/c_d/e-f/~g", "/v1/Users2"] {
                _ = try table([route(path)])
            }
            for path in [
                "", "/", "a", "a/b", "/a/", "/a//b", "/a/./b", "/a/../b", "/..", "/.", "/a b",
                "/a%2fb", "/a?b", "/a#b", "/a\\b", "/é", "/a;b", "//a",
            ] {
                #expect(
                    message([route(path)]) == "route \"\(path)\" is not a valid path", "\(path)")
                #expect(message([route(path, match: .prefix)]) != nil, "\(path)")
            }
        }

        @Test func aRouteNeedsAMethodAndSaneLimits() {
            #expect(message([route("/a", [])]) == "route \"/a\" has no methods")
            var big = route("/a")
            big.maxBodySize = ServerRoute.largestBodySize + 1
            #expect(message([big])?.contains("body limit") == true)
            big.maxBodySize = -1
            #expect(message([big])?.contains("body limit") == true)
            big.maxBodySize = ServerRoute.largestBodySize
            #expect(message([big]) == nil)
            var slow = route("/a")
            slow.timeout = .zero
            #expect(message([slow])?.contains("timeout") == true)
        }

        // MARK: Overlap

        @Test func routesThatCouldAnswerOneRequestStopTheServer() {
            #expect(message([route("/a"), route("/a")]) == "routes \"/a\" and \"/a\" overlap")
            #expect(message([route("/a", match: .prefix), route("/a/b")]) != nil)
            #expect(message([route("/a/b"), route("/a", match: .prefix)]) != nil)
            #expect(
                message([route("/a", match: .prefix), route("/a/b", match: .prefix)]) != nil)
            #expect(message([route("/a", [.get, .post]), route("/a", [.post])]) != nil)
        }

        @Test func routesThatCantAnswerOneRequestAreFine() throws {
            _ = try table([route("/a", [.get]), route("/a", [.post])])
            _ = try table([route("/a"), route("/ab"), route("/b/a")])
            _ = try table([route("/a", match: .prefix), route("/ab", match: .prefix)])
            _ = try table([route("/a/b"), route("/a", [.post], match: .prefix)])
        }

        // MARK: What the server answers itself

        @Test func aRouteCantCoverAPathTheServerOwns() {
            for path in [
                "/session", "/session/x", "/assets", "/assets/x", "/plugins", "/plugins/x.js",
                "/plugins.json", "/spar-server.js", "/spar.css", "/page.css",
                "/InterVariable.woff2",
            ] {
                let found = message([route(path)])
                #expect(
                    found?.hasPrefix("route \"\(path)\" overlaps the server's own ") == true,
                    "\(path)")
                #expect(message([route(path, match: .prefix)]) != nil, "\(path)")
            }
            #expect(
                message([route("/session/x")])
                    == "route \"/session/x\" overlaps the server's own /session")
        }

        @Test func aRouteCantCoverTheSignInCompletionPath() {
            for candidate in [
                route("/spar/sign-in"), route("/spar/sign-in", [.post]),
                route("/spar/sign-in", match: .prefix), route("/spar", match: .prefix),
            ] {
                #expect(
                    message([candidate]) == "route \"\(candidate.path)\" overlaps the server's "
                        + "own /spar/sign-in",
                    "\(candidate.path)")
            }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-routes-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            #expect(message([.folder(folder, at: "/spar")]) != nil)
        }

        @Test func theServersOwnRoutesAreAddedAfterTheAppsAndAnswerTheirPath() throws {
            let table = try RouteTable(
                [route("/a")], assets: assets,
                serverRoutes: [
                    SignInCompletion.route(
                        SignIn(path: "/sign-in", exchange: { _ in nil }), ledger: SignInLedger())
                ])
            #expect(table.entries.map(\.route.path) == ["/a", "/spar/sign-in"])
            let found = try #require(RequestPath(uri: "/spar/sign-in?code=x"))
            #expect(table.candidates(for: found).count == 1)
        }

        @Test func aRouteBesideTheServersPathsIsFine() {
            // A prefix that is the first segment of a renderer file covers nothing but that
            // path's own segments, so only the whole name does.
            #expect(message([route("/spar-sign-in")]) == nil)
            #expect(message([route("/spar/sign-ins")]) == nil)
            #expect(message([route("/spar/other", match: .prefix)]) == nil)
            #expect(message([route("/plugins.js")]) == nil)
            #expect(message([route("/sessions")]) == nil)
            #expect(message([route("/assetsx")]) == nil)
        }

        @Test func everyFileThePageTableHoldsIsProtected() {
            for path in assets.paths where path != "/" {
                #expect(message([route(path)]) != nil, "\(path)")
            }
        }

        @Test func aFolderRouteFollowsTheSameRules() throws {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-routes-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try Data("x".utf8).write(to: folder.appendingPathComponent("index.html"))
            #expect(message([.folder(folder, at: "/assets")])?.contains("/assets") == true)
            #expect(message([.folder(folder, at: "/session")])?.contains("/session") == true)
            #expect(message([.folder(folder, at: "/a/")]) != nil)
            #expect(message([.folder(folder, at: "/site", index: "missing.html")]) != nil)
            #expect(message([.folder(folder, at: "/site", index: "../index.html")]) != nil)
            #expect(
                message([.folder(folder, at: "/site", index: "index.html", policy: "a\nb")]) != nil)
            #expect(
                message([.folder(folder.appendingPathComponent("nope"), at: "/site")])
                    == "the static folder for \"/site\" isn't a folder")
            #expect(message([.folder(folder, at: "/site"), route("/site/x")]) != nil)
            #expect(message([.folder(folder, at: "/site", index: "index.html")]) == nil)
        }

        // MARK: Matching

        private func hits(_ routes: [ServerRoute], _ uri: String) throws -> [RouteTable.Hit] {
            guard let path = RequestPath(uri: uri) else { return [] }
            return try table(routes).candidates(for: path)
        }

        @Test func anExactRouteMatchesOnlyItsOwnPath() throws {
            let routes = [route("/auth/verify")]
            #expect(try hits(routes, "/auth/verify").count == 1)
            #expect(try hits(routes, "/auth/verify?x=1").count == 1)
            #expect(try hits(routes, "/auth/verify/").isEmpty)
            #expect(try hits(routes, "/auth/verify/x").isEmpty)
            #expect(try hits(routes, "/auth").isEmpty)
            #expect(try hits(routes, "/auth/verifyx").isEmpty)
            #expect(try hits(routes, "/AUTH/verify").isEmpty)
        }

        @Test func aPrefixRouteMatchesAtSegmentBoundaries() throws {
            let routes = [route("/files", match: .prefix)]
            #expect(try hits(routes, "/files").first?.components == [])
            #expect(try hits(routes, "/files/a/b").first?.components == ["a", "b"])
            #expect(try hits(routes, "/files/a%20b/%C3%A9").first?.components == ["a b", "é"])
            #expect(try hits(routes, "/files/a%20b").first?.path == "/files/a b")
            #expect(try hits(routes, "/filesystem").isEmpty)
            #expect(try hits(routes, "/files/").isEmpty)
            #expect(try hits(routes, "/files/a/").isEmpty)
        }

        @Test func aPathWithAnEncodedSeparatorOrADotSegmentMatchesNothing() throws {
            let routes = [route("/files", match: .prefix), route("/exact")]
            for uri in [
                "/files/..", "/files/a/../b", "/files/%2e%2e", "/files/%2E%2E/x", "/files/.",
                "/files/%2e", "/files/a%2fb", "/files/a%2Fb", "/files/a%5cb", "/files/a%5Cb",
                "/files/a%00b", "/files/a\0b", "/files/a\\b", "/files//b", "//files/a",
                "/exact%2f", "/exact%00", "/ex%61ct", "/exact#frag", "/exact ", "/files/%zz",
                "/files/%ff", "http://host/exact", "exact", "", "/files/é", "/files/a\u{7F}",
            ] {
                #expect(try hits(routes, uri).isEmpty, "\(uri.debugDescription)")
            }
        }

        @Test func aMethodPicksAmongTheRoutesOnAPath() throws {
            let routes = [route("/a", [.get]), route("/a", [.post]), route("/a", [.options])]
            let found = try hits(routes, "/a")
            #expect(found.count == 3)
            #expect(RouteTable.answering(.post, among: found)?.entry.route.methods == [.post])
            #expect(RouteTable.answering(.head, among: found)?.entry.route.methods == [.get])
            #expect(RouteTable.answering(.delete, among: found) == nil)
            #expect(RouteTable.answering(nil, among: found) == nil)
            #expect(RouteTable.allow(for: found) == "GET, HEAD, POST, OPTIONS")
            let headOnly = try hits([route("/h", [.head, .post])], "/h")
            #expect(RouteTable.answering(.head, among: headOnly) != nil)
            #expect(RouteTable.allow(for: headOnly) == "HEAD, POST")
        }

        @Test func anIndexFolderAnswersItsPrefixWithAndWithoutASlash() throws {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-routes-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try Data("x".utf8).write(to: folder.appendingPathComponent("index.html"))
            let withIndex = [ServerRoute.folder(folder, at: "/site", index: "index.html")]
            #expect(try hits(withIndex, "/site").first?.isIndex == true)
            #expect(try hits(withIndex, "/site/").first?.isIndex == true)
            #expect(try hits(withIndex, "/site/index.html/").isEmpty)
            #expect(try hits(withIndex, "/site//").isEmpty)
            let without = [ServerRoute.folder(folder, at: "/site")]
            #expect(try hits(without, "/site/").isEmpty)
            #expect(try hits(without, "/site").first?.isIndex == false)
        }

        @Test func theSignInPageIsARoutesPathOrAFoldersIndexWithItsSlash() throws {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-routes-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try Data("x".utf8).write(to: folder.appendingPathComponent("index.html"))
            let served = try table([
                .folder(folder, at: "/sign-in", index: "index.html"),
                .folder(folder, at: "/files"), route("/account/start"),
            ])
            func valid(_ path: String) -> Bool {
                SignIn(path: path) { _ in nil }.hasValidPath(in: served)
            }
            for path in ["/sign-in", "/sign-in/", "/account/start", "/elsewhere"] {
                #expect(valid(path), "\(path)")
            }
            // A trailing slash names only a folder's index; anything else there is a 404.
            for path in [
                "/files/", "/account/start/", "/elsewhere/", "/", "//", "", "sign-in",
                "/sign-in//", "/../sign-in", "/sign in/",
            ] {
                #expect(!valid(path), "\(path)")
            }
        }
    }

    /// The cookies a route can set: their rules, and what is written.
    @Suite struct ServerCookieTests {
        @Test func theDefaultsAreSecureHttpOnlyLaxAndAtTheRoot() throws {
            let cookie = try ServerCookie(name: "session", value: "abc")
            #expect(cookie.headerValue == "session=abc; Path=/; Secure; HttpOnly; SameSite=Lax")
        }

        @Test func everyAttributeIsWritten() throws {
            let cookie = try ServerCookie(
                name: "a", value: "b", maxAge: .seconds(90), path: "/app", domain: "example.com",
                secure: true, httpOnly: false, sameSite: .strict)
            #expect(
                cookie.headerValue
                    == "a=b; Path=/app; Domain=example.com; Max-Age=90; Secure; SameSite=Strict")
            let loose = try ServerCookie(
                name: "a", value: "b", secure: false, httpOnly: false, sameSite: .lax)
            #expect(loose.headerValue == "a=b; Path=/; SameSite=Lax")
            let none = try ServerCookie(name: "a", value: "b", sameSite: .none)
            #expect(none.headerValue.hasSuffix("; Secure; HttpOnly; SameSite=None"))
        }

        @Test func aNameIsAnRFCToken() {
            for name in ["", "a b", "a=b", "a;b", "a,b", "a\"b", "a\nb", "é", "a(b)", "a/b", "a@b"]
            {
                #expect(throws: RouteCookieError.name, "\(name.debugDescription)") {
                    try ServerCookie(name: name, value: "v")
                }
            }
            for name in ["a", "__Host-x", "a.b-c_d", "A1", "a!#$%&'*+^`|~"] {
                #expect(throws: Never.self) { try ServerCookie(name: name, value: "v") }
            }
        }

        @Test func aValueIsMadeOfCookieOctets() {
            for value in ["a b", "a;b", "a,b", "a\"b", "a\\b", "a\nb", "a\rb", "é", "a\0b"] {
                #expect(throws: RouteCookieError.value, "\(value.debugDescription)") {
                    try ServerCookie(name: "a", value: value)
                }
            }
            #expect(throws: Never.self) { try ServerCookie(name: "a", value: "") }
            #expect(throws: Never.self) { try ServerCookie(name: "a", value: "aZ09-_.~=+/!") }
        }

        @Test func aPathOrDomainCantHoldASemicolonOrAControl() {
            for bad in ["/a;b", "/a\nb", "/a\rb", "/a\0b", ""] {
                #expect(throws: RouteCookieError.attribute, "\(bad.debugDescription)") {
                    try ServerCookie(name: "a", value: "v", path: bad)
                }
            }
            for bad in ["a;b.com", "a\r\nSet-Cookie: x=y", ""] {
                #expect(throws: RouteCookieError.attribute, "\(bad.debugDescription)") {
                    try ServerCookie(name: "a", value: "v", domain: bad)
                }
            }
        }

        @Test func aHostCookieIsSecureAtTheRootWithNoDomain() {
            #expect(throws: Never.self) { try ServerCookie(name: "__Host-a", value: "v") }
            #expect(throws: RouteCookieError.hostPrefix) {
                try ServerCookie(name: "__Host-a", value: "v", secure: false)
            }
            #expect(throws: RouteCookieError.hostPrefix) {
                try ServerCookie(name: "__Host-a", value: "v", path: "/x")
            }
            #expect(throws: RouteCookieError.hostPrefix) {
                try ServerCookie(name: "__Host-a", value: "v", domain: "example.com")
            }
        }

        @Test func aSecureCookieIsSecure() {
            #expect(throws: Never.self) {
                try ServerCookie(name: "__Secure-a", value: "v", path: "/x")
            }
            #expect(throws: RouteCookieError.securePrefix) {
                try ServerCookie(name: "__Secure-a", value: "v", secure: false)
            }
        }

        @Test func sameSiteNoneNeedsSecure() {
            #expect(throws: RouteCookieError.sameSiteNone) {
                try ServerCookie(name: "a", value: "v", secure: false, sameSite: .none)
            }
            #expect(throws: Never.self) { try ServerCookie(name: "a", value: "v", sameSite: .none) }
        }

        @Test func aMaxAgeIsNotNegativeAndACookieIsAtMost4096Bytes() {
            #expect(throws: RouteCookieError.maxAge) {
                try ServerCookie(name: "a", value: "v", maxAge: .seconds(-1))
            }
            #expect(throws: Never.self) { try ServerCookie(name: "a", value: "v", maxAge: .zero) }
            #expect(throws: Never.self) {
                try ServerCookie(name: "a", value: String(repeating: "x", count: 4095))
            }
            #expect(throws: RouteCookieError.size) {
                try ServerCookie(name: "a", value: String(repeating: "x", count: 4096))
            }
        }

        @Test func anExpiredCookieRemovesTheOneWithItsNameAndPath() throws {
            #expect(
                try ServerCookie.expired("__Host-session").headerValue
                    == "__Host-session=; Path=/; Max-Age=0; Secure; HttpOnly; SameSite=Lax")
            #expect(
                try ServerCookie.expired("x", path: "/api").headerValue
                    == "x=; Path=/api; Max-Age=0; Secure; HttpOnly; SameSite=Lax")
        }
    }

    /// What a route's response becomes on the wire.
    @Suite struct RouteResponseTests {
        private func resolved(_ response: RouteResponse) -> ResolvedResponse? {
            ResolvedResponse(response)
        }

        @Test func theServersHeadersAreAddedUnlessTheHandlerSetsItsOwn() throws {
            let bare = try #require(resolved(.text("hi")))
            #expect(bare.headers.first(name: "X-Content-Type-Options") == "nosniff")
            #expect(bare.headers.first(name: "Referrer-Policy") == "no-referrer")
            #expect(bare.headers.first(name: "Cache-Control") == "no-store")
            #expect(
                bare.headers.first(name: "Content-Security-Policy")
                    == "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; "
                    + "form-action 'none'")
            let own = try #require(
                resolved(
                    RouteResponse(
                        headers: [
                            ("content-security-policy", "default-src 'self'"),
                            ("CACHE-CONTROL", "max-age=5"), ("x-content-type-options", "x"),
                            ("REFERRER-POLICY", "origin"),
                        ])))
            #expect(own.headers[canonicalForm: "content-security-policy"] == ["default-src 'self'"])
            #expect(own.headers[canonicalForm: "cache-control"] == ["max-age=5"])
            #expect(own.headers[canonicalForm: "x-content-type-options"] == ["x"])
            #expect(own.headers[canonicalForm: "referrer-policy"] == ["origin"])
        }

        @Test func aBodyWithoutATypeIsOctetStream() throws {
            let typed = try #require(resolved(RouteResponse(body: Data("x".utf8))))
            #expect(typed.headers.first(name: "Content-Type") == "application/octet-stream")
            let empty = try #require(resolved(.status(204)))
            #expect(empty.headers.first(name: "Content-Type") == nil)
            let json = try #require(resolved(try .json(["a": 1])))
            #expect(json.headers.first(name: "Content-Type") == "application/json")
            #expect(String(buffer: try #require(json.body)) == #"{"a":1}"#)
        }

        @Test func theServersOwnHeadersAndSetCookieCantBeSetAsHeaders() throws {
            let response = try #require(
                resolved(
                    RouteResponse(
                        headers: [
                            ("Content-Length", "1"), ("Transfer-Encoding", "chunked"),
                            ("Connection", "upgrade"), ("Upgrade", "websocket"),
                            ("Set-Cookie", "a=b"), ("Keep-Alive", "1"), ("X-Ok", "1"),
                        ], body: Data("hello".utf8),
                        cookies: [try ServerCookie(name: "c", value: "d")])))
            for name in [
                "Content-Length", "Transfer-Encoding", "Connection", "Upgrade", "Keep-Alive",
            ] {
                #expect(response.headers[name].isEmpty, "\(name)")
            }
            #expect(
                response.headers["Set-Cookie"] == ["c=d; Path=/; Secure; HttpOnly; SameSite=Lax"])
            #expect(response.headers["X-Ok"] == ["1"])
        }

        @Test func aHeaderWithALineBreakOrABadNameIsRefused() {
            for value in ["a\r\nSet-Cookie: x=y", "a\nb", "a\rb", "a\0b", "a\u{7F}b"] {
                #expect(
                    resolved(RouteResponse(headers: [("X-A", value)])) == nil,
                    "\(value.debugDescription)")
            }
            for name in ["", "X A", "X:A", "X\r\nA", "X-é", "X(A)"] {
                #expect(
                    resolved(RouteResponse(headers: [(name, "v")])) == nil,
                    "\(name.debugDescription)")
            }
            #expect(resolved(RouteResponse(headers: [("X-A", "tab\there")])) != nil)
        }

        @Test func aStatusOutsideTwoHundredToFiveNinetyNineIsRefused() {
            for status in [0, 99, 100, 101, 199, 600, 1000, -1] {
                #expect(resolved(.status(status)) == nil, "\(status)")
            }
            for status in [200, 204, 304, 404, 599] {
                #expect(resolved(.status(status)) != nil, "\(status)")
            }
        }

        @Test func noBodyIsKeptForAStatusThatHasNone() throws {
            let none = try #require(resolved(RouteResponse(status: 204, body: Data("x".utf8))))
            #expect(none.body == nil)
        }
    }

    /// The origin rule the session socket and the routes share.
    @Suite struct OriginRuleTests {
        private func permits(_ origin: String, host: String? = "app.example:8080") -> Bool {
            SessionRegistry.permits(
                origin: origin, host: host, allowed: ["https://front.example"])
        }

        @Test func theServersOwnOriginAndTheListedOnesPass() {
            #expect(permits("http://app.example:8080"))
            #expect(permits("https://APP.example:8080"))
            #expect(permits("https://front.example"))
            #expect(permits("http://app.example", host: "app.example"))
        }

        @Test func anythingElseIsRefused() {
            #expect(!permits("null"))
            #expect(!permits("https://evil.example"))
            #expect(!permits("http://app.example:8081"))
            #expect(!permits("http://app.example"))
            #expect(!permits("https://app.example:8080.evil.example"))
            #expect(!permits("ftp://app.example:8080"))
            #expect(!permits("app.example:8080"))
            #expect(!permits("http://app.example:8080", host: nil))
            #expect(!permits("", host: "app.example:8080"))
        }
    }

    /// The files of a static folder, listed once at startup.
    @Suite struct StaticFolderTests {
        /// A folder of files with links in and out of it, and a secret beside it.
        private func fixture() throws -> (root: URL, folder: URL) {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-static-\(UUID().uuidString)")
            let folder = root.appendingPathComponent("site")
            let fileManager = FileManager.default
            try fileManager.createDirectory(
                at: folder.appendingPathComponent("sub/deeper"), withIntermediateDirectories: true)
            try fileManager.createDirectory(
                at: root.appendingPathComponent("outside"), withIntermediateDirectories: true)
            func write(_ text: String, _ url: URL) throws { try Data(text.utf8).write(to: url) }
            try write("secret", root.appendingPathComponent("secret.txt"))
            try write("leak", root.appendingPathComponent("outside/leak.json"))
            try write("<html>", folder.appendingPathComponent("index.html"))
            try write("js", folder.appendingPathComponent("app.js"))
            try write("hidden", folder.appendingPathComponent(".hidden"))
            try write("space", folder.appendingPathComponent("sp ace.txt"))
            try write("colon", folder.appendingPathComponent("a:b.txt"))
            try write("deep", folder.appendingPathComponent("sub/deep.json"))
            try write("css", folder.appendingPathComponent("sub/deeper/x.css"))
            try write("x", folder.appendingPathComponent("sub/.git-ignored"))
            try fileManager.createDirectory(
                at: folder.appendingPathComponent("not plain"), withIntermediateDirectories: true)
            try write("in a folder with a space", folder.appendingPathComponent("not plain/f.txt"))
            try fileManager.createSymbolicLink(
                atPath: folder.appendingPathComponent("link-in.js").path,
                withDestinationPath: "app.js")
            try fileManager.createSymbolicLink(
                atPath: folder.appendingPathComponent("link-out.txt").path,
                withDestinationPath: root.appendingPathComponent("secret.txt").path)
            try fileManager.createSymbolicLink(
                atPath: folder.appendingPathComponent("linkdir").path, withDestinationPath: "sub")
            try fileManager.createSymbolicLink(
                atPath: folder.appendingPathComponent("outdir").path,
                withDestinationPath: root.appendingPathComponent("outside").path)
            try fileManager.createSymbolicLink(
                atPath: folder.appendingPathComponent("sub/deeper/up").path,
                withDestinationPath: "../..")
            try fileManager.createSymbolicLink(
                atPath: folder.appendingPathComponent("sub/deeper/self").path,
                withDestinationPath: ".")
            try fileManager.createSymbolicLink(
                atPath: folder.appendingPathComponent("dangling.js").path,
                withDestinationPath: "nothing-here.js")
            return (root, folder)
        }

        private func listing(_ folder: URL, index: String? = nil) throws -> StaticFolder {
            try StaticFolder(folder, at: "/site", index: index, policy: nil)
        }

        @Test func plainFilesInPlainFoldersAreListed() throws {
            let (root, folder) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let files = try listing(folder).files
            #expect(files["app.js"] != nil)
            #expect(files["index.html"] != nil)
            #expect(files["sub/deep.json"] != nil)
            #expect(files["sub/deeper/x.css"] != nil)
        }

        @Test func aDotfileASpaceAColonAndAFolderWithASpaceAreNotServedAndNotAnError() throws {
            let (root, folder) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let files = try listing(folder).files
            for name in [
                ".hidden", "sp ace.txt", "a:b.txt", "sub/.git-ignored", "not plain/f.txt",
                "not plain",
            ] {
                #expect(files[name] == nil, "\(name)")
            }
        }

        @Test func aLinkThatStaysInsideIsServedAndOneThatLeavesIsNot() throws {
            let (root, folder) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let files = try listing(folder).files
            #expect(files["link-in.js"] != nil)
            #expect(files["link-in.js"]?.path.hasSuffix("/site/app.js") == true)
            #expect(files["linkdir/deep.json"] != nil)
            #expect(files["link-out.txt"] == nil)
            #expect(files["outdir/leak.json"] == nil)
            #expect(files["dangling.js"] == nil)
            for file in files.values {
                #expect(!file.path.contains("secret") && !file.path.contains("leak"))
            }
        }

        @Test func aLinkToAFolderAboveOrToItselfIsNotFollowedRoundAgain() throws {
            let (root, folder) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let files = try listing(folder).files
            // The walk ended, and neither link is a name in the table.
            #expect(files.keys.allSatisfy { !$0.contains("up/") && !$0.contains("self/") })
        }

        @Test func anIndexMustBeAPlainFileInTheFolder() throws {
            let (root, folder) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(try listing(folder, index: "index.html").file(for: [], isIndex: true) != nil)
            #expect(try listing(folder).file(for: [], isIndex: true) == nil)
            #expect(throws: RouteError.self) { try listing(folder, index: "missing.html") }
            #expect(throws: RouteError.self) { try listing(folder, index: "sub/deep.json") }
            #expect(throws: RouteError.self) { try listing(folder, index: ".hidden") }
        }

        @Test func aRequestNamesAFileByItsPlainSegments() throws {
            let (root, folder) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let files = try listing(folder)
            #expect(files.file(for: ["app.js"], isIndex: false) != nil)
            #expect(files.file(for: ["sub", "deep.json"], isIndex: false) != nil)
            for components in [
                [], ["sub"], ["missing"], [".hidden"], ["sp ace.txt"], ["..", "site", "app.js"],
                [".."], ["sub", "..", "app.js"], ["app.js", ""], ["a/b"], ["sub/deep.json"],
                ["App.js"], ["link-out.txt"],
            ] {
                #expect(files.file(for: components, isIndex: false) == nil, "\(components)")
            }
        }

        @Test func aFolderDeeperThanEightLevelsOrWithMoreThan2000FilesStopsTheServer() throws {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-static-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            var deep = root
            for level in 0...StaticFolder.depthLimit + 1 {
                deep.appendPathComponent("d\(level)")
            }
            try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: deep.appendingPathComponent("f.txt"))
            #expect(throws: RouteError.self) { try listing(root) }

            let shallow = root.appendingPathComponent("shallow")
            var level = shallow
            for index in 0..<StaticFolder.depthLimit {
                level.appendPathComponent("d\(index)")
            }
            try FileManager.default.createDirectory(at: level, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: level.appendingPathComponent("f.txt"))
            #expect(try listing(shallow).files.count == 1)

            let many = root.appendingPathComponent("many")
            try FileManager.default.createDirectory(at: many, withIntermediateDirectories: true)
            for index in 0..<StaticFolder.fileLimit {
                try Data().write(to: many.appendingPathComponent("f\(index).txt"))
            }
            #expect(try listing(many).files.count == StaticFolder.fileLimit)
            try Data().write(to: many.appendingPathComponent("one-more.txt"))
            #expect(throws: RouteError.self) { try listing(many) }
        }

        @Test func typesComeFromTheExtensionAndNothingIsSniffed() {
            let expected = [
                "a.html": "text/html; charset=utf-8", "a.js": "text/javascript; charset=utf-8",
                "a.mjs": "text/javascript; charset=utf-8", "a.css": "text/css; charset=utf-8",
                "a.json": "application/json", "a.map": "application/json",
                "a.txt": "text/plain; charset=utf-8", "a.svg": "image/svg+xml",
                "a.png": "image/png", "a.jpg": "image/jpeg", "a.jpeg": "image/jpeg",
                "a.gif": "image/gif", "a.webp": "image/webp", "a.avif": "image/avif",
                "a.ico": "image/x-icon", "a.woff2": "font/woff2", "a.woff": "font/woff",
                "a.wasm": "application/wasm", "a.webmanifest": "application/manifest+json",
                "a.JS": "text/javascript; charset=utf-8", "a": "application/octet-stream",
                "a.exe": "application/octet-stream", "a.html.txt": "text/plain; charset=utf-8",
            ]
            for (name, type) in expected {
                #expect(StaticFolder.contentType(of: name) == type, "\(name)")
            }
        }

        @Test func thePolicyAllowsOnlyTheServersOwnOriginUnlessTheAppReplacesIt() throws {
            let (root, folder) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let standard = try listing(folder)
            #expect(
                standard.policy
                    == "default-src 'self'; object-src 'none'; frame-ancestors 'none'; "
                    + "base-uri 'self'; form-action 'self'")
            let custom = try StaticFolder(folder, at: "/site", index: nil, policy: "default-src *")
            #expect(custom.policy == "default-src *")
        }

        // MARK: The tag and the conditional request

        @Test func theTagIsWeakAndFollowsTheFilesSizeAndTime() throws {
            let (root, folder) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let path = folder.appendingPathComponent("app.js").path
            let first = try OpenedFile(path: path)
            defer { try? first.handle.close() }
            #expect(first.size == 2)
            #expect(first.etag.hasPrefix("W/\"") && first.etag.hasSuffix("\""))
            let again = try OpenedFile(path: path)
            defer { try? again.handle.close() }
            #expect(again.etag == first.etag)
            try Data("longer".utf8).write(to: URL(fileURLWithPath: path))
            let changed = try OpenedFile(path: path)
            defer { try? changed.handle.close() }
            #expect(changed.size == 6)
            #expect(changed.etag != first.etag)
        }

        @Test func aFileIsOpenedWithoutFollowingALinkAtItsEnd() throws {
            let (root, folder) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(throws: RouteError.self) {
                try OpenedFile(path: folder.appendingPathComponent("link-out.txt").path)
            }
            #expect(throws: RouteError.self) {
                try OpenedFile(path: folder.appendingPathComponent("sub").path)
            }
            #expect(throws: RouteError.self) {
                try OpenedFile(path: folder.appendingPathComponent("missing").path)
            }
        }

        @Test func ifNoneMatchComparesWeaklyAndAcceptsAStarAndAList() {
            let tag = "W/\"a-b-c-d\""
            #expect(RouteExchange.matches(tag, tag))
            #expect(RouteExchange.matches("\"a-b-c-d\"", tag))
            #expect(RouteExchange.matches("\"x\", W/\"a-b-c-d\" ,\"y\"", tag))
            #expect(RouteExchange.matches("*", tag))
            #expect(!RouteExchange.matches("\"a-b-c-e\"", tag))
            #expect(!RouteExchange.matches("", tag))
            #expect(!RouteExchange.matches(nil, tag))
        }
    }
#endif
