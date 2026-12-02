#if os(macOS)
    import Foundation
    import Testing

    /// SIGTERM and SIGINT against a real app, through AppKit's own `terminate:`, which the
    /// in-process signal test replaces. The app is `SparQuitFixture`, built beside the tests, in
    /// a process of its own: the nested loop that `terminate:` runs while a quit is pending
    /// must be able to run the main queue, which only a real run loop shows.
    @Suite(.serialized, .timeLimit(.minutes(2)))
    struct RemoteQuitSignalTests {
        @Test func sigtermRunsTheQuitHandlerAndTheAppExits() async throws {
            let app = try launch("quick")
            defer { app.cleanUp() }
            try await app.waitFor("[fixture] ready")
            kill(app.process.processIdentifier, SIGTERM)
            try await app.waitToExit(seconds: 10)
            #expect(app.exitStatus == 0)
            #expect(app.text.contains("[fixture] onQuit"))
            #expect(app.text.contains("[fixture] finished"))
        }

        @Test func aSecondSigtermEndsTheAppWhileTheQuitHandlerIsStillRunning() async throws {
            let app = try launch("blocking")
            defer { app.cleanUp() }
            try await app.waitFor("[fixture] ready")
            kill(app.process.processIdentifier, SIGTERM)
            // The handler runs, so the main queue is serving the quit.
            try await app.waitFor("[fixture] onQuit")
            kill(app.process.processIdentifier, SIGTERM)
            try await app.waitToExit(seconds: 5)
            #expect(app.exitStatus == 128 + SIGTERM)
            #expect(!app.text.contains("[fixture] finished"))
        }

        /// Finds the folder the tests were built in.
        private final class Anchor {}

        private final class App {
            let process = Process()
            let log: URL

            init(log: URL) { self.log = log }

            var text: String { (try? String(contentsOf: log, encoding: .utf8)) ?? "" }

            func waitFor(_ line: String) async throws {
                let deadline = Date().addingTimeInterval(30)
                while Date() < deadline {
                    if text.contains(line) { return }
                    try await Task.sleep(for: .milliseconds(25))
                }
                Issue.record("timed out waiting for \(line); it said:\n\(text)")
            }

            func waitToExit(seconds: Double) async throws {
                let deadline = Date().addingTimeInterval(seconds)
                while process.isRunning, Date() < deadline {
                    try await Task.sleep(for: .milliseconds(25))
                }
                #expect(!process.isRunning, "the app is still running; it said:\n\(text)")
            }

            /// The status it exited with, or `nil` while it runs.
            var exitStatus: Int32? { process.isRunning ? nil : process.terminationStatus }

            func cleanUp() {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                try? FileManager.default.removeItem(at: log)
            }
        }

        private func launch(_ mode: String) throws -> App {
            let folder = Bundle(for: Anchor.self).bundleURL.deletingLastPathComponent()
            let executable = folder.appendingPathComponent("SparQuitFixture")
            try #require(
                FileManager.default.isExecutableFile(atPath: executable.path),
                "SparQuitFixture isn't built next to the tests: swift build")
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-quit-\(UUID().uuidString).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            let app = App(log: log)
            app.process.executableURL = executable
            app.process.arguments = [mode]
            let output = try FileHandle(forWritingTo: log)
            app.process.standardOutput = output
            app.process.standardError = output
            try app.process.run()
            try output.close()
            return app
        }
    }
#endif
