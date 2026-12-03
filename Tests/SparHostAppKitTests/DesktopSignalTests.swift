#if os(macOS)
    import Foundation
    import SparCore
    import Testing

    @testable import SparHostAppKit
    @testable import SparNative

    @MainActor
    private final class Journal {
        var entries: [String] = []
    }

    private struct Quitting: Scene {
        let journal: Journal

        var body: some Scene {
            WindowGroup("Main", id: "spar-test-signal-main") { Text("main") }
                .onQuit {
                    self.journal.entries.append("handler start")
                    try? await Task.sleep(for: .milliseconds(100))
                    self.journal.entries.append("handler end")
                }
        }
    }

    /// These send real signals to the test process, whose dispositions are shared by every
    /// suite running beside them, so they run in `RemoteApplicationTests`' serialized suite
    /// with the other test that does.
    extension RemoteApplicationTests {
        @Test func anOrdinaryAppQuitsOnSigtermAsQuitDoesAndRunsItsHandlers() async throws {
            let journal = Journal()
            let app = DesktopApplication(
                name: "Test", showsWindows: false, scene: Quitting(journal: journal))
            app.replyToTerminate = { journal.entries.append("reply \($0)") }
            app.terminate = {
                journal.entries.append("terminate")
                _ = app.delegate.applicationShouldTerminate(.shared)
            }
            app.handleSignals()
            defer { app.stopHandlingSignals() }
            kill(getpid(), SIGTERM)
            for _ in 0..<500 where !journal.entries.contains("reply true") {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(
                journal.entries == ["terminate", "handler start", "handler end", "reply true"])
        }

        /// The app ignores SIGTERM and SIGINT while it handles them itself, and an ignored
        /// disposition is inherited across `exec`, so a child started afterwards must not get it.
        @Test func aChildStartedAfterTheAppHandlesSignalsStillDiesOnSigterm() async throws {
            let journal = Journal()
            let app = DesktopApplication(
                name: "Test", showsWindows: false, scene: Quitting(journal: journal))
            app.handleSignals()
            defer { app.stopHandlingSignals() }
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/bin/sleep")
            child.arguments = ["30"]
            try child.run()
            defer { if child.isRunning { kill(child.processIdentifier, SIGKILL) } }
            try await Task.sleep(for: .milliseconds(200))
            child.terminate()
            for _ in 0..<300 where child.isRunning {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(!child.isRunning, "the child ignored SIGTERM")
            #expect(child.terminationReason == .uncaughtSignal)
        }
    }
#endif
