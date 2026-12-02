// Diagnostics on standard error that can't end the process when nobody reads them any more.

#if !os(WASI)
    import Foundation

    /// Standard error, for a process's own diagnostics.
    package enum StandardError {
        /// Writes `text`, or nothing when standard error is closed: an app that started this
        /// process with a pipe there and has ended. `FileHandle.write(_:)` raises an exception
        /// on Apple's platforms and traps elsewhere for a write that fails, so this uses the
        /// throwing write and drops the error. A process that may outlive its reader also
        /// ignores `SIGPIPE`, or the write ends it before it can fail.
        package static func write(_ text: String) {
            try? FileHandle.standardError.write(contentsOf: Data(text.utf8))
        }
    }
#endif
