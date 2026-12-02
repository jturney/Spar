#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOCore
    import SparApp
    import Testing

    @testable import SparServer

    /// The rules a server admits clients by, and the rate a page may send at.
    @Suite struct AdmissionTests {
        private func registry(
            allowedOrigins: [String] = [], authenticate: SparServer.Authenticate? = nil
        ) -> SessionRegistry {
            SessionRegistry(
                launcher: SessionLauncher(
                    executable: URL(fileURLWithPath: "/bin/false"), arguments: []),
                configuration: .init(allowedOrigins: allowedOrigins, authenticate: authenticate),
                replayLimit: 1 << 20)
        }

        @Test func aBrowserPageIsAdmittedFromTheServersOwnOriginOrAnAllowedOne() {
            let registry = registry(allowedOrigins: ["https://app.example"])
            #expect(registry.admits(origin: "https://spar.example", host: "spar.example"))
            #expect(registry.admits(origin: "http://127.0.0.1:8080", host: "127.0.0.1:8080"))
            #expect(registry.admits(origin: "HTTPS://Spar.Example", host: "spar.example"))
            #expect(registry.admits(origin: "https://app.example", host: "spar.example"))
            #expect(!registry.admits(origin: "https://evil.example", host: "spar.example"))
            #expect(!registry.admits(origin: "http://127.0.0.1:9999", host: "127.0.0.1:8080"))
            #expect(
                !registry.admits(origin: "https://spar.example.evil.example", host: "spar.example"))
            #expect(!registry.admits(origin: "null", host: "spar.example"))
            #expect(!registry.admits(origin: "file://spar.example", host: "spar.example"))
            #expect(!registry.admits(origin: "https://spar.example", host: nil))
        }

        @Test func aClientWithoutAnOriginIsAdmittedOnlyWithAnAuthenticationHook() {
            #expect(!registry().admits(origin: nil, host: "spar.example"))
            #expect(registry(authenticate: { _ in nil }).admits(origin: nil, host: "spar.example"))
        }

        @Test func withoutAHookEveryoneIsAnonymous() async {
            let request = ServerRequest(uri: "/session", headers: [], remoteAddress: nil)
            #expect(await registry().authenticate(request) == .anonymous)
            let refusing = registry(authenticate: { _ in nil })
            #expect(await refusing.authenticate(request) == nil)
        }

        private func registry(desktopSecret: String, authenticate: SparServer.Authenticate? = nil)
            -> SessionRegistry
        {
            SessionRegistry(
                launcher: SessionLauncher(
                    executable: URL(fileURLWithPath: "/bin/false"), arguments: []),
                configuration: .init(authenticate: authenticate, desktopSecret: desktopSecret),
                replayLimit: 1 << 20)
        }

        private func request(cookie: String?) -> ServerRequest {
            ServerRequest(
                uri: "/session", headers: cookie.map { [("Cookie", $0)] } ?? [],
                remoteAddress: "127.0.0.1")
        }

        @Test func aDesktopSecretAdmitsOnlyTheClientThatPresentsIt() async {
            let secret = String(repeating: "3f", count: 32)
            let open = registry(desktopSecret: secret)
            #expect(await open.authenticate(request(cookie: nil)) == nil)
            #expect(await open.authenticate(request(cookie: "spar-desktop=")) == nil)
            #expect(
                await open.authenticate(
                    request(cookie: "spar-desktop=\(String(secret.dropLast()))"))
                    == nil)
            #expect(
                await open.authenticate(
                    request(cookie: "spar-desktop=\(String(secret.dropLast()))0")) == nil)
            #expect(await open.authenticate(request(cookie: "spar-desktop=\(secret)x")) == nil)
            #expect(await open.authenticate(request(cookie: "other=\(secret)")) == nil)
            #expect(
                await open.authenticate(request(cookie: "theme=dark; spar-desktop=\(secret)"))
                    == .anonymous)

            // With a hook, the secret comes first, and then the hook decides.
            let hooked = registry(desktopSecret: secret) { request in
                request.cookies["user"].map { ServerUser(id: $0, name: $0) }
            }
            #expect(await hooked.authenticate(request(cookie: "user=ada")) == nil)
            #expect(
                await hooked.authenticate(request(cookie: "spar-desktop=\(secret)")) == nil)
            #expect(
                await hooked.authenticate(request(cookie: "spar-desktop=\(secret); user=ada"))
                    == ServerUser(id: "ada", name: "ada"))
        }

        @Test func theSecretIsComparedByteForByteAndNeverEmpty() {
            #expect(SessionRegistry.isSecret("abc", "abc"))
            #expect(!SessionRegistry.isSecret("abd", "abc"))
            #expect(!SessionRegistry.isSecret("ab", "abc"))
            #expect(!SessionRegistry.isSecret("abcd", "abc"))
            #expect(!SessionRegistry.isSecret("", ""))
            #expect(SessionRegistry.isSecret("é", "é"))
            #expect(!SessionRegistry.isSecret("e\u{301}", "é"))
        }

        @Test func cookiesAreReadFromEveryCookieHeaderTheFirstOfANameWinning() {
            let request = ServerRequest(
                uri: "/session",
                headers: [
                    ("Host", "spar.example"),
                    ("Cookie", "theme=dark; session=abc=123 ;  empty=; broken"),
                    ("cookie", "session=second; lang=en"),
                ],
                remoteAddress: "127.0.0.1")
            #expect(
                request.cookies == [
                    "theme": "dark", "session": "abc=123", "empty": "", "lang": "en",
                ])
            #expect(request.header("HOST") == "spar.example")
            #expect(request.header("Origin") == nil)
        }

        @Test func aPageMaySendItsBurstThenAtItsRate() {
            var rate = MessageRate(perSecond: 10, burst: 3)
            let start = NIODeadline.uptimeNanoseconds(1_000_000_000)
            /// Whether each of `count` messages at `time` is allowed.
            func send(_ count: Int, at time: NIODeadline) -> [Bool] {
                (0..<count).map { _ in rate.take(at: time) }
            }
            #expect(send(4, at: start) == [true, true, true, false])
            // A tenth of a second refills one.
            #expect(send(2, at: start + .milliseconds(100)) == [true, false])
            // A long pause refills the burst, and no more.
            #expect(send(4, at: start + .seconds(60)) == [true, true, true, false])
        }

        /// A slider's renderer reports an element at most once every 16 ms (`MIN_REPORT_INTERVAL`
        /// in `Renderer/src/sliders.ts`), so a drag sends about 63 messages a second however
        /// fast the display or the pointer is. Without that, a 240 Hz display alone would send
        /// more than the default rate allows.
        @Test func aCoalescedSliderDragStaysUnderTheDefaultRate() {
            let limits = SparServer.Limits()
            let start = NIODeadline.uptimeNanoseconds(1_000_000_000)
            /// The messages of drags of `seconds`, with `sliders` of them at once, each a begin,
            /// a report every `interval` and an end; whether every one was allowed.
            func allowed(
                seconds: Int, sliders: Int, interval: Duration
            ) -> Bool {
                var rate = MessageRate(
                    perSecond: limits.messagesPerSecond, burst: limits.messageBurst)
                var times: [Duration] = []
                for _ in 0..<sliders {
                    times.append(.zero)
                    var time = interval
                    while time < .seconds(seconds) {
                        times.append(time)
                        time += interval
                    }
                    times.append(.seconds(seconds))
                }
                return times.sorted().allSatisfy { time in
                    let parts = time.components
                    let nanoseconds =
                        parts.seconds * 1_000_000_000 + parts.attoseconds / 1_000_000_000
                    return rate.take(at: start + .nanoseconds(nanoseconds))
                }
            }
            // The floor: one report every 16 ms for half a minute, and three sliders at once.
            #expect(allowed(seconds: 30, sliders: 1, interval: .milliseconds(16)))
            #expect(allowed(seconds: 30, sliders: 3, interval: .milliseconds(16)))
            // Reports at the rate of a 240 Hz display, which the floor prevents, would not be.
            #expect(!allowed(seconds: 30, sliders: 1, interval: .nanoseconds(4_166_667)))
            // And the headroom is real: the floor's rate is under a third of the limit.
            #expect(Double(limits.messagesPerSecond) > 3 * (1000.0 / 16.0))
        }

        @Test func anExtensionsFolderIsAbsolute() {
            let relative = ServerExtensions(
                folder: URL(fileURLWithPath: "../extensions", isDirectory: true), publicKey: "")
            #expect(relative.folder.path.hasPrefix("/"))
            #expect(!relative.folder.path.contains(".."))
            let current = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            #expect(
                relative.folder.path
                    == current.deletingLastPathComponent().appendingPathComponent("extensions").path
            )
        }

        @Test func aProcessesResidentMemoryCanBeRead() throws {
            let resident = try #require(ProcessMemory.resident(getpid()))
            #expect(resident > 1 << 20)
            #expect(ProcessMemory.resident(-1) == nil)
        }

        @Test func aProcessesMemoryCountsTheProcessesItStarted() throws {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/bin/sleep")
            child.arguments = ["5"]
            try child.run()
            defer { child.terminate() }
            let me = getpid()
            #expect(ProcessMemory.children(of: me).contains(child.processIdentifier))
            let own = try #require(ProcessMemory.resident(me))
            let all = try #require(ProcessMemory.residentWithDescendants(me))
            #expect(all > own)
        }
    }
#endif
