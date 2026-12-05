#if os(Linux)
    import CGtk
    import Foundation
    import Testing

    /// The process's real main thread, which is the one GTK runs on, and a check that every test
    /// that touches GTK is on it.
    ///
    /// GTK and WebKitGTK belong to the thread that initialized them: WebKit takes that thread for
    /// its main thread, and a GL context is current on one thread only. `main.swift` initializes
    /// GTK on the process's real main thread and runs GTK's loop there, with the main queue
    /// drained from it as in an app, so the main actor, which the tests run on, is always that
    /// thread. The check below is what makes a regression loud: GTK running on any other
    /// thread records an issue naming the thread and the step.
    @MainActor
    enum GtkMainThread {
        private static var owner: pthread_t?
        private static var ownerName = "no thread"

        /// Initializes GTK on this thread, which becomes the one every GTK call must be on.
        /// Called once, first thing in `main.swift`.
        static func claim() {
            owner = pthread_self()
            ownerName = describeCurrent()
            gtk_init()
        }

        /// Checks that a test suite is starting on the GTK thread. Call it from the first thing
        /// a suite does.
        static func start() {
            check("starting GTK")
        }

        /// Runs a bounded number of GTK's pending events: while a page animates GTK always has
        /// another, and an unbounded loop would never get back to the caller's condition.
        static func iterate(_ step: String = "pumping GTK") {
            check(step)
            for _ in 0..<200 where g_main_context_iteration(nil, 0) != 0 {}
        }

        private static func check(_ step: String) {
            guard let owner else {
                Issue.record("GTK was used at \(step) before the runner claimed its thread")
                return
            }
            guard pthread_equal(pthread_self(), owner) == 0 else { return }
            Issue.record(
                "GTK ran on \(describeCurrent()) at \(step); it was initialized on \(ownerName)")
        }

        /// The calling thread's name, from `/proc`, and its handle.
        private static func describeCurrent() -> String {
            let name =
                (try? String(contentsOfFile: "/proc/thread-self/comm", encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "?"
            return "thread \"\(name)\" 0x\(String(UInt(pthread_self()), radix: 16))"
        }
    }
#endif
