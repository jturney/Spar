#if os(Linux)
    import Foundation
    import Testing

    /// An extension in a GTK app, end to end. It runs as a scenario in a process of its own,
    /// `SparGtkScenarios`: under the test runner the main actor runs on Dispatch's worker threads,
    /// and launching the helper can move it to another, which GTK's GL context and WebKitGTK
    /// refuse. In the scenario, as in an app, the main thread runs GTK's loop.
    @Suite(.serialized, .timeLimit(.minutes(3)))
    struct GtkExtensionTests {
        @Test func anExtensionSealedWithThePublishersKeyRendersAndTellsTheApp() async throws {
            let executable = URL(fileURLWithPath: CommandLine.arguments[0])
                .deletingLastPathComponent().appendingPathComponent("SparGtkScenarios")
            try #require(
                FileManager.default.isExecutableFile(atPath: executable.path),
                "SparGtkScenarios isn't built next to the tests: swift build")
            let process = Process()
            process.executableURL = executable
            process.arguments = ["an-extension-renders-and-tells-the-app"]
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
