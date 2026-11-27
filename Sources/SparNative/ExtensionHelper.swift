// The helper process an extension runs as on the desktop: its own Spar runtime, one per extension,
// serving every instance the host's page opens.

#if !os(WASI)
    import Foundation
    import SparRuntime

    /// Runs an extension as a helper process for the desktop host.
    ///
    /// The host launches the helper the first time a slot for the extension appears. The helper
    /// says what it is on standard output, then serves each instance's messages from standard
    /// input with frames on standard output, as ``HelperRecord``s. Reports go to standard error.
    /// It exits when its standard input closes.
    @MainActor
    public enum ExtensionHelper {
        private static var sessions: ExtensionSessions?

        /// Starts the extension and serves its instances until the host goes away.
        public static func run(_ extension: any Extension.Type) -> Never {
            // A write to a host that has gone must fail, not kill the helper; Windows has no
            // SIGPIPE, and the write fails on its own there.
            #if !os(Windows)
                signal(SIGPIPE, SIG_IGN)
            #endif
            let output = FileHandle.standardOutput
            let sessions = ExtensionSessions(
                `extension`,
                send: { instance, bytes in
                    write(.frame(instance: instance, bytes: bytes), to: output)
                },
                report: { level, message in
                    let label =
                        switch level {
                        case .debug: "debug"
                        case .warning: "warning"
                        case .error: "error"
                        }
                    FileHandle.standardError.write(Data("[Spar] \(label): \(message)\n".utf8))
                })
            self.sessions = sessions
            write(.info(sessions.info.json), to: output)

            // Records are read off the main thread and handled on it, in order. The handler is
            // `@Sendable` so it doesn't take on the main actor: the file handle calls it on a
            // queue of its own.
            let input = FileHandle.standardInput
            nonisolated(unsafe) var reader = HelperRecordReader()
            input.readabilityHandler = { @Sendable handle in
                let data = handle.availableData
                if data.isEmpty {
                    exit(0)
                }
                let records: [HelperRecord]
                do {
                    records = try reader.append(data)
                } catch {
                    FileHandle.standardError.write(
                        Data(
                            "[Spar] error: the host sent a record that isn't valid: \(error)\n".utf8
                        ))
                    exit(1)
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        for case .message(let instance, let text) in records {
                            sessions.receive(text, instance: instance)
                        }
                    }
                }
            }
            // The main run loop, not `dispatchMain()`: after that, the main thread exits and the
            // main queue's blocks run on other threads, where the main actor can't run.
            while true {
                RunLoop.main.run()
            }
        }

        /// Writes a record to the host; if the host has gone, the helper has nothing left to do.
        private static func write(_ record: HelperRecord, to output: FileHandle) {
            do {
                try output.write(contentsOf: record.encoded)
            } catch {
                exit(0)
            }
        }
    }
#endif
