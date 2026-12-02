#if !os(WASI)
    import Foundation
    import Testing

    @testable import SparNative

    /// Where a remote shell's server is: fixed, or what a closure returns, with a new secret each
    /// time.
    @MainActor
    @Suite struct RemoteLaunchTests {
        private struct NoServer: LocalizedError {
            var errorDescription: String? { "no server address is set" }
        }

        /// Waits until `check` holds, or fails.
        private func wait(
            for what: String, sourceLocation: SourceLocation = #_sourceLocation,
            _ check: () -> Bool
        ) async throws {
            for _ in 0..<1000 {
                if check() { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        @Test func aFixedServerIsReadyFromTheStart() {
            let url = URL(string: "https://stations.example/")!
            let launch = RemoteLaunch(.fixed(url), allowedOrigins: ["https://login.example"])
            #expect(launch.state == .ready(url))
            #expect(launch.policy?.server == url)
            #expect(launch.policy?.allowedOrigins == ["https://login.example"])
            #expect(launch.cookie == nil)
            var seen: [RemoteLaunch.State] = []
            launch.observe { seen.append($0) }
            launch.start()
            #expect(seen == [.ready(url)])
        }

        @Test func aClosureStartsTheServerWithANewSecretEachTime() async throws {
            var secrets: [String] = []
            let launch = RemoteLaunch(
                .closure { secret in
                    secrets.append(secret)
                    return URL(string: "http://127.0.0.1:\(5000 + secrets.count)/")!
                })
            var seen: [RemoteLaunch.State] = []
            launch.observe { seen.append($0) }
            #expect(launch.state == .starting)
            #expect(launch.policy == nil)
            launch.start()
            #expect(seen == [.starting])
            try await wait(for: "the server") { launch.state != .starting }
            let first = URL(string: "http://127.0.0.1:5001/")!
            #expect(seen == [.starting, .ready(first)])
            #expect(launch.policy?.server == first)
            #expect(launch.cookie == DesktopCookie(secret: secrets[0], for: first))
            #expect(secrets[0].count == 64)
            #expect(secrets[0].allSatisfy { "0123456789abcdef".contains($0) })

            launch.start()
            #expect(launch.policy == nil, "the old server's policy goes while starting again")
            try await wait(for: "the second server") { launch.state != .starting }
            #expect(secrets.count == 2)
            #expect(secrets[0] != secrets[1])
            #expect(launch.state == .ready(URL(string: "http://127.0.0.1:5002/")!))
            #expect(launch.cookie?.value == secrets[1])
        }

        @Test func aClosureThatThrowsFailsWithItsReason() async throws {
            var attempts = 0
            let launch = RemoteLaunch(
                .closure { _ in
                    attempts += 1
                    if attempts == 1 { throw NoServer() }
                    return URL(string: "https://library.example/")!
                })
            launch.start()
            try await wait(for: "the failure") { launch.state != .starting }
            #expect(launch.state == .failed("no server address is set"))
            #expect(launch.policy == nil)
            launch.start()
            try await wait(for: "the server") { launch.state != .starting }
            #expect(launch.state == .ready(URL(string: "https://library.example/")!))
            // Not on this machine, so no cookie carries the secret there.
            #expect(launch.cookie == nil)
        }

        @Test func aSlowerEarlierRunIsIgnored() async throws {
            var runs = 0
            let launch = RemoteLaunch(
                .closure { _ in
                    runs += 1
                    let run = runs
                    if run == 1 { try await Task.sleep(for: .milliseconds(300)) }
                    return URL(string: "http://127.0.0.1:\(6000 + run)/")!
                })
            var seen: [RemoteLaunch.State] = []
            launch.observe { seen.append($0) }
            launch.start()
            launch.start()
            try await wait(for: "the later run") { seen.count == 3 }
            // The earlier run returns afterwards, and changes nothing.
            try await Task.sleep(for: .milliseconds(600))
            #expect(seen == [.starting, .starting, .ready(URL(string: "http://127.0.0.1:6002/")!)])
        }

        @Test func secretsAre256BitsInHexadecimal() {
            let secrets = (0..<50).map { _ in RemoteLaunch.newSecret() }
            #expect(Set(secrets).count == 50)
            for secret in secrets {
                #expect(secret.count == 64)
                #expect(secret.allSatisfy { "0123456789abcdef".contains($0) })
            }
        }
    }
#endif
