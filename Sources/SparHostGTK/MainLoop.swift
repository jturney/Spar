// Running Swift's main actor on GTK's main loop.

#if os(Linux)
    import CGtk
    import Foundation

    // Dispatch's hooks for a run loop that isn't its own: Foundation's RunLoop drains the main
    // queue through these on Linux. The handle is an eventfd that becomes readable when work is
    // queued; the run loop reads it to reset it, then the callback runs that work.
    @_silgen_name("_dispatch_get_main_queue_handle_4CF")
    private func dispatchMainQueueHandle() -> Int32

    @_silgen_name("_dispatch_main_queue_callback_4CF")
    private func dispatchMainQueueCallback(_ message: UnsafeMutableRawPointer?)

    /// Lets GTK's main loop run the main queue, and so the main actor: Swift's main-actor work is
    /// queued on Dispatch's main queue, which nothing drains while GTK's loop owns the thread.
    package enum MainLoop {
        private nonisolated(unsafe) static var installed = false

        /// Adds a GLib source that drains the main queue whenever work is queued on it. Call
        /// once, on the main thread, before running GTK's loop.
        package static func runMainQueueInGTK() {
            guard !installed else { return }
            installed = true
            let handle = dispatchMainQueueHandle()
            g_unix_fd_add(
                handle, G_IO_IN,
                { fd, _, _ in
                    // Reset the descriptor first, as CFRunLoop does: Dispatch only writes to
                    // it, so left unread it stays readable and the source fires without end,
                    // starving the rest of GTK's loop. Work queued during the drain sets it
                    // again.
                    var count: UInt64 = 0
                    _ = read(fd, &count, MemoryLayout<UInt64>.size)
                    dispatchMainQueueCallback(nil)
                    return 1  // G_SOURCE_CONTINUE
                }, nil)
            // Anything queued before the source existed.
            dispatchMainQueueCallback(nil)
        }
    }
#endif
