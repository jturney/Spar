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
            let registry = registry(allowedOrigins: ["https://advisors.example"])
            #expect(registry.admits(origin: "https://spar.example", host: "spar.example"))
            #expect(registry.admits(origin: "http://127.0.0.1:8080", host: "127.0.0.1:8080"))
            #expect(registry.admits(origin: "HTTPS://Spar.Example", host: "spar.example"))
            #expect(registry.admits(origin: "https://advisors.example", host: "spar.example"))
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
