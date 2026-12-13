// A client's session: the app's runtime for each of the client's windows, in a process of its
// own that the supervisor started.

#if !os(WASI) && !os(Windows)
    import Foundation
    import SparApp
    import SparBundleSigning
    import SparNative
    import SparRuntime

    #if DEBUG
        import SparDevTools
    #endif

    /// Runs one client's session, talking to the supervisor over standard input and output.
    ///
    /// Each record names a window: a message from that window's page, or, going back, a frame
    /// for it, or text the session sends the page. The first message from a window, its
    /// `hello`, starts its runtime. The page's messages for extensions, to load one or for an
    /// instance's session, go to the session's extension helpers, which it runs as the desktop
    /// hosts do. Reports go to standard error, which the supervisor shares. The session ends
    /// when its standard input closes.
    @MainActor
    enum SessionProcess {
        private static var connections: [String: RendererConnection] = [:]
        /// Makes a window's connection; set once the app is known.
        private static var makeConnection: ((String) -> RendererConnection)?
        /// The session's extension helpers, and each window's page number with them.
        private static var extensions: DesktopExtensions?
        private static var extensionPages: [String: Int] = [:]
        private static var records: FileHandle?
        /// The session's windows, and what a desktop app showing them needs.
        private static var windows: SessionWindows?

        static func run<Application: App>(
            _ app: Application.Type, session: String, extensions configured: ServerExtensions?,
            limits: SparServer.Limits, settingsDirectory: URL?
        ) -> Never {
            // A write to a supervisor that has gone must fail, not kill the session.
            signal(SIGPIPE, SIG_IGN)
            // Records go out on what was standard output; anything the app prints goes to
            // standard error, so it can't corrupt them.
            let records = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
            dup2(STDERR_FILENO, STDOUT_FILENO)
            self.records = records

            #if DEBUG
                DevTools.enable()
            #endif
            guard let start = SessionStart(json: session) else {
                StandardError.write(
                    "[Spar] error: the server started a session it didn't describe\n")
                exit(1)
            }
            let session = start.session
            ServerSession.current = session
            SettingsBackend.current = SessionSettings.backend(
                for: session.user, in: settingsDirectory)
            ServerSession.connection.address = start.remoteAddress
            // The pictures the app names are served by the supervisor; the session reads their
            // sizes from the same folder, so a page lays out before they load.
            AppAssets.discover()?.installCatalog()
            ServerSession.endSessionsOf = { user in
                write(.info(EndSessions(endSessionsOf: user).json), to: records)
            }
            ServerSession.navigateTo = { path in
                write(.info(NavigatePage(navigate: path).json), to: records)
            }
            ServerSession.suspendTo = { path in
                write(.info(SuspendWindows(suspend: path).json), to: records)
            }
            guard
                let windows = SessionWindows(
                    app: Application.appScenes(),
                    send: { message, window in send(message, to: window) },
                    expect: { window in
                        write(.info(#"{"openWindow":"\#(window)"}"#), to: records)
                    },
                    report: { message in report(.warning, message) })
            else { exit(1) }
            self.windows = windows
            if let configured {
                extensions = DesktopExtensions(
                    directories: [configured.folder], trust: trust(configured), layout: .flat,
                    report: report)
            }

            makeConnection = { window in
                let connection = RendererConnection(
                    plugins: Application.plugins,
                    send: { bytes in write(.frame(instance: window, bytes: bytes), to: records) },
                    report: report,
                    mount: { runtime in
                        runtime.files.limits = PageFiles.Limits(
                            openFiles: limits.openFiles, bytesPerSecond: limits.fileBytesPerSecond)
                        runtime.files.report = { message in report(.warning, message) }
                        mount(
                            withPageServices(
                                windows.root(for: window, runtime: runtime) ?? EmptyView(),
                                runtime),
                            in: runtime, session: session)
                    })
                // The latest zone any window's page reported is the session's.
                connection.onTimeZone = { zone in ServerSession.connection.timeZone = zone }
                return connection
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
                    StandardError.write(
                        "[Spar] error: the server sent a record that isn't valid: \(error)\n")
                    exit(1)
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        for record in received {
                            switch record {
                            case .message(let window, let text):
                                route(text, from: window)
                            case .info(let text):
                                supervisorSays(text)
                            case .frame:
                                break
                            }
                        }
                    }
                }
            }
            // The main run loop, not `dispatchMain()`, so the main actor keeps the main thread.
            while true {
                RunLoop.main.run()
            }
        }

        /// Routes a message from a window's page: the renderer's own to the window's runtime, and
        /// the transport's to the extensions.
        private static func route(_ text: String, from window: String) {
            guard let message = PageMessage(text) else {
                report(.warning, "ignoring a message from the page that isn't valid")
                return
            }
            guard windows?.has(window) == true else {
                report(
                    .warning, "ignoring a message for window \(window), which the session hasn't")
                return
            }
            recordUserInput(in: text)
            switch message {
            case .renderer:
                connection(for: window)?.receive(text)
            case .fileRead(let answer):
                connections[window]?.runtime?.files.receive(answer)
            case .desktop(let desktop):
                windows?.receive(desktop, from: window)
            case .load(let id):
                load(id, for: window)
            case .instance(let session, let text):
                guard PageServer.isSessionID(session), let extensions else { return }
                extensions.receive(text, session: session, page: page(for: window, in: extensions))
            }
        }

        /// Notes the time of the user's input if the message is one, as the supervisor does for
        /// the session's ``ServerRequest/lastUserInput``.
        static func recordUserInput(in text: String) {
            if UserInput.counts(message: text) {
                ServerSession.connection.lastUserInput = Date()
            }
        }

        /// A notice from the supervisor: a window's page has come back, so the reads whose
        /// answers it may have lost are asked for again; or it has gone for good, closed or not
        /// back in time, so its runtime and its extension instances end.
        static func supervisorSays(_ text: String) {
            guard
                let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8)))
                    as? [String: Any]
            else { return }
            if let address = AddressNotice.address(in: object) {
                ServerSession.connection.address = address
                return
            }
            if object["suspended"] is String {
                // The server suspended the session, as its authentication hook asked.
                ServerSession.connection.isSuspended = true
                return
            }
            if let window = object["windowResumed"] as? String {
                resume(window)
                return
            }
            if let window = object["windowReturned"] as? String {
                connections[window]?.runtime?.files.askAgain()
                return
            }
            guard let window = object["windowClosed"] as? String else { return }
            windows?.closed(window)
            connections[window]?.runtime?.pageEnded()
            connections[window] = nil
            if let number = extensionPages.removeValue(forKey: window) {
                extensions?.detach(number)
            }
        }

        /// A suspended window's page has come back, with nothing of the app: the suspension ends,
        /// and the window's runtime writes the whole tree again from the state it holds, in one
        /// frame. The supervisor holds back what the window sent until it hears the window's
        /// runtime has begun again, so the old frames, for a page that forgot them, never reach it.
        private static func resume(_ window: String) {
            ServerSession.connection.isSuspended = false
            guard let records else { return }
            write(.info(WindowRemounted(remounted: window).json), to: records)
            connections[window]?.runtime?.remount()
        }

        /// Starts an extension for a window's page, and tells the page what it is, or why not.
        private static func load(_ id: String, for window: String) {
            guard let extensions else {
                send(
                    [
                        "loadFailed": [
                            "id": id,
                            "reason":
                                "extension \"\(id)\" can't run: this server runs no extensions",
                        ]
                    ],
                    to: window)
                return
            }
            _ = page(for: window, in: extensions)
            Task {
                switch await extensions.start(id) {
                case .success(let info):
                    send(["loaded": ["id": id, "info": info]], to: window)
                case .failure(let failure):
                    send(["loadFailed": ["id": id, "reason": failure.reason]], to: window)
                }
            }
        }

        /// A window's page with the extensions, attached when it first needs one: an instance's
        /// frames go to the page as binary messages marked with the instance's session, and a
        /// session that fails is reported to it.
        private static func page(for window: String, in extensions: DesktopExtensions) -> Int {
            if let number = extensionPages[window] { return number }
            let number = extensions.attach(
                DesktopExtensions.Page(
                    sendFrames: { session, bytes in
                        guard let records else { return }
                        let marked = [0] + Array(session.utf8) + [0] + bytes
                        write(.frame(instance: window, bytes: marked), to: records)
                    },
                    closeSession: { session, failure in
                        guard let failure else { return }
                        send(
                            ["instanceEnded": ["session": session, "reason": failure]], to: window)
                    }))
            extensionPages[window] = number
            return number
        }

        /// Sends the page a text message of the session's own.
        private static func send(_ message: [String: Any], to window: String) {
            guard let records,
                let json = try? JSONSerialization.data(
                    withJSONObject: message, options: [.sortedKeys])
            else { return }
            write(
                .message(instance: window, text: String(decoding: json, as: UTF8.self)), to: records
            )
        }

        /// What decides which extension bundles may run: the publisher's key.
        private static func trust(_ configured: ServerExtensions) -> any ExtensionTrust {
            guard let key = try? BundlePublicKey(base64: configured.publicKey) else {
                return NoExtensionTrust("this server's publisher key isn't an Ed25519 key")
            }
            return BundleSignatureTrust(key: key)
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
            StandardError.write("[Spar] \(label): \(message)\n")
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

    /// What a session asks of its server to send its first window's page to a path of the
    /// server's own origin.
    struct NavigatePage: Codable {
        var navigate: String

        var json: String {
            (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }

    /// What a session asks of its server to hide every window's page behind a page of the
    /// server's own origin.
    struct SuspendWindows: Codable {
        var suspend: String

        var json: String {
            (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }

    /// What the server tells a session when it suspends it, rather than the session asking: the
    /// path its windows' pages show. The page protocol doesn't change.
    struct SessionSuspended: Codable {
        var suspended: String

        var json: String {
            (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }

    /// What a session tells its server when a window that came back from a suspension is about to
    /// be given its tree again: what the window sent before it is for a page that forgot it.
    struct WindowRemounted: Codable {
        var remounted: String

        var json: String {
            (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }

    /// A text message from a page: one of the renderer's own, which always has `t`, or one of
    /// the transport's, for extensions or the desktop app the page is in, or a read's answer
    /// (`docs/protocol.md`, "Transports").
    enum PageMessage: Equatable {
        case renderer
        /// A read's answer, its JSON text, which the page doesn't count among its messages.
        case fileRead(String)
        case load(String)
        case instance(session: String, message: String)
        case desktop(DesktopMessage)

        init?(_ text: String) {
            guard
                let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8)))
                    as? [String: Any]
            else { return nil }
            if object["t"] is String {
                self = .renderer
            } else if Self.isFileRead(text), object.count == 1,
                let answer = object["fileRead"] as? String
            {
                self = .fileRead(answer)
            } else if let id = object["load"] as? String, object.count == 1 {
                self = .load(id)
            } else if let session = object["instance"] as? String,
                let message = object["message"] as? String, object.count == 2
            {
                self = .instance(session: session, message: message)
            } else if object.count == 1, let desktop = DesktopMessage(object["desktop"]) {
                self = .desktop(desktop)
            } else {
                return nil
            }
        }

        /// Whether a message is a read's answer, as the page writes it, which the supervisor
        /// doesn't count, without parsing it.
        static func isFileRead(_ text: String) -> Bool {
            text.hasPrefix(#"{"fileRead":"#)
        }
    }
#endif
