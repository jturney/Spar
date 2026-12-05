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

        /// The server's sign-in page hands the sign-in to the default browser, which the scenario
        /// plays against a real loopback listener: a good callback signs the window in; another
        /// state, a declined sign-in, Cancel and a timeout don't.
        @Test func aRemoteAppSignsInThroughTheBrowser() async throws {
            try await run("a-remote-app-signs-in-through-the-browser")
        }

        /// A session that suspends its window shows the server's lock page in a frame of the
        /// window, which reaches the desktop bridge through its parent and brings the app back.
        @Test func aLockPageLoadsInAFrameOfTheRemoteWindowAndResumes() async throws {
            try await run("a-lock-page-loads-in-a-frame-of-the-remote-window-and-resumes")
        }

        @Test func theDesktopCookieGoesWithThePageAndItsWebSocket() async throws {
            try await run("the-desktop-cookie-goes-with-the-page-and-its-websocket")
        }

        @Test func aClosureAppStartsFailsTriesAgainAndRestarts() async throws {
            try await run("a-closure-app-starts-fails-tries-again-and-restarts")
        }

        /// SIGTERM runs the quit handler, after which the app exits 0; a second launch while it
        /// runs brings its window forward and starts no second server.
        @Test func sigtermRunsTheQuitHandlerAndASecondLaunchStartsNoServer() async throws {
            let first = try launchApp(quitting: "sigterm")
            defer { try? FileManager.default.removeItem(at: first.log) }
            try await waitFor("the server's closure", in: first.log, "[scenario] started")
            let second = try launchApp(quitting: "sigterm")
            defer { try? FileManager.default.removeItem(at: second.log) }
            try await waitToExit(second.process, seconds: 30)
            #expect(second.process.terminationStatus == 0)
            #expect(
                !Self.text(second.log).contains("[scenario] started"), "\(Self.text(second.log))")
            first.process.terminate()
            try await waitToExit(first.process, seconds: 30)
            let said = Self.text(first.log)
            #expect(first.process.terminationStatus == 0, "it said:\n\(said)")
            #expect(said.components(separatedBy: "[scenario] started").count == 2, "\(said)")
            #expect(
                said.components(separatedBy: "[scenario] quit handler ran").count == 2, "\(said)")
        }

        @Test func closingTheLastWindowRunsTheQuitHandler() async throws {
            try await quits("last-window")
        }

        @Test func quitRunsTheQuitHandler() async throws {
            try await quits("quit")
        }

        private func quits(_ how: String) async throws {
            let app = try launchApp(quitting: how)
            defer { try? FileManager.default.removeItem(at: app.log) }
            try await waitToExit(app.process, seconds: 60, log: app.log)
            let said = Self.text(app.log)
            #expect(app.process.terminationStatus == 0, "it said:\n\(said)")
            #expect(
                said.components(separatedBy: "[scenario] quit handler ran").count == 2, "\(said)")
        }

        private func launchApp(quitting how: String) throws -> (process: Process, log: URL) {
            let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            let process = Process()
            process.executableURL = folder.appendingPathComponent("SparGtkScenarios")
            process.arguments = ["a-remote-app-runs-its-quit-handler", how]
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-gtk-quit-\(UUID().uuidString).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            let output = try FileHandle(forWritingTo: log)
            process.standardOutput = output
            process.standardError = output
            try process.run()
            try output.close()
            return (process, log)
        }

        private static func text(_ log: URL) -> String {
            (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        }

        private func waitFor(
            _ what: String, in log: URL, _ line: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            let deadline = Date().addingTimeInterval(60)
            while Date() < deadline {
                if Self.text(log).contains(line) { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            Issue.record(
                "timed out waiting for \(what); it said:\n\(Self.text(log))",
                sourceLocation: sourceLocation)
        }

        /// Waits for the app to exit; one that doesn't is killed outright, so that no quit
        /// handler runs and passes for it.
        private func waitToExit(
            _ process: Process, seconds: Double, log: URL? = nil,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            let deadline = Date().addingTimeInterval(seconds)
            while process.isRunning, Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                // Not `waitUntilExit()`: this runs on the thread that runs GTK's loop.
                let reaped = Date().addingTimeInterval(10)
                while process.isRunning, Date() < reaped {
                    try await Task.sleep(for: .milliseconds(20))
                }
                Issue.record(
                    "the app didn't exit; it said:\n\(log.map(Self.text) ?? "")",
                    sourceLocation: sourceLocation)
            }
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
