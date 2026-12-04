#if !os(WASI) && !os(Windows)
    import Crypto
    import Foundation
    import NIOConcurrencyHelpers
    import NIOCore
    import NIOEmbedded
    import NIOWebSocket
    import Testing

    @testable import SparServer

    private func request(_ uri: String, headers: [(name: String, value: String)] = [])
        -> RouteRequest
    {
        let path = uri.firstIndex(of: "?").map { String(uri[..<$0]) } ?? uri
        return RouteRequest(
            method: .get, uri: uri, path: path, pathComponents: [], headers: headers,
            body: Data(), remoteAddress: nil, peerAddress: nil)
    }

    /// RFC 7636, appendix B.
    private let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    private let rfcChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"

    private func start(
        redirect: String = "http://127.0.0.1:49152/spar-callback", state: String = "s-1",
        challenge: String = rfcChallenge, method: String = "S256"
    ) -> RouteRequest {
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: method),
        ]
        return request("/sign-in?" + (components.percentEncodedQuery ?? ""))
    }

    /// What a sign-in page is asked to do, and what it may send back.
    @Suite struct SignInStartTests {
        @Test func aLoopbackOrCustomSchemeRedirectIsAccepted() {
            for redirect in [
                "http://127.0.0.1:49152/spar-callback", "http://127.0.0.1:1/spar-callback",
                "http://127.0.0.1:65535/spar-callback", "http://[::1]:8080/spar-callback",
                "spar-com.example.app:/signin", "spar-app:/signin", "spar-my-app.v2:/signin",
            ] {
                #expect(SignInStart(request: start(redirect: redirect)) != nil, "\(redirect)")
            }
        }

        @Test func anyOtherRedirectIsRefused() {
            for redirect in [
                "", "https://127.0.0.1:49152/spar-callback", "http://localhost:49152/spar-callback",
                "http://127.0.0.1/spar-callback", "http://127.0.0.1:0/spar-callback",
                "http://127.0.0.1:65536/spar-callback", "http://127.0.0.1:080/spar-callback",
                "http://127.0.0.1:80a/spar-callback", "http://127.0.0.1:8080/other",
                "http://127.0.0.1:8080/spar-callback/", "http://127.0.0.1:8080/spar-callback?x=1",
                "http://127.0.0.1:8080/spar-callback#x", "http://user@127.0.0.1:8080/spar-callback",
                "http://127.0.0.1:8080@evil.example/spar-callback",
                "http://127.0.0.1.evil.example:8080/spar-callback",
                "http://[::2]:8080/spar-callback", "http://10.0.0.1:8080/spar-callback",
                "http://evil.example/spar-callback", "https://evil.example/", "//evil.example/",
                "spar-:/signin", "spar-APP:/signin", "spar-app:/other", "spar-app:/signin?x=1",
                "spar-app://signin", "spar-app:/signin/", "spar-a b:/signin", "other-app:/signin",
                "spar-app", "javascript:alert(1)", "spar-app_x:/signin",
            ] {
                #expect(SignInStart(request: start(redirect: redirect)) == nil, "\(redirect)")
            }
        }

        @Test func theMethodMustBeS256() {
            #expect(SignInStart(request: start(method: "plain")) == nil)
            #expect(SignInStart(request: start(method: "s256")) == nil)
            #expect(SignInStart(request: start(method: "")) == nil)
            #expect(SignInStart(request: start(method: "S256")) != nil)
            let missing = request(
                "/sign-in?redirect_uri=http%3A%2F%2F127.0.0.1%3A8080%2Fspar-callback&state=a"
                    + "&code_challenge=\(rfcChallenge)")
            #expect(SignInStart(request: missing) == nil)
        }

        @Test func stateAndChallengeAreCheckedAndNothingMayRepeat() {
            #expect(SignInStart(request: start(state: "")) == nil)
            #expect(SignInStart(request: start(state: "a b")) == nil)
            #expect(SignInStart(request: start(state: "a&b=c")) == nil)
            #expect(SignInStart(request: start(state: String(repeating: "a", count: 257))) == nil)
            #expect(SignInStart(request: start(challenge: "short")) == nil)
            #expect(SignInStart(request: start(challenge: rfcChallenge + "A")) == nil)
            #expect(
                SignInStart(request: start(challenge: String(rfcChallenge.dropLast()) + "="))
                    == nil)
            let base =
                "/sign-in?redirect_uri=http%3A%2F%2F127.0.0.1%3A8080%2Fspar-callback&state=a"
                + "&code_challenge=\(rfcChallenge)&code_challenge_method=S256"
            #expect(SignInStart(request: request(base)) != nil)
            for extra in [
                "&state=b", "&code_challenge_method=S256",
                "&redirect_uri=http%3A%2F%2F127.0.0.1%3A9%2Fspar-callback",
                "&code_challenge=\(rfcChallenge)",
            ] {
                #expect(SignInStart(request: request(base + extra)) == nil, "\(extra)")
            }
        }

        @Test func theChallengeIsKeptForTheAppToStore() throws {
            let parsed = try #require(SignInStart(request: start()))
            #expect(parsed.codeChallenge == rfcChallenge)
        }

        @Test func theRedirectCarriesTheCodeAndTheSameState() throws {
            let loopback = try #require(SignInStart(request: start(state: "Abc-1_2.3~")))
            #expect(
                loopback.redirect(code: "c0de").absoluteString
                    == "http://127.0.0.1:49152/spar-callback?code=c0de&state=Abc-1_2.3~")
            let scheme = try #require(
                SignInStart(request: start(redirect: "spar-com.example.app:/signin")))
            #expect(
                scheme.redirect(code: "c0de").absoluteString
                    == "spar-com.example.app:/signin?code=c0de&state=s-1")
            // A code with anything a URL could misread is encoded, so it can't add a parameter.
            #expect(
                loopback.redirect(code: "a&state=evil#x y").absoluteString
                    == "http://127.0.0.1:49152/spar-callback?code=a%26state%3Devil%23x%20y"
                    + "&state=Abc-1_2.3~")
        }

        @Test func theReturnPathStaysOnTheServer() {
            func returned(_ value: String?) -> String {
                let query =
                    value.map {
                        "?return="
                            + ($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
                    } ?? ""
                return SignInStart.returnPath(from: request("/sign-in" + query))
            }
            #expect(returned(nil) == "/")
            #expect(returned("/") == "/")
            #expect(returned("/a/b?c=d") == "/a/b?c=d")
            for bad in [
                "", "a", "https://evil.example/", "//evil.example", "/\\evil.example",
                "/a\\b", "/a b", "/a\nb", "javascript:alert(1)", "evil.example/", " /a",
                "/" + String(repeating: "a", count: 3000),
            ] {
                #expect(returned(bad) == "/", "\(bad)")
            }
            #expect(
                SignInStart.returnPath(from: request("/sign-in?return=/a&return=/b")) == "/")
        }
    }

    @Suite struct SignInCodeTests {
        private func code(_ verifier: String?) -> SignInCode {
            SignInCode(code: "c", verifier: verifier, request: request("/spar/sign-in"))
        }

        @Test func aVerifierMatchesItsS256ChallengeOnly() {
            #expect(code(rfcVerifier).verifies(challenge: rfcChallenge))
            #expect(!code(rfcVerifier).verifies(challenge: String(rfcChallenge.dropLast()) + "A"))
            #expect(!code(rfcVerifier + "x").verifies(challenge: rfcChallenge))
            #expect(!code(rfcVerifier).verifies(challenge: ""))
            // The verifier itself is not the challenge: that would be `plain`.
            #expect(!code(rfcVerifier).verifies(challenge: rfcVerifier))
        }

        @Test func noVerifierMatchesNothing() {
            #expect(!code(nil).verifies(challenge: rfcChallenge))
            #expect(!code(nil).verifies(challenge: ""))
        }

        @Test func theChallengeIsTheUnpaddedBase64URLOfTheSHA256() {
            #expect(Sign.challenge(forVerifier: rfcVerifier) == rfcChallenge)
            #expect(Sign.challenge(forVerifier: rfcVerifier).count == 43)
        }
    }

    /// What `/spar/sign-in` does with a code, with no socket.
    @Suite struct SignInCompletionTests {
        private final class Calls: Sendable {
            private let count = NIOLockedValueBox(0)
            var made: Int { count.withLockedValue { $0 } }
            func call() { count.withLockedValue { $0 += 1 } }
        }

        private func signIn(
            _ calls: Calls = Calls(), cookies: [ServerCookie]? = nil
        ) throws -> SignIn {
            let cookies = try cookies ?? [ServerCookie(name: "session", value: "abc")]
            return SignIn(
                path: "/sign-in",
                exchange: { code in
                    calls.call()
                    return code.verifies(challenge: rfcChallenge) ? cookies : nil
                })
        }

        private func respond(
            _ uri: String, _ signIn: SignIn, ledger: SignInLedger = SignInLedger()
        ) async -> RouteResponse {
            await SignInCompletion.respond(
                to: request(uri), signIn: signIn, ledger: ledger)
        }

        @Test func aGoodCodeSendsTheWindowToTheAppWithTheCookies() async throws {
            let calls = Calls()
            let reply = await respond(
                "/spar/sign-in?code=abc&code_verifier=\(rfcVerifier)", try signIn(calls))
            #expect(reply.status == 303)
            #expect(reply.headers.first { $0.name == "Location" }?.value == "/")
            #expect(reply.cookies.map(\.name) == ["session"])
            #expect(reply.headers.first { $0.name == "Cache-Control" }?.value == "no-store")
            #expect(reply.headers.first { $0.name == "Referrer-Policy" }?.value == "no-referrer")
            #expect(calls.made == 1)
        }

        @Test func aCodeTheHookRefusesGetsTheExpiredPageWithAWayBack() async throws {
            let reply = await respond(
                "/spar/sign-in?code=abc&code_verifier=\(rfcVerifier.dropLast())A", try signIn())
            #expect(reply.status == 400)
            #expect(reply.cookies.isEmpty)
            let page = String(decoding: reply.body, as: UTF8.self)
            #expect(page.contains("This sign-in link has expired or was already used"))
            #expect(page.contains(#"<a href="/sign-in">"#))
            #expect(reply.headers.first { $0.name == "Cache-Control" }?.value == "no-store")
            #expect(reply.headers.first { $0.name == "Referrer-Policy" }?.value == "no-referrer")
            #expect(reply.headers.first { $0.name == "Location" } == nil)
        }

        @Test func aRepeatedCodeIsRefusedWithoutCallingTheHook() async throws {
            let calls = Calls()
            let hook = try signIn(calls)
            let ledger = SignInLedger()
            let uri = "/spar/sign-in?code=abc&code_verifier=\(rfcVerifier)"
            #expect(await respond(uri, hook, ledger: ledger).status == 303)
            #expect(calls.made == 1)
            #expect(await respond(uri, hook, ledger: ledger).status == 400)
            #expect(await respond(uri, hook, ledger: ledger).status == 400)
            #expect(calls.made == 1)
            // A different code is another sign-in.
            #expect(
                await respond(
                    "/spar/sign-in?code=def&code_verifier=\(rfcVerifier)", hook, ledger: ledger
                )
                .status == 303)
            #expect(calls.made == 2)
        }

        @Test func aCodeTheHookRefusedIsUsedUpToo() async throws {
            let calls = Calls()
            let hook = try signIn(calls)
            let ledger = SignInLedger()
            let bad = "/spar/sign-in?code=abc&code_verifier=\(rfcVerifier.dropLast())A"
            #expect(await respond(bad, hook, ledger: ledger).status == 400)
            #expect(
                await respond(
                    "/spar/sign-in?code=abc&code_verifier=\(rfcVerifier)", hook, ledger: ledger
                ).status == 400)
            #expect(calls.made == 1)
        }

        @Test func aRequestThatIsNotACodeNeverReachesTheHook() async throws {
            let calls = Calls()
            let hook = try signIn(calls)
            for uri in [
                "/spar/sign-in", "/spar/sign-in?code=", "/spar/sign-in?code",
                "/spar/sign-in?code=a&code=b", "/spar/sign-in?code=a&code_verifier=short",
                "/spar/sign-in?code=a&code_verifier=\(rfcVerifier)&code_verifier=\(rfcVerifier)",
                "/spar/sign-in?code=a&code_verifier=\(String(repeating: "a", count: 129))",
                "/spar/sign-in?code=a&code_verifier=\(rfcVerifier.dropLast())!",
                "/spar/sign-in?code=\(String(repeating: "a", count: 513))",
            ] {
                #expect(await respond(uri, hook).status == 400, "\(uri)")
            }
            #expect(calls.made == 0)
        }

        @Test func aCodeWithoutAVerifierReachesTheHookWithNone() async throws {
            let seen = NIOLockedValueBox<[String?]>([])
            let hook = SignIn(
                path: "/sign-in",
                exchange: { code in
                    seen.withLockedValue { $0.append(code.verifier) }
                    return []
                })
            #expect(await respond("/spar/sign-in?code=abc", hook).status == 303)
            #expect(seen.withLockedValue { $0 } == [nil])
        }

        @Test func theRouteIsAnExactGETAtTheServersOwnPath() {
            let route = SignInCompletion.route(
                SignIn(path: "/sign-in", exchange: { _ in nil }), ledger: SignInLedger())
            #expect(route.path == "/spar/sign-in")
            #expect(route.match == .exact)
            #expect(route.methods == [.get])
            #expect(route.requiresDesktopSecret)
        }
    }

    @Suite struct SignInLedgerTests {
        private final class Clock: Sendable {
            private let moment = NIOLockedValueBox(Date(timeIntervalSince1970: 1_000_000))
            var now: Date { moment.withLockedValue { $0 } }
            func advance(_ seconds: TimeInterval) {
                moment.withLockedValue { $0 = $0.addingTimeInterval(seconds) }
            }
        }

        @Test func aCodeIsSeenOnceForTenMinutes() {
            let clock = Clock()
            let ledger = SignInLedger(now: { clock.now })
            #expect(ledger.claim("a"))
            #expect(!ledger.claim("a"))
            #expect(ledger.claim("b"))
            clock.advance(599)
            #expect(!ledger.claim("a"))
            clock.advance(2)
            #expect(ledger.claim("a"))
        }

        @Test func theOldestAreForgottenPastTheCapacity() {
            let clock = Clock()
            let ledger = SignInLedger(now: { clock.now })
            for index in 0..<SignInLedger.capacity {
                #expect(ledger.claim("code-\(index)"))
                clock.advance(0.001)
            }
            #expect(ledger.claim("one-more"))
            // The first was dropped to make room; a later one is still known.
            #expect(ledger.claim("code-0"))
            #expect(!ledger.claim("code-\(SignInLedger.capacity - 1)"))
        }
    }

    /// How a page learns where to sign in.
    @Suite struct SignInRefusalTests {
        private func registry(signIn: SignIn?) -> SessionRegistry {
            SessionRegistry(
                launcher: SessionLauncher(
                    executable: URL(fileURLWithPath: "/bin/false"), arguments: []),
                configuration: .init(authenticate: { _ in nil }, signIn: signIn),
                replayLimit: 1 << 20)
        }

        private let signIn = SignIn(path: "/sign-in", exchange: { _ in nil })

        @Test func onlyANotSignedInReasonNamesTheSignInPage() {
            let registry = registry(signIn: signIn)
            #expect(registry.signInPath(for: SessionRegistry.notSignedIn) == "/sign-in")
            #expect(registry.signInPath(for: SessionRegistry.signedOut) == "/sign-in")
            #expect(
                registry.signInPath(for: "The server is busy. Try again in a few minutes.") == nil)
            #expect(registry.signInPath(for: nil) == nil)
        }

        @Test func withoutASignInNothingIsNamed() {
            let registry = registry(signIn: nil)
            #expect(registry.signInPath(for: SessionRegistry.notSignedIn) == nil)
            #expect(registry.signInPath(for: SessionRegistry.signedOut) == nil)
        }

        private func control(_ closing: SessionClosing) throws -> [String: Any] {
            let channel = EmbeddedChannel()
            ClientSession.writeClosing(closing, to: channel)
            var frame = try #require(try channel.readOutbound(as: WebSocketFrame.self))
            #expect(frame.opcode == .text)
            let text = frame.data.readString(length: frame.data.readableBytes) ?? ""
            let object = try JSONSerialization.jsonObject(with: Data(text.utf8))
            return try #require(object as? [String: Any])
        }

        @Test func theRefusedMessageCarriesTheSignInPage() throws {
            let message = try control(
                SessionClosing(reason: SessionRegistry.notSignedIn, signIn: "/sign-in"))
            #expect(message["refused"] as? String == SessionRegistry.notSignedIn)
            #expect(message["signIn"] as? String == "/sign-in")
            #expect(message.count == 2)
        }

        @Test func aRefusalWithoutOneIsAsItWas() throws {
            let message = try control(SessionClosing(reason: "The server is busy."))
            #expect(message["refused"] as? String == "The server is busy.")
            #expect(message.count == 1)
        }

        @Test func thePageRequestIsToldWhereToGoAndWhatItAskedFor() {
            let access = PageAccess(
                registry: registry(signIn: signIn), signInPath: "/sign-in")
            #expect(access.redirect(for: "/") == "/sign-in?return=%2F")
            #expect(access.redirect(for: "/?a=b&c=d") == "/sign-in?return=%2F%3Fa%3Db%26c%3Dd")
            #expect(
                access.redirect(for: "/?x=\r\nSet-Cookie: a")
                    == "/sign-in?return=%2F%3Fx%3D%0D%0ASet-Cookie%3A%20a")
        }

        @Test func aRequestIsForASessionUnlessItSaysItIsForThePage() {
            let plain = ServerRequest(uri: "/session", headers: [], remoteAddress: nil)
            #expect(plain.purpose == .session)
            let page = ServerRequest(uri: "/", headers: [], remoteAddress: nil, purpose: .page)
            #expect(page.purpose == .page)
        }
    }
#endif
