#if !os(WASI)
    import Foundation
    import Testing

    @testable import SparNative

    /// How a desktop app quits: pages first, then the handlers against their deadlines, then the
    /// host, once.
    ///
    /// Other suites share the main actor and may keep it busy for seconds, as on a loaded CI
    /// runner, so these give the quit generous timeouts and check order rather than speed, except
    /// where the timing is the point.
    @MainActor
    @Suite(.serialized) struct QuitCoordinatorTests {
        /// What a quit did, in order.
        @MainActor
        final class Journal {
            var entries: [String] = []
        }

        /// Waits until `check` holds, or fails.
        private func wait(
            for what: String, seconds: Double = 60,
            sourceLocation: SourceLocation = #_sourceLocation,
            _ check: () -> Bool
        ) async throws {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if check() { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        /// A quit whose steps go in `journal`; its watchdog and its exit are recorded, never
        /// carried out.
        private func coordinator(
            _ journal: Journal, handlers: [QuitHandler], watchdog: Locked<Int> = Locked(0)
        ) -> QuitCoordinator {
            let coordinator = QuitCoordinator(
                handlers: handlers,
                leave: { done in
                    journal.entries.append("leave")
                    done()
                },
                quit: { journal.entries.append("quit") })
            coordinator.overran = { watchdog.withLock { $0 += 1 } }
            coordinator.exitNow = { status in Issue.record("exited with \(status)") }
            return coordinator
        }

        @Test func pagesLeaveThenEveryHandlerRunsThenTheAppQuitsOnce() async throws {
            let journal = Journal()
            let coordinator = coordinator(
                journal,
                handlers: [
                    QuitHandler(timeout: .seconds(60)) {
                        journal.entries.append("first started")
                        try? await Task.sleep(for: .milliseconds(100))
                        journal.entries.append("first ended")
                    },
                    QuitHandler(timeout: .seconds(60)) {
                        journal.entries.append("second started")
                        try? await Task.sleep(for: .milliseconds(50))
                        journal.entries.append("second ended")
                    },
                ])
            coordinator.requestQuit()
            // A second request while the quit runs changes nothing.
            coordinator.requestQuit()
            try await wait(for: "the quit") { coordinator.hasFinished }
            #expect(journal.entries.first == "leave")
            #expect(journal.entries.last == "quit")
            #expect(journal.entries.filter { $0 == "leave" }.count == 1)
            #expect(journal.entries.filter { $0 == "quit" }.count == 1)
            // They ran together: both started before either ended.
            let middle = Array(journal.entries.dropFirst().dropLast())
            #expect(
                Set(middle.prefix(2)) == ["first started", "second started"], "\(journal.entries)")
            #expect(Set(middle.suffix(2)) == ["first ended", "second ended"], "\(journal.entries)")
        }

        @Test func aHandlerPastItsDeadlineIsCancelledAndTheQuitGoesOn() async throws {
            let journal = Journal()
            let coordinator = coordinator(
                journal,
                handlers: [
                    QuitHandler(timeout: .milliseconds(100)) {
                        do {
                            try await Task.sleep(for: .seconds(600))
                            journal.entries.append("slept")
                        } catch {
                            journal.entries.append("cancelled")
                        }
                    }
                ])
            coordinator.requestQuit()
            try await wait(for: "the quit") { coordinator.hasFinished }
            try await wait(for: "the handler's cancellation") {
                journal.entries.contains("cancelled")
            }
            #expect(Array(journal.entries.prefix(1)) == ["leave"])
            #expect(
                Set(journal.entries.dropFirst()) == ["quit", "cancelled"], "\(journal.entries)")
        }

        @Test func withoutHandlersTheAppQuitsOnceThePagesHaveLeft() async throws {
            let journal = Journal()
            let coordinator = coordinator(journal, handlers: [])
            #expect(coordinator.longestTimeout == .zero)
            coordinator.requestQuit()
            try await wait(for: "the quit") { coordinator.hasFinished }
            #expect(journal.entries == ["leave", "quit"])
        }

        @Test func aHandlerThatBlocksTheMainActorMeetsTheWatchdog() async throws {
            let journal = Journal()
            let blockEnded = Locked<ContinuousClock.Instant?>(nil)
            let coordinator = coordinator(
                journal,
                handlers: [
                    QuitHandler(timeout: .milliseconds(100)) {
                        // Blocks the main actor, so no timeout can run on it.
                        block(seconds: 3)
                        blockEnded.withLock { $0 = .now }
                    }
                ])
            let armed = Locked<ContinuousClock.Instant?>(nil)
            let fired = Locked<ContinuousClock.Instant?>(nil)
            coordinator.overran = { fired.withLock { $0 = .now } }
            coordinator.requestQuit()
            // The watchdog is armed as the handlers start.
            armed.withLock { $0 = .now }
            try await wait(for: "the quit") { coordinator.hasFinished }
            // It fired on another thread while the handler still blocked the main actor, a
            // second after the timeout.
            let when = try #require(fired.withLock { $0 })
            let ended = try #require(blockEnded.withLock { $0 })
            #expect(when < ended)
            let start = try #require(armed.withLock { $0 })
            #expect(when - start >= .milliseconds(1000))
        }

        @Test func theWatchdogIsDisarmedWhenTheHandlersFinishInTime() async throws {
            let journal = Journal()
            let watchdog = Locked(0)
            let coordinator = coordinator(
                journal, handlers: [QuitHandler(timeout: .seconds(1)) {}], watchdog: watchdog)
            coordinator.requestQuit()
            try await wait(for: "the quit") { coordinator.hasFinished }
            // Past when it would have fired.
            try await Task.sleep(for: .milliseconds(2300))
            #expect(watchdog.withLock { $0 } == 0)
        }

        @Test func aQuitThatNeverReachesTheHandlersMeetsTheWatchdog() async throws {
            let fired = Locked<ContinuousClock.Instant?>(nil)
            // The pages never finish leaving, as when the main queue is stuck behind a callout.
            let coordinator = QuitCoordinator(
                handlers: [QuitHandler(timeout: .milliseconds(500)) {}],
                leave: { _ in }, quit: { Issue.record("quit") })
            coordinator.overran = { fired.withLock { $0 = .now } }
            #expect(
                coordinator.watchdogDeadline
                    == QuitCoordinator.leaveCap + .milliseconds(500) + QuitCoordinator.watchdogGrace
            )
            let start = ContinuousClock.now
            coordinator.requestQuit()
            try await wait(for: "the watchdog", seconds: 6) { fired.withLock { $0 } != nil }
            let when = try #require(fired.withLock { $0 })
            #expect(when - start >= coordinator.watchdogDeadline)
        }

        @Test func aSecondSignalWhileQuittingEndsTheProcessAtOnce() async throws {
            let journal = Journal()
            let coordinator = coordinator(
                journal,
                handlers: [
                    QuitHandler(timeout: .seconds(60)) {
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                ])
            let exited = Locked<[Int32]>([])
            coordinator.exitNow = { status in exited.withLock { $0.append(status) } }
            var started = 0
            coordinator.signalled(15) {
                started += 1
                coordinator.requestQuit()
            }
            #expect(started == 1)
            #expect(exited.withLock { $0 }.isEmpty)
            coordinator.signalled(2)
            #expect(exited.withLock { $0 } == [130])
            try await wait(for: "the quit") { coordinator.hasFinished }
        }
    }

    /// A value other threads may read and write, under a lock.
    final class Locked<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value

        init(_ value: Value) {
            self.value = value
        }

        func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
            lock.lock()
            defer { lock.unlock() }
            return body(&value)
        }
    }

    /// Blocks the calling thread, as a handler that does blocking work on the main actor does.
    func block(seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }
#endif
