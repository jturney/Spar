// Running Swift's main actor on the Win32 message loop.

#if os(Windows)
    import CWebView2
    import Foundation

    // Dispatch's hooks for a run loop that isn't its own, as CoreFoundation's run loop uses them
    // on Windows: the handle is an event Dispatch signals when work is queued on the main queue,
    // and the callback runs that work.
    @_silgen_name("_dispatch_get_main_queue_handle_4CF")
    private func dispatchMainQueueHandle() -> UnsafeMutableRawPointer?

    @_silgen_name("_dispatch_main_queue_callback_4CF")
    private func dispatchMainQueueCallback(_ message: UnsafeMutableRawPointer?)

    /// The message loop of a Windows app, which also runs the main actor: Swift's main-actor work
    /// is queued on Dispatch's main queue, which nothing drains while this loop owns the thread.
    package enum MainLoop {
        /// Runs window messages and the main queue's work until the app quits, and returns its
        /// exit code. Call on the main thread.
        package static func run() -> Int32 {
            let handle = dispatchMainQueueHandle()
            // Anything queued before the loop started.
            dispatchMainQueueCallback(nil)
            while true {
                if spar_win_wait(handle, 0xFFFF_FFFF) == 0 {
                    dispatchMainQueueCallback(nil)
                }
                var code: Int32 = 0
                if spar_win_pump(&code) != 0 {
                    return code
                }
            }
        }

        /// Waits up to `limit` for a window message or main-queue work, then handles what's
        /// waiting, once; for a loop nested in a window message, such as the user's session
        /// ending. Returns the exit code if the app was asked to quit.
        package static func pumpOnce(waitingAtMost limit: Duration) -> Int32? {
            let (seconds, attoseconds) = limit.components
            let milliseconds = UInt32(
                clamping: seconds * 1000 + attoseconds / 1_000_000_000_000_000)
            if spar_win_wait(dispatchMainQueueHandle(), milliseconds) == 0 {
                dispatchMainQueueCallback(nil)
            }
            var code: Int32 = 0
            return spar_win_pump(&code) != 0 ? code : nil
        }

        /// Handles the window messages waiting on this thread, without waiting for more; for
        /// tests, whose runner drains the main queue itself while they await.
        package static func pumpMessages() {
            var code: Int32 = 0
            _ = spar_win_pump(&code)
        }
    }
#endif
