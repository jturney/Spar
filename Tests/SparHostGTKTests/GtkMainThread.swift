#if os(Linux)
    import CGtk
    import Foundation
    import Testing

    /// Keeps GTK on one thread for the tests, and says so when it isn't.
    ///
    /// GTK and WebKitGTK belong to the thread that initialized them: WebKit takes that thread
    /// for its main thread, and a GL context is current on one thread only. The test runner
    /// parks its real main thread in `dispatch_main`, so the main actor's work, which the tests
    /// run on, is drained by whichever Dispatch worker is free; left alone, a test that
    /// suspends (every wait does) can resume on another worker than the one that called
    /// `gtk_init`, and GTK or WebKit then aborts, one run in several.
    ///
    /// Dispatch drains a serial queue on one thread for as long as it has work, so the keeper
    /// below always leaves some: while it runs, a suspended test comes back on the thread it
    /// left. `iterate(_:)` records which thread GTK runs on and reports any move, naming the
    /// step that was waiting, so a run that still loses the thread says where.
    @MainActor
    enum GtkMainThread {
        private static var owner: pthread_t?
        private static var last: pthread_t?
        private static var keeping = false

        /// Initializes GTK on this thread and keeps the main actor on it. Call it from the
        /// first thing a test suite does.
        static func start() {
            if owner == nil {
                owner = pthread_self()
                last = owner
            }
            reportIfMoved("starting GTK")
            gtk_init()
            guard !keeping else { return }
            keeping = true
            keep()
        }

        /// Runs a bounded number of GTK's pending events: while a page animates GTK always has
        /// another, and an unbounded loop would never get back to the caller's condition.
        static func iterate(_ step: String = "pumping GTK") {
            reportIfMoved(step)
            for _ in 0..<200 where g_main_context_iteration(nil, 0) != 0 {}
        }

        /// Keeps the main queue from going empty, a millisecond at a time.
        private static func keep() {
            usleep(1000)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { keep() }
            }
        }

        private static func reportIfMoved(_ step: String) {
            let here = pthread_self()
            guard let before = last, pthread_equal(here, before) == 0 else { return }
            last = here
            let first = owner.map(describe) ?? "no thread"
            Issue.record(
                "GTK ran on \(describe(here)) at \(step), after \(describe(before)); it was initialized on \(first)"
            )
        }

        private static func describe(_ thread: pthread_t) -> String {
            let size = 32
            var name = [CChar](repeating: 0, count: size)
            pthread_getname_np(thread, &name, size)
            let id = String(UInt(bitPattern: thread), radix: 16)
            return "thread \"\(String(cString: name))\" 0x\(id)"
        }
    }
#endif
