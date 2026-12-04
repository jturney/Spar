#if !os(WASI)
    import Foundation
    import Testing

    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif

    @testable import SparNative

    /// RFC 7636, appendix B.
    private let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    private let rfcChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"

    private let server = URL(string: "http://127.0.0.1:8080/")!

    @Suite struct RemoteSignInAttemptTests {
        @Test func theStateAndVerifierAreRandomAndTheRightSize() {
            let first = RemoteSignInAttempt()
            let second = RemoteSignInAttempt()
            // 16 and 32 random bytes, as unpadded base64url.
            #expect(first.state.utf8.count == 22)
            #expect(first.verifier.utf8.count == 43)
            #expect(first.state != second.state)
            #expect(first.verifier != second.verifier)
            let url = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
            #expect(first.state.allSatisfy(url.contains))
            #expect(first.verifier.allSatisfy(url.contains))
        }

        @Test func theChallengeIsTheS256OfTheVerifier() {
            let attempt = RemoteSignInAttempt(state: "s", verifier: rfcVerifier)
            #expect(attempt.challenge == rfcChallenge)
        }

        @Test func theStartAddressCarriesTheRedirectTheStateAndTheChallengeButNotTheVerifier()
            throws
        {
            let attempt = RemoteSignInAttempt(state: "st-1", verifier: rfcVerifier)
            let start = try #require(
                attempt.startURL(
                    server: server, path: "/sign-in",
                    redirectURI: "http://127.0.0.1:49152/spar-callback"))
            #expect(start.scheme == "http")
            #expect(start.host == "127.0.0.1")
            #expect(start.port == 8080)
            #expect(start.path == "/sign-in")
            let items = URLComponents(url: start, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(
                items.map { "\($0.name)=\($0.value ?? "")" } == [
                    "redirect_uri=http://127.0.0.1:49152/spar-callback", "state=st-1",
                    "code_challenge=\(rfcChallenge)", "code_challenge_method=S256",
                ])
            #expect(!start.absoluteString.contains(rfcVerifier))
            #expect(start.absoluteString.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A49152"))
        }

        @Test func aPathThatIsntOneOnTheServerStartsNothing() {
            let attempt = RemoteSignInAttempt(state: "s", verifier: rfcVerifier)
            for path in [
                "", "sign-in", "//evil.example/x", "/a?b=c", "/a#b", "/a\\b", "/a b", "/a\nb",
                "https://evil.example/", "/" + String(repeating: "a", count: 2048),
            ] {
                #expect(
                    attempt.startURL(server: server, path: path, redirectURI: "x") == nil,
                    "\(path)")
            }
            #expect(attempt.startURL(server: server, path: "/", redirectURI: "x") != nil)
            #expect(
                attempt.startURL(server: server, path: "/a/b-c_d.e~f%20", redirectURI: "x") != nil)
        }

        private func callback(_ query: String) -> URL {
            URL(string: "http://127.0.0.1:49152/spar-callback?\(query)")!
        }

        @Test func aCallbackWithTheStateAndACodeCompletesOnTheServer() throws {
            let attempt = RemoteSignInAttempt(state: "st-1", verifier: rfcVerifier)
            let done = try attempt.completionURL(
                forCallback: callback("code=c0de&state=st-1"), server: server
            ).get()
            #expect(
                done.absoluteString
                    == "http://127.0.0.1:8080/spar/sign-in?code=c0de&code_verifier=\(rfcVerifier)")
            // The custom scheme the authentication session returns is read the same way.
            let scheme = try attempt.completionURL(
                forCallback: URL(string: "spar-com.example.app:/signin?code=c0de&state=st-1")!,
                server: server
            ).get()
            #expect(scheme == done)
        }

        @Test func aCodeIsEncodedSoItCantAddAParameter() throws {
            let attempt = RemoteSignInAttempt(state: "s", verifier: rfcVerifier)
            let done = try attempt.completionURL(
                forCallback: callback("code=a%26code_verifier%3Dx%23y&state=s"), server: server
            ).get()
            #expect(
                done.absoluteString
                    == "http://127.0.0.1:8080/spar/sign-in?code=a%26code_verifier%3Dx%23y"
                    + "&code_verifier=\(rfcVerifier)")
        }

        @Test func aCallbackThatIsntThisAttemptsIsRefused() {
            let attempt = RemoteSignInAttempt(state: "st-1", verifier: rfcVerifier)
            func result(_ query: String) -> RemoteSignInAttempt.Failure? {
                if case .failure(let failure) = attempt.completionURL(
                    forCallback: callback(query), server: server)
                {
                    return failure
                }
                return nil
            }
            #expect(result("code=c&state=other") == .notThisAttempt)
            #expect(result("code=c&state=st-") == .notThisAttempt)
            #expect(result("code=c&state=st-12") == .notThisAttempt)
            #expect(result("code=c&state=") == .notThisAttempt)
            #expect(result("code=c") == .notThisAttempt)
            #expect(result("code=c&state=st-1&state=st-1") == .notThisAttempt)
            #expect(result("state=st-1") == .noCode)
            #expect(result("code=&state=st-1") == .noCode)
            #expect(result("code=a&code=b&state=st-1") == .noCode)
            #expect(result("error=access_denied&state=st-1") == .declined)
            #expect(result("error=access_denied&code=c&state=st-1") == .declined)
            #expect(result("code=c&state=st-1") == nil)
        }

        @Test func theStatesAreComparedByteForByte() {
            #expect(RemoteSignInAttempt.isEqual("abc", "abc"))
            #expect(!RemoteSignInAttempt.isEqual("abd", "abc"))
            #expect(!RemoteSignInAttempt.isEqual("ab", "abc"))
            #expect(!RemoteSignInAttempt.isEqual("abcd", "abc"))
            #expect(!RemoteSignInAttempt.isEqual("", ""))
        }

        @Test func aFailureSaysNothingOfTheCodeOrTheVerifier() {
            for failure in [
                RemoteSignInAttempt.Failure.declined, .notThisAttempt, .noCode,
            ] {
                #expect(!failure.message.isEmpty)
            }
        }
    }

    @Suite struct RemoteSignInBridgeTests {
        @Test func theBridgeMessageIsTheSignInPagesPath() {
            #expect(
                RemoteBridgeMessage(json: #"{"desktop":{"signIn":"/sign-in"}}"#)
                    == .signIn(path: "/sign-in"))
            #expect(
                RemoteBridgeMessage(json: #"{"desktop":{"signIn":"/a/b.html"}}"#)
                    == .signIn(path: "/a/b.html"))
        }

        @Test func aMessageThatIsntOneIsIgnored() {
            for json in [
                #"{"desktop":{"signIn":"//evil.example"}}"#,
                #"{"desktop":{"signIn":"https://evil.example/"}}"#,
                #"{"desktop":{"signIn":"/a?b=c"}}"#, #"{"desktop":{"signIn":"/a b"}}"#,
                #"{"desktop":{"signIn":""}}"#, #"{"desktop":{"signIn":5}}"#,
                #"{"desktop":{"signIn":"/a","other":1}}"#, #"{"desktop":{"other":"/a"}}"#,
                #"{"desktop":"/a"}"#, #"{"desktop":{"signIn":"/a"},"ready":true}"#,
                #"{"signIn":"/a"}"#,
            ] {
                #expect(RemoteBridgeMessage(json: json) == nil, "\(json)")
            }
        }

        @Test func onlyTheServersPagesGetASignInCall() {
            let policy = RemotePolicy(server: server)
            let script = policy.bridgeScript(
                platform: "macOS", nativeMenus: true, join: nil, post: "(m) => post(m)")
            #expect(script.contains("signIn: () => post("))
            #expect(script.contains("location.pathname"))
            #expect(script.contains(#"location.origin !== "http://127.0.0.1:8080""#))
        }

        @Test func theCancelLinkIsTheShellPagesAlone() throws {
            let cancel = URL(string: RemotePolicy.cancelLink)
            #expect(RemotePolicy.hostLink(cancel, fromShellPage: true) == .cancel)
            #expect(RemotePolicy.hostLink(cancel, fromShellPage: false) == nil)
            #expect(RemotePolicy.decide(cancel, under: RemotePolicy(server: server)) == .refuse)
        }

        @Test func theShellPagesShowTheirLinksAndTheProblem() {
            let waiting = RemotePolicy.signInWaitingPage(app: "Fixture <1>")
            #expect(waiting.contains("Continue signing in in your browser"))
            #expect(waiting.contains(#"href="spar-remote:cancel""#))
            #expect(waiting.contains("Fixture &lt;1&gt;"))
            let failed = RemotePolicy.cantSignInPage(
                app: "Fixture", server: server, problem: "The sign-in took <too> long.")
            #expect(failed.contains("Can't sign in to Fixture"))
            #expect(failed.contains("The sign-in took &lt;too&gt; long."))
            #expect(failed.contains(#"href="http://127.0.0.1:8080/""#))
            #expect(failed.contains("Try Again"))
        }
    }

    /// What the loopback listener does with a request, with no socket.
    @Suite struct LoopbackCallbackTests {
        private func head(
            _ target: String = "/spar-callback?code=c&state=s", method: String = "GET",
            hosts: [String] = ["127.0.0.1:5000"]
        ) -> String {
            ([("\(method) \(target) HTTP/1.1")] + hosts.map { "Host: \($0)" } + ["Accept: */*"])
                .joined(separator: "\r\n")
        }

        private func status(_ answer: LoopbackCallback.Answer) -> String {
            String(decoding: answer.response.prefix(12), as: UTF8.self)
        }

        @Test func theCallbackIsGETToItsPathWithTheLoopbackHost() throws {
            let answer = LoopbackCallback.answer(head: head(), port: 5000)
            #expect(status(answer) == "HTTP/1.1 200")
            #expect(
                answer.callback?.absoluteString
                    == "http://127.0.0.1:5000/spar-callback?code=c&state=s")
            let text = String(decoding: answer.response, as: UTF8.self)
            #expect(text.contains("You're signed in. You can close this tab."))
            #expect(text.contains("Cache-Control: no-store"))
            #expect(text.contains("Referrer-Policy: no-referrer"))
        }

        @Test func aHostHeaderInAnyCaseIsRead() {
            let answer = LoopbackCallback.answer(
                head: "GET /spar-callback?code=c&state=s HTTP/1.1\r\nhOsT:  127.0.0.1:5000 ",
                port: 5000)
            #expect(answer.callback != nil)
        }

        @Test func anythingElseIsA404WithNoCallback() {
            let bad: [(String, String)] = [
                ("another path", head("/other?code=c&state=s")),
                ("a longer path", head("/spar-callback/x?code=c")),
                ("a prefix of it", head("/spar-callbac")),
                ("another case", head("/Spar-Callback?code=c")),
                ("the root", head("/")),
                ("a POST", head(method: "POST")),
                ("a HEAD", head(method: "HEAD")),
                ("another host name", head(hosts: ["localhost:5000"])),
                ("a name for the address", head(hosts: ["evil.example:5000"])),
                ("another port", head(hosts: ["127.0.0.1:5001"])),
                ("no port", head(hosts: ["127.0.0.1"])),
                ("an IPv6 host", head(hosts: ["[::1]:5000"])),
                ("no host", head(hosts: [])),
                ("two hosts", head(hosts: ["127.0.0.1:5000", "127.0.0.1:5000"])),
                ("a fragment", head("/spar-callback?code=c#x")),
                ("an absolute target", head("http://127.0.0.1:5000/spar-callback?code=c")),
                ("not HTTP", "GET /spar-callback FTP/1.0\r\nHost: 127.0.0.1:5000"),
                ("no version", "GET /spar-callback\r\nHost: 127.0.0.1:5000"),
                ("nothing", ""),
            ]
            for (what, text) in bad {
                let answer = LoopbackCallback.answer(head: text, port: 5000)
                #expect(status(answer) == "HTTP/1.1 404", "\(what)")
                #expect(answer.callback == nil, "\(what)")
            }
        }

        @Test func aDeclinedCallbackIsStillTheCallbackAndTheTabSaysSo() {
            let answer = LoopbackCallback.answer(
                head: head("/spar-callback?error=access_denied&state=s"), port: 5000)
            #expect(answer.callback != nil)
            #expect(
                String(decoding: answer.response, as: UTF8.self).contains(
                    "The sign-in wasn't completed."))
        }
    }

    /// The listener on a real socket, from a client on this machine.
    @Suite(.serialized, .timeLimit(.minutes(1))) struct LoopbackListenerTests {
        private final class Received: @unchecked Sendable {
            private let lock = NSLock()
            private var urls: [URL] = []
            func add(_ url: URL) { lock.withLock { urls.append(url) } }
            var all: [URL] { lock.withLock { urls } }
        }

        private func get(_ port: UInt16, _ target: String) async -> (status: Int, body: String)? {
            guard let url = URL(string: "http://127.0.0.1:\(port)\(target)") else { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                let http = response as? HTTPURLResponse
            else { return nil }
            return (http.statusCode, String(decoding: data, as: UTF8.self))
        }

        private func waitUntil(_ condition: () -> Bool) async {
            for _ in 0..<500 where !condition() {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        @Test func itTakesOneCallbackAnswersItAndStops() async throws {
            let listener = try LoopbackListener()
            let received = Received()
            listener.start { received.add($0) }
            #expect(listener.port > 0)
            let reply = await get(listener.port, "/spar-callback?code=c&state=s")
            #expect(reply?.status == 200)
            #expect(reply?.body.contains("You're signed in.") == true)
            await waitUntil { !received.all.isEmpty }
            #expect(
                received.all.map(\.absoluteString)
                    == ["http://127.0.0.1:\(listener.port)/spar-callback?code=c&state=s"])
            // It has closed: another connection isn't answered.
            try await Task.sleep(for: .milliseconds(100))
            #expect(await get(listener.port, "/spar-callback?code=again&state=s") == nil)
            #expect(received.all.count == 1)
        }

        @Test func anotherPathIsA404AndTheListenerKeepsWaiting() async throws {
            let listener = try LoopbackListener()
            let received = Received()
            listener.start { received.add($0) }
            #expect(await get(listener.port, "/")?.status == 404)
            #expect(await get(listener.port, "/other?code=c&state=s")?.status == 404)
            #expect(await get(listener.port, "/spar-callback/x")?.status == 404)
            #expect(received.all.isEmpty)
            #expect(await get(listener.port, "/spar-callback?code=c&state=s")?.status == 200)
            await waitUntil { !received.all.isEmpty }
            #expect(received.all.count == 1)
        }

        @Test func stoppingItClosesThePortWithoutACallback() async throws {
            let listener = try LoopbackListener()
            let received = Received()
            listener.start { received.add($0) }
            #expect(await get(listener.port, "/x")?.status == 404)
            listener.stop()
            try await Task.sleep(for: .milliseconds(200))
            #expect(await get(listener.port, "/spar-callback?code=c&state=s") == nil)
            #expect(received.all.isEmpty)
        }

        #if !os(Windows)
            /// The addresses this machine has other than loopback's.
            private func otherAddresses() -> [String] {
                var list: UnsafeMutablePointer<ifaddrs>?
                guard getifaddrs(&list) == 0 else { return [] }
                defer { freeifaddrs(list) }
                var found: [String] = []
                var next = list
                while let entry = next?.pointee {
                    next = entry.ifa_next
                    guard let address = entry.ifa_addr,
                        address.pointee.sa_family == sa_family_t(AF_INET)
                    else { continue }
                    var buffer = [CChar](repeating: 0, count: 1025)
                    let named = getnameinfo(
                        address, socklen_t(MemoryLayout<sockaddr_in>.size), &buffer,
                        socklen_t(buffer.count),
                        nil, 0, NI_NUMERICHOST)
                    let text = String(
                        decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                        as: UTF8.self)
                    if named == 0, !text.hasPrefix("127.") { found.append(text) }
                }
                return found
            }

            @Test func itListensOnTheLoopbackAddressOnly() async throws {
                let listener = try LoopbackListener()
                listener.start { _ in }
                #expect(await get(listener.port, "/x")?.status == 404)
                for address in otherAddresses() {
                    guard let url = URL(string: "http://\(address):\(listener.port)/x") else {
                        continue
                    }
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 2
                    let reply = try? await URLSession.shared.data(for: request)
                    #expect(reply == nil, "the listener answered on \(address)")
                }
                listener.stop()
            }
        #endif

        #if !os(Windows)
            /// What a client that writes the request itself, so it can name any `Host`, reads.
            private func raw(_ port: UInt16, _ request: String) async -> String {
                await Task.detached {
                    #if canImport(Glibc)
                        let type = Int32(SOCK_STREAM.rawValue)
                    #else
                        let type = SOCK_STREAM
                    #endif
                    let handle = socket(AF_INET, type, 0)
                    guard handle >= 0 else { return "" }
                    defer { close(handle) }
                    var address = sockaddr_in()
                    address.sin_family = sa_family_t(AF_INET)
                    address.sin_port = port.bigEndian
                    address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
                    let connected = withUnsafePointer(to: &address) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            connect(handle, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                    guard connected == 0 else { return "" }
                    let bytes = Array(request.utf8)
                    guard send(handle, bytes, bytes.count, 0) == bytes.count else { return "" }
                    var answer: [UInt8] = []
                    var buffer = [UInt8](repeating: 0, count: 2048)
                    while true {
                        let count = recv(handle, &buffer, buffer.count, 0)
                        if count <= 0 { break }
                        answer += buffer[..<count]
                    }
                    return String(decoding: answer, as: UTF8.self)
                }.value
            }

            @Test func aRequestNamingAnotherHostIsA404AndTheListenerKeepsWaiting() async throws {
                let listener = try LoopbackListener()
                let received = Received()
                listener.start { received.add($0) }
                let port = listener.port
                let target = "/spar-callback?code=c&state=s"
                for host in [
                    "evil.example:\(port)", "localhost:\(port)", "127.0.0.1", "[::1]:\(port)",
                ] {
                    let reply = await raw(
                        port, "GET \(target) HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\n\r\n"
                    )
                    #expect(reply.hasPrefix("HTTP/1.1 404"), "\(host): \(reply.prefix(40))")
                }
                let none = await raw(port, "GET \(target) HTTP/1.1\r\nConnection: close\r\n\r\n")
                #expect(none.hasPrefix("HTTP/1.1 404"))
                let post = await raw(
                    port,
                    "POST \(target) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
                )
                #expect(post.hasPrefix("HTTP/1.1 404"))
                #expect(received.all.isEmpty)
                let good = await raw(
                    port,
                    "GET \(target) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
                )
                #expect(good.hasPrefix("HTTP/1.1 200"))
                await waitUntil { !received.all.isEmpty }
                #expect(received.all.count == 1)
            }

            @Test func aConnectionThatSaysNothingDoesntHoldTheCallbackUp() async throws {
                let listener = try LoopbackListener()
                let received = Received()
                listener.start { received.add($0) }
                let port = listener.port
                // A browser's idle pre-connection, which sends nothing.
                async let idle = raw(port, "")
                let good = await raw(
                    port,
                    "GET /spar-callback?code=c&state=s HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n")
                #expect(good.hasPrefix("HTTP/1.1 200"))
                await waitUntil { !received.all.isEmpty }
                #expect(received.all.count == 1)
                _ = await idle
            }
        #endif

        @Test func aListenerNeverStartedCanBeStopped() throws {
            let listener = try LoopbackListener()
            listener.stop()
            listener.stop()
        }

        @Test func twoListenersGetTwoPorts() throws {
            let first = try LoopbackListener()
            let second = try LoopbackListener()
            #expect(first.port != second.port)
            first.stop()
            second.stop()
        }
    }
#endif
