#if os(Linux)
    import Foundation
    import Testing

    /// A desktop app whose page comes from a Spar server, on GTK. It runs as a scenario in a
    /// process of its own, `SparGtkScenarios`, as an app does, against the fixture server built
    /// beside it.
    @Suite(.serialized, .timeLimit(.minutes(3)))
    struct GtkRemoteTests {
        @Test func aRemoteAppShowsTheServersApp() async throws {
            try await run("a-remote-app-shows-the-servers-app")
        }

        @Test func aRemoteAppDrawsTheSessionsMenusAndOpensItsWindows() async throws {
            try await run("a-remote-app-draws-the-sessions-menus-and-windows")
        }

        @Test func theDesktopCookieGoesWithThePageAndItsWebSocket() async throws {
            try await run("the-desktop-cookie-goes-with-the-page-and-its-websocket")
        }

        private func run(_ scenario: String) async throws {
            let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            for product in ["SparGtkScenarios", "ServerFixture"] {
                try #require(
                    FileManager.default.isExecutableFile(
                        atPath: folder.appendingPathComponent(product).path),
                    "\(product) isn't built next to the tests: swift build")
            }
            let process = Process()
            process.executableURL = folder.appendingPathComponent("SparGtkScenarios")
            process.arguments = [scenario]
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-gtk-remote-\(UUID().uuidString).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            let output = try FileHandle(forWritingTo: log)
            process.standardOutput = output
            process.standardError = output
            try process.run()
            try output.close()
            defer { try? FileManager.default.removeItem(at: log) }
            let deadline = Date().addingTimeInterval(150)
            while process.isRunning, Date() < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
            let timedOut = process.isRunning
            if timedOut {
                process.terminate()
            }
            let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            #expect(!timedOut, "the scenario hung; it said:\n\(text)")
            #expect(
                timedOut || process.terminationStatus == 0,
                "the scenario failed; it said:\n\(text)")
        }
    }
#endif
