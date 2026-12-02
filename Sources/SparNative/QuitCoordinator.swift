// How a desktop app quits, the same on every host: its pages are told they're leaving, then the
// app's quit handlers run against their deadlines, then the host ends (docs/desktop.md, "Quit").

#if !os(WASI)
    import Foundation

    #if os(Windows)
        import WinSDK
    #endif

    /// Code the app runs when it quits, and how long it may take.
    package struct QuitHandler {
        /// How long the app waits for it.
        package let timeout: Duration
        /// What it does.
        package let action: @MainActor () async -> Void

        package init(timeout: Duration, action: @escaping @MainActor () async -> Void) {
            self.timeout = timeout
            self.action = action
        }
    }

    /// Runs a desktop app's quit, once, in the same order on every host.
    ///
    /// 1. A quit is requested: the Quit or Exit command, the last window closing, a signal, the
    ///    session ending. A request while one is running is ignored, except a second SIGTERM or
    ///    SIGINT, which ends the process at once.
    /// 2. The pages are told they're leaving (`leave`, which the host bounds), so their sessions
    ///    end cleanly before anything the app started is stopped.
    /// 3. Every handler runs, concurrently, on the main actor, each against its own timeout; one
    ///    still running then is cancelled and abandoned.
    /// 4. The host ends (`quit`).
    ///
    /// A quit that stalls, whether a page or handler blocks the main actor or the host never
    /// reaches the handlers, stops the timeouts from running, so a watchdog on another thread,
    /// armed when the quit starts, ends the process once the pages' leave cap, the longest
    /// timeout and a second of grace have passed, saying so.
    @MainActor
    package final class QuitCoordinator {
        /// How long after the longest timeout the watchdog ends the process.
        package static let watchdogGrace: Duration = .seconds(1)
        /// How long the hosts wait for the pages to say they've left.
        package static let leaveCap: Duration = .seconds(1)

        package let handlers: [QuitHandler]
        /// Tells every page it's leaving, then runs its argument.
        private let leave: @MainActor (@escaping @MainActor () -> Void) -> Void
        /// Ends the app, once the handlers have finished.
        package var quit: @MainActor () -> Void
        /// Ends the process when a handler blocked past the watchdog: it reports why and exits.
        /// Tests replace it.
        package var overran: @Sendable () -> Void = {
            FileHandle.standardError.write(
                Data("[Spar] warning: onQuit overran its deadline\n".utf8))
            QuitCoordinator.exitNow(0)
        }
        /// Ends the process at once, with an exit status, as a second signal asks. Tests replace
        /// it.
        package var exitNow: @Sendable (Int32) -> Void = { QuitCoordinator.exitNow($0) }

        /// Whether a quit has started.
        package private(set) var isQuitting = false
        /// Whether the sequence has reached its end and asked the host to quit.
        package private(set) var hasFinished = false
        private var watchdog: Watchdog?

        package init(
            handlers: [QuitHandler],
            leave: @escaping @MainActor (@escaping @MainActor () -> Void) -> Void,
            quit: @escaping @MainActor () -> Void
        ) {
            self.handlers = handlers
            self.leave = leave
            self.quit = quit
        }

        /// The longest a quit's handlers may take; zero without any.
        package var longestTimeout: Duration {
            handlers.map(\.timeout).max() ?? .zero
        }

        /// When the watchdog ends the process, counted from the start of the quit: the pages'
        /// leave cap, the longest handler timeout and the grace.
        package var watchdogDeadline: Duration {
            Self.leaveCap + longestTimeout + Self.watchdogGrace
        }

        /// Starts the quit, unless one is running.
        package func requestQuit() {
            guard !isQuitting else { return }
            isQuitting = true
            // Armed now, not when the handlers start, so a quit that never gets that far ends
            // too.
            watchdog = Watchdog(after: watchdogDeadline, fire: overran)
            leave { [self] in
                Task { @MainActor in
                    await runHandlers()
                    finish()
                }
            }
        }

        /// A SIGTERM or SIGINT: the first starts the quit through `start`, which is
        /// ``requestQuit()`` unless the host has its own way in; a second, while the quit runs,
        /// ends the process at once, since someone asking twice means it.
        package func signalled(_ number: Int32, start: (@MainActor () -> Void)? = nil) {
            guard !isQuitting else {
                exitNow(128 + number)
                return
            }
            if let start {
                start()
            } else {
                requestQuit()
            }
        }

        private func runHandlers() async {
            guard !handlers.isEmpty else { return }
            // Each starts before any is awaited, so they run together.
            let runs = handlers.map { handler in Task { @MainActor in await Self.run(handler) } }
            for run in runs {
                await run.value
            }
        }

        /// Runs a handler until it finishes or its timeout passes, whichever is first; then it's
        /// cancelled and no longer waited for.
        private static func run(_ handler: QuitHandler) async {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let once = Once(done)
                let work = Task { @MainActor in
                    await handler.action()
                    once.resume()
                }
                Task { @MainActor in
                    try? await Task.sleep(for: handler.timeout)
                    work.cancel()
                    once.resume()
                }
            }
        }

        private func finish() {
            watchdog?.disarm()
            watchdog = nil
            hasFinished = true
            quit()
        }

        /// Ends the process now, without running anything else.
        package nonisolated static func exitNow(_ status: Int32) {
            #if os(Windows)
                ExitProcess(UInt32(bitPattern: status))
            #else
                _exit(status)
            #endif
        }
    }

    /// A continuation resumed by whichever of two tasks gets there first.
    @MainActor
    private final class Once {
        private var continuation: CheckedContinuation<Void, Never>?

        init(_ continuation: CheckedContinuation<Void, Never>) {
            self.continuation = continuation
        }

        func resume() {
            continuation?.resume()
            continuation = nil
        }
    }

    /// Runs `fire` on another thread after a delay, unless disarmed first: it works while the
    /// main thread is blocked.
    private final class Watchdog: @unchecked Sendable {
        private let lock = NSLock()
        private var isArmed = true

        init(after delay: Duration, fire: @escaping @Sendable () -> Void) {
            let (seconds, attoseconds) = delay.components
            let nanoseconds = Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000)
            DispatchQueue.global().asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) {
                [self] in
                if takeArmed() { fire() }
            }
        }

        func disarm() {
            _ = takeArmed()
        }

        /// Whether it was armed, disarming it.
        private func takeArmed() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let was = isArmed
            isArmed = false
            return was
        }
    }
#endif
