#if os(Linux)
    import Foundation
    import Testing

    /// A toolbar in a GTK app's page. It runs as a scenario in a process of its own,
    /// `SparGtkScenarios`, as an app does: the main thread runs GTK's loop there.
    @Suite(.serialized, .timeLimit(.minutes(3)))
    struct GtkToolbarTests {
        @Test func aToolbarSitsBelowTheSafeAreaAndItsButtonsReachSwift() async throws {
            let executable = URL(fileURLWithPath: CommandLine.arguments[0])
                .deletingLastPathComponent().appendingPathComponent("SparGtkScenarios")
            try #require(
                FileManager.default.isExecutableFile(atPath: executable.path),
                "SparGtkScenarios isn't built next to the tests: swift build")
            let process = Process()
            process.executableURL = executable
            process.arguments = ["a-toolbar-sits-below-the-safe-area-and-its-buttons-reach-swift"]
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-gtk-scenario-\(UUID().uuidString).log")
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
