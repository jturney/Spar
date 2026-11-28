// A client's session: the app's runtime for each of the client's windows, in a process of its
// own that the supervisor started.

#if !os(WASI) && !os(Windows)
    import Foundation
    import SparNative
    import SparRuntime
    import SparApp

    #if DEBUG
        import SparDevTools
    #endif

    /// Runs one client's session, talking to the supervisor over standard input and output.
    ///
    /// Each record names a window: a message from that window's page, or, going back, a frame
    /// for it. The first message from a window, its `hello`, starts its runtime. Reports go to
    /// standard error, which the supervisor shares. The session ends when its standard input
    /// closes.
    @MainActor
    enum SessionProcess {
        private static var connections: [String: RendererConnection] = [:]
        /// Makes a window's connection; set once the app is known.
        private static var makeConnection: ((String) -> RendererConnection)?

        static func run<Application: App>(_ app: Application.Type, session: String) -> Never {
            // A write to a supervisor that has gone must fail, not kill the session.
            signal(SIGPIPE, SIG_IGN)
            // Records go out on what was standard output; anything the app prints goes to
            // standard error, so it can't corrupt them.
            let records = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
            dup2(STDERR_FILENO, STDOUT_FILENO)

            #if DEBUG
                DevTools.enable()
            #endif
            guard
                let session = try? JSONDecoder().decode(
                    ServerSession.self, from: Data(session.utf8))
            else {
                FileHandle.standardError.write(
                    Data("[Spar] error: the server started a session it didn't describe\n".utf8))
                exit(1)
            }
            ServerSession.current = session
            ServerSession.endSessionsOf = { user in
                write(.info(EndSessions(endSessionsOf: user).json), to: records)
            }
            guard let makeRoot = Application.browserRoot() else { exit(1) }

            makeConnection = { window in
                RendererConnection(
                    plugins: Application.plugins,
                    send: { bytes in write(.frame(instance: window, bytes: bytes), to: records) },
                    report: report,
                    mount: { runtime in mount(makeRoot(runtime), in: runtime, session: session) })
            }

            // Records are read off the main thread and handled on it, in order, as an
            // extension's helper does.
            nonisolated(unsafe) var reader = HelperRecordReader()
            FileHandle.standardInput.readabilityHandler = { @Sendable handle in
                let data = handle.availableData
                if data.isEmpty {
                    exit(0)
                }
                let received: [HelperRecord]
                do {
                    received = try reader.append(data)
                } catch {
                    FileHandle.standardError.write(
                        Data(
                            "[Spar] error: the server sent a record that isn't valid: \(error)\n"
                                .utf8))
                    exit(1)
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        for case .message(let window, let text) in received {
                            connection(for: window)?.receive(text)
                        }
                    }
                }
            }
            // The main run loop, not `dispatchMain()`, so the main actor keeps the main thread.
            while true {
                RunLoop.main.run()
            }
        }

        /// A window's connection, made when its first message arrives.
        private static func connection(for window: String) -> RendererConnection? {
            if let connection = connections[window] { return connection }
            let connection = makeConnection?(window)
            connections[window] = connection
            return connection
        }

        /// Mounts a root of any type, with the session in its environment.
        private static func mount(_ root: any View, in runtime: Runtime, session: ServerSession) {
            func mount<Root: View>(_ root: Root) {
                runtime.mount(root.environment(\.serverSession, session))
            }
            mount(root)
        }

        /// Writes a record to the supervisor; if it has gone, the session has nothing left to do.
        private static func write(_ record: HelperRecord, to output: FileHandle) {
            do {
                try output.write(contentsOf: record.encoded)
            } catch {
                exit(0)
            }
        }

        private static func report(_ level: RendererConnection.Level, _ message: String) {
            let label =
                switch level {
                case .debug: "debug"
                case .warning: "warning"
                case .error: "error"
                }
            FileHandle.standardError.write(Data("[Spar] \(label): \(message)\n".utf8))
        }
    }

    /// What a session asks of its server: to end every session of a user. It goes as an info
    /// record, the only kind a session sends besides frames.
    struct EndSessions: Codable {
        var endSessionsOf: String

        var json: String {
            (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }
#endif
