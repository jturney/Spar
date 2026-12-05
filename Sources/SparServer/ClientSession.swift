// A client's session process, and the WebSocket that's attached to it, if one is.

#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOConcurrencyHelpers
    import NIOCore
    import NIOWebSocket
    import SparApp
    import SparNative

    /// Starts session processes: this executable again, told by its environment to run one.
    struct SessionLauncher: Sendable {
        let executable: URL
        let arguments: [String]
    }

    /// What a session sends its page: a frame, for the app or an extension instance, as a binary
    /// message, or a text message of its own, such as an extension that loaded. The page counts
    /// these, but not the supervisor's own control messages.
    enum Outgoing: Equatable {
        case binary([UInt8])
        case text(String)

        var byteCount: Int {
            switch self {
            case .binary(let bytes): bytes.count
            case .text(let text): text.utf8.count
            }
        }
    }

    /// The messages a session sent most recently, so a client that reconnects gets the ones it
    /// missed. It keeps messages up to a number of bytes, and always the latest one.
    struct ReplayLog {
        /// How many bytes of messages it keeps.
        let byteLimit: Int
        /// How many messages the session has sent in all.
        private(set) var sent = 0
        private var messages = CircularBuffer<Outgoing>()
        private var bytes = 0

        init(byteLimit: Int) {
            self.byteLimit = byteLimit
        }

        mutating func append(_ message: Outgoing) {
            messages.append(message)
            sent += 1
            bytes += message.byteCount
            while bytes > byteLimit, messages.count > 1 {
                bytes -= messages.removeFirst().byteCount
            }
        }

        /// The messages after the first `received`, or `nil` if the log no longer has them all,
        /// or the client claims messages that were never sent.
        func messages(after received: Int) -> [Outgoing]? {
            guard received >= sent - messages.count, received <= sent else { return nil }
            return Array(messages.suffix(sent - received))
        }
    }

    /// How many windows a session may have at once, so a server can't flood a desktop app with
    /// them. The session process won't open more, and the supervisor won't expect more.
    let windowsPerSession = 20

    /// A client's session process, seen from the supervisor, and each of the client's windows:
    /// a browser tab has one, and a desktop app may open more, whose pages join the session.
    ///
    /// Each window has its own WebSocket while one is attached, and its own replay log: frames
    /// from the process for a window go to its WebSocket and into its log; while none is
    /// attached, they go into the log only, and a page that reconnects in time gets those it
    /// missed. The session ends when its last window has gone. Its state is behind a lock, since
    /// the process's output, the WebSockets' event loops and the reconnect window's timers all
    /// reach it; writes to the process's input go through a serial queue of their own, so a slow
    /// session never blocks an event loop.
    final class ClientSession: Sendable {
        /// The window every client starts with.
        static let firstWindow = "1"

        /// What the client reconnects with.
        let token: String
        /// The session's id, user and client, as the app sees them.
        let description: ServerSession

        /// One window's connection and what it has sent and received.
        private struct Link {
            var log: ReplayLog
            /// How many messages from the window's page the session has been given.
            var received = 0
            /// The window's WebSocket, while it's connected.
            var channel: (any Channel)?
            /// Counts attachments, so a reconnect window's timer knows whether the page came
            /// back since it was set.
            var attachments = 0
            /// When the window was suspended, while it is: its page shows the app's lock page
            /// instead of the app, and gets no frames, and the session hears nothing from it.
            var suspendedAt: NIODeadline?
            /// Whether nothing is sent to the window yet: from its suspension until its session
            /// has begun its tree again after a resume, so the frames for the page that forgot
            /// them never reach the one that remembers none.
            var isHeld = false
            /// Whether the window's page said, in its `hello`, that it can suspend: `nil`
            /// before its `hello`.
            var canSuspend: Bool?
            /// Whether the window's session started suspended, so its runtime has yet to be
            /// given the page's `hello`: until that arrives, the window's messages reach the
            /// session though it is suspended, so the app mounts, and what it then sends is
            /// dropped. A resume's remount gives the page its tree.
            var awaitsHello = false
        }

        private struct State {
            var windows: [String: Link]
            var hasEnded = false
            /// When a page last sent a message, or connected.
            var lastActive = NIODeadline.now()
            /// When a page last sent a message that counts as the user's input, if one has.
            var lastUserInput: Date?
            /// Whether the session is suspended: its windows' pages are held, and until the first
            /// admitted resume the session is neither idle nor waiting for a reconnect.
            var isSuspended = false
            /// The path the session's suspended windows show.
            var suspendPath = ""
            /// The request the client's latest connection opened with, for reauthentication.
            var request: ServerRequest
            var rate: MessageRate
            /// The bytes of read answers the pages may send, which a page that sends more than its
            /// session asked for runs out of.
            var fileBytes: MessageRate
        }

        private let state: NIOLockedValueBox<State>
        private let replayLimit: Int
        private let process: Process
        private let input: FileHandle
        private let writes = DispatchQueue(label: "spar.session.input")
        /// Ends the session, for a page too old to be suspended.
        private let outdatedPage: @Sendable (ClientSession) -> Void

        /// Starts a session process; `ended` runs once, when it exits or its output closes.
        init(
            _ launcher: SessionLauncher, token: String, description: ServerSession,
            request: ServerRequest, limits: SparServer.Limits, replayLimit: Int,
            endSessions: @escaping @Sendable (ServerUser.ID) -> Void,
            outdatedPage: @escaping @Sendable (ClientSession) -> Void,
            ended: @escaping @Sendable (ClientSession) -> Void
        ) throws {
            self.token = token
            self.description = description
            self.replayLimit = replayLimit
            self.outdatedPage = outdatedPage
            state = NIOLockedValueBox(
                State(
                    windows: [Self.firstWindow: Link(log: ReplayLog(byteLimit: replayLimit))],
                    request: request,
                    rate: MessageRate(
                        perSecond: limits.messagesPerSecond, burst: limits.messageBurst),
                    // The session asks for a second's worth at most, and may ask again for what a
                    // dropped connection lost: twice that, and one more answer, is never an
                    // honest page's.
                    fileBytes: MessageRate(
                        perSecond: limits.fileBytesPerSecond,
                        burst: 2 * limits.fileBytesPerSecond + limits.messageSize)))
            let process = Process()
            process.executableURL = launcher.executable
            process.arguments = launcher.arguments
            var environment = ProcessInfo.processInfo.environment
            environment[SparServer.sessionVariable] =
                SessionStart(session: description, remoteAddress: request.remoteAddress).json
            process.environment = environment
            let input = Pipe()
            let output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            // Reports go to the supervisor's standard error, where its own go.
            self.process = process
            self.input = input.fileHandleForWriting

            nonisolated(unsafe) var reader = HelperRecordReader()
            output.fileHandleForReading.readabilityHandler = { @Sendable [weak self] handle in
                let data = handle.availableData
                var ends = data.isEmpty
                if !ends {
                    do {
                        for record in try reader.append(data) {
                            switch record {
                            case .frame(let window, let bytes):
                                self?.send(.binary(bytes), to: window)
                            case .message(let window, let text):
                                self?.send(.text(text), to: window)
                            case .info(let text):
                                self?.sessionSays(text, endSessions: endSessions)
                            }
                        }
                    } catch {
                        StandardError.write(
                            "[Spar] error: a session sent a record that isn't valid: \(error)\n")
                        ends = true
                    }
                }
                if ends {
                    handle.readabilityHandler = nil
                    guard let self else { return }
                    let channels = state.withLockedValue { state in
                        state.hasEnded = true
                        return state.windows.values.compactMap(\.channel)
                    }
                    for channel in channels {
                        channel.close(promise: nil)
                    }
                    ended(self)
                }
            }
            try process.run()
        }

        /// A request from the session process: to end a user's sessions, or to expect a window
        /// it asked the desktop app to open.
        private func sessionSays(
            _ text: String, endSessions: @Sendable (ServerUser.ID) -> Void
        ) {
            let data = Data(text.utf8)
            if let request = try? JSONDecoder().decode(EndSessions.self, from: data) {
                endSessions(request.endSessionsOf)
            } else if let request = try? JSONDecoder().decode(NavigatePage.self, from: data) {
                navigate(toPath: request.navigate)
            } else if let request = try? JSONDecoder().decode(SuspendWindows.self, from: data) {
                suspend(toPath: request.suspend, tellsSession: false)
            } else if let request = try? JSONDecoder().decode(WindowRemounted.self, from: data) {
                state.withLockedValue { $0.windows[request.remounted]?.isHeld = false }
            } else if let request = try? JSONDecoder().decode(ExpectWindow.self, from: data),
                SessionRequest.isWindow(request.openWindow)
            {
                state.withLockedValue { state in
                    guard state.windows[request.openWindow] == nil,
                        state.windows.count < windowsPerSession
                    else { return }
                    // A window opened while the session is suspended starts suspended.
                    state.windows[request.openWindow] = Link(
                        log: ReplayLog(byteLimit: replayLimit),
                        suspendedAt: state.isSuspended ? .now() : nil,
                        isHeld: state.isSuspended)
                }
            }
        }

        /// Tells the first window's page, and no other, to go to a path on the server's own
        /// origin, as a control message that isn't kept: a path that isn't one is dropped, and
        /// so is one for a window with no page connected.
        func navigate(toPath path: String) {
            guard ServerSession.isSameOriginPath(path) else {
                StandardError.write("[Spar] warning: a session asked for a path that isn't local\n")
                return
            }
            let channel = state.withLockedValue { $0.windows[Self.firstWindow]?.channel }
            guard let channel else { return }
            Self.write(control: ["navigate": path], to: channel)
        }

        /// What came of a request to suspend.
        enum SuspendOutcome: Equatable {
            /// The session was suspended.
            case suspended
            /// It already was, or has ended, and keeps its path.
            case already
            /// A page can't be suspended, so the session ended instead.
            case outdated
            /// The path isn't one of the server's own origin; nothing happened.
            case invalid
        }

        /// Suspends the session: every window's page is told to hide the app behind the page at
        /// `path`, which is a control message that isn't kept, and from then on no frame goes to
        /// any window and no message from one reaches the session. A page that said in its
        /// `hello` that it can't suspend would go on showing the app, so the session ends
        /// instead. A path that isn't on the server's own origin is dropped.
        ///
        /// A suspension the server starts, rather than the session, is told to the session, so it
        /// knows it is suspended. With `startsSuspended`, the session has only just begun and its
        /// first window's page hasn't said `hello`: the session still gets that message, so the
        /// app mounts, and the page's `hello` ends the session if it can't suspend.
        @discardableResult
        func suspend(
            toPath path: String, tellsSession: Bool = true, startsSuspended: Bool = false
        ) -> SuspendOutcome {
            guard ServerSession.isSameOriginPath(path) else {
                StandardError.write(
                    "[Spar] warning: a session asked to suspend to a path that isn't local\n")
                return .invalid
            }
            enum Result {
                case already
                case outdated
                case suspended([any Channel])
            }
            let result = state.withLockedValue { state -> Result in
                guard !state.isSuspended, !state.hasEnded else { return .already }
                if state.windows.values.contains(where: { $0.canSuspend == false }) {
                    return .outdated
                }
                state.isSuspended = true
                state.suspendPath = path
                let now = NIODeadline.now()
                var channels: [any Channel] = []
                for window in state.windows.keys {
                    state.windows[window]?.suspendedAt = now
                    state.windows[window]?.isHeld = true
                    if startsSuspended, window == Self.firstWindow {
                        state.windows[window]?.awaitsHello = true
                    }
                    if let channel = state.windows[window]?.channel {
                        channels.append(channel)
                    }
                }
                return .suspended(channels)
            }
            switch result {
            case .already:
                return .already
            case .outdated:
                outdatedPage(self)
                return .outdated
            case .suspended(let channels):
                if tellsSession {
                    tell(SessionSuspended(suspended: path).json)
                }
                for channel in channels {
                    Self.write(control: ["suspend": path], to: channel)
                }
                return .suspended
            }
        }

        /// Writes an info record to the session process.
        private func tell(_ record: String) {
            let data = HelperRecord.info(record).encoded
            let input = self.input
            writes.async {
                try? input.write(contentsOf: data)
            }
        }

        /// Whether the session is suspended: an app's windows are hidden, and its time limit is
        /// ``SparServer/Limits/suspendTime``.
        var isSuspended: Bool { state.withLockedValue { $0.isSuspended } }

        /// Whether a window is suspended: its page hasn't resumed.
        func isSuspended(window: String) -> Bool {
            state.withLockedValue { $0.windows[window]?.suspendedAt != nil }
        }

        /// Whether the session has been suspended since before `deadline`, and no window has
        /// resumed it.
        func isSuspensionOver(since deadline: NIODeadline) -> Bool {
            state.withLockedValue { state in
                state.isSuspended
                    && state.windows.values.allSatisfy { ($0.suspendedAt ?? .now()) < deadline }
            }
        }

        /// The windows left suspended since before `deadline`, once the session itself has
        /// resumed: nothing else would ever end them.
        func windowsSuspended(before deadline: NIODeadline) -> [String] {
            state.withLockedValue { state in
                guard !state.isSuspended else { return [] }
                return state.windows.filter { ($0.value.suspendedAt ?? .now()) < deadline }
                    .map(\.key).sorted()
            }
        }

        /// Sends a message from the session to a window's page, keeping it for a reconnect.
        /// A suspended window gets nothing: its page will be given the whole tree again.
        func send(_ message: Outgoing, to window: String) {
            state.withLockedValue { state in
                guard let link = state.windows[window], link.suspendedAt == nil, !link.isHeld
                else { return }
                state.windows[window]?.log.append(message)
                if let channel = state.windows[window]?.channel {
                    Self.write(message, to: channel)
                }
            }
        }

        /// The session process's id.
        var processID: Int32 { process.processIdentifier }

        /// The request the client's latest connection opened with.
        var request: ServerRequest { state.withLockedValue { $0.request } }

        /// When a page last sent a message that counts as the user's input: `nil` before the
        /// first. A reconnect leaves it as it was.
        var lastUserInput: Date? { state.withLockedValue { $0.lastUserInput } }

        /// Whether no page has sent anything since `deadline`.
        func isIdle(since deadline: NIODeadline) -> Bool {
            state.withLockedValue { !$0.isSuspended && $0.lastActive < deadline }
        }

        /// Attaches a new client's WebSocket as its first window, telling the page its session's
        /// token.
        func attachNew(_ channel: any Channel) -> Bool {
            state.withLockedValue { state in
                guard !state.hasEnded, let link = state.windows[Self.firstWindow],
                    link.channel == nil, link.attachments == 0
                else { return false }
                state.windows[Self.firstWindow]?.channel = channel
                state.windows[Self.firstWindow]?.attachments += 1
                Self.write(control: ["session": token], to: channel)
                return true
            }
        }

        /// Attaches a window's WebSocket: a page returning to its window, or one joining a window
        /// the session opened, which has had nothing yet. If the window still has every frame the
        /// page missed, it tells the page how many of its messages arrived, so the page sends the
        /// rest, then replays the frames after the page's `received`. A WebSocket still attached
        /// to the window from before is closed.
        ///
        /// A window that is suspended is not given what it missed: its page is told to hide the
        /// app again, unless this is `isResume`, a reconnect to come back that the
        /// authentication hook admitted. The first window admitted ends the session's
        /// suspension, and the session is told the window has returned, so it sends the whole
        /// tree again.
        func reattach(
            _ channel: any Channel, window: String, received: Int, isResume: Bool = false,
            request: ServerRequest
        ) -> Bool {
            var changedAddress = false
            var resumed = false
            let (attached, previous) = state.withLockedValue {
                state -> (Bool, (any Channel)?) in
                guard !state.hasEnded, let link = state.windows[window],
                    let missed = link.log.messages(after: received)
                else {
                    return (false, nil)
                }
                state.windows[window]?.channel = channel
                state.windows[window]?.attachments += 1
                // The client may come back from another address; its session is told if so.
                changedAddress = state.request.remoteAddress != request.remoteAddress
                var kept = request
                kept.purpose = .session
                state.request = kept
                state.lastActive = .now()
                if link.suspendedAt != nil {
                    if isResume {
                        resumed = true
                        state.windows[window]?.suspendedAt = nil
                        state.windows[window]?.awaitsHello = false
                        state.isSuspended = false
                    } else {
                        Self.write(control: ["suspend": state.suspendPath], to: channel)
                        return (true, link.channel)
                    }
                }
                Self.write(control: ["resume": ["received": link.received]], to: channel)
                for message in missed {
                    Self.write(message, to: channel)
                }
                return (true, link.channel)
            }
            previous?.close(promise: nil)
            if attached {
                // Read answers aren't replayed: the session asks again for those still missing.
                var records = Data()
                if changedAddress {
                    records += HelperRecord.info(AddressNotice.json(request.remoteAddress)).encoded
                }
                if resumed {
                    records += HelperRecord.info(#"{"windowResumed":"\#(window)"}"#).encoded
                }
                records += HelperRecord.info(#"{"windowReturned":"\#(window)"}"#).encoded
                let input = self.input
                writes.async { [records] in
                    try? input.write(contentsOf: records)
                }
            }
            return attached
        }

        /// Detaches a window's WebSocket that closed, if it's still the one attached, and returns
        /// the attachment count a reconnect window's timer compares against; `nil` if another
        /// WebSocket has taken its place.
        func detach(_ channel: any Channel, window: String) -> Int? {
            state.withLockedValue { state in
                guard let current = state.windows[window]?.channel, current === channel else {
                    return nil
                }
                state.windows[window]?.channel = nil
                return state.windows[window]?.attachments
            }
        }

        /// Whether no page has come back to the window since its attachment count was
        /// `attachments`.
        func isStillDetached(_ window: String, since attachments: Int) -> Bool {
            state.withLockedValue { state in
                guard let link = state.windows[window] else { return false }
                return link.channel == nil && link.attachments == attachments
            }
        }

        /// A window's page has gone for good: closed, or not back within the reconnect window.
        /// The session process is told, so the window's runtime ends. Returns whether it was the
        /// session's last window.
        func windowLeft(_ window: String) -> Bool {
            let (removed, isLast) = state.withLockedValue { state in
                let removed = state.windows.removeValue(forKey: window) != nil
                return (removed, state.windows.isEmpty)
            }
            if removed {
                let record = HelperRecord.info(#"{"windowClosed":"\#(window)"}"#).encoded
                let input = self.input
                writes.async {
                    try? input.write(contentsOf: record)
                }
            }
            return isLast
        }

        /// Sends a message from a window's page to the session; `false`, sending nothing, if the
        /// client's pages have sent more than their rate allows. A read's answer isn't counted
        /// among the page's messages, which the page doesn't keep to send again, but its bytes
        /// are counted against the file rate.
        func receive(_ message: String, from window: String) -> Bool {
            let isFileRead = PageMessage.isFileRead(message)
            if message.hasPrefix(#"{"t":"hello""#) { noteHello(message, from: window) }
            let isUserInput = !isFileRead && UserInput.counts(message: message)
            let isHello = message.hasPrefix(#"{"t":"hello""#)
            var isSuspended = false
            let allowed = state.withLockedValue { state in
                guard state.windows[window] != nil else { return true }
                let now = NIODeadline.now()
                guard state.rate.take(at: now) else { return false }
                if state.windows[window]?.suspendedAt != nil {
                    // A suspended window's page sends the session nothing. The message is for
                    // the tree the page has forgotten, so it is counted, as one the session has
                    // dealt with, and the page doesn't send it again when the window resumes. It
                    // still counts against the rate.
                    if !isFileRead {
                        state.windows[window]?.received += 1
                    }
                    // The first window of a session that started suspended still gives the app
                    // its page's `hello`, and what comes before it, so the app has mounted by
                    // the time it is resumed.
                    if state.windows[window]?.awaitsHello == true {
                        if isHello { state.windows[window]?.awaitsHello = false }
                    } else {
                        isSuspended = true
                    }
                    return true
                }
                if isFileRead {
                    guard state.fileBytes.take(message.utf8.count, at: now) else { return false }
                } else {
                    state.windows[window]?.received += 1
                }
                state.lastActive = .now()
                if isUserInput {
                    state.lastUserInput = Date()
                }
                return true
            }
            guard allowed else { return false }
            guard !isSuspended else { return true }
            let record = HelperRecord.message(instance: window, text: message).encoded
            let input = self.input
            writes.async {
                try? input.write(contentsOf: record)
            }
            return true
        }

        /// Notes whether a window's page can be suspended, from its `hello`.
        private func noteHello(_ message: String, from window: String) {
            guard
                let object = (try? JSONSerialization.jsonObject(with: Data(message.utf8)))
                    as? [String: Any]
            else { return }
            let canSuspend = object["suspend"] as? Bool == true
            // A session the server suspended before its page said hello can't be hidden from a
            // page that can't suspend, so it ends, as a suspension of a running session does.
            let outdated = state.withLockedValue { state in
                state.windows[window]?.canSuspend = canSuspend
                return !canSuspend && state.isSuspended && !state.hasEnded
            }
            if outdated {
                outdatedPage(self)
            }
        }

        /// Ends the session: closing its input ends it, and it's stopped in case it doesn't.
        /// Connected pages are told why, if there's a reason, and stop; without one, as when the
        /// session sat idle, they're told the session expired, and start a new one.
        func end(reason: String? = nil, signIn: String? = nil) {
            let channels = state.withLockedValue { state in
                state.hasEnded = true
                let channels = state.windows.values.compactMap(\.channel)
                for window in state.windows.keys {
                    state.windows[window]?.channel = nil
                }
                return channels
            }
            for channel in channels {
                Self.close(channel, reason: reason, signIn: signIn)
            }
            let input = self.input
            let process = self.process
            writes.async {
                try? input.close()
                if process.isRunning {
                    process.terminate()
                }
            }
        }

        private static func write(_ message: Outgoing, to channel: any Channel) {
            let frame =
                switch message {
                case .binary(let bytes):
                    WebSocketFrame(
                        fin: true, opcode: .binary, data: channel.allocator.buffer(bytes: bytes))
                case .text(let text):
                    WebSocketFrame(
                        fin: true, opcode: .text, data: channel.allocator.buffer(string: text))
                }
            channel.writeAndFlush(frame, promise: nil)
        }

        /// Tells a page why it's turned away, or that its session expired, and closes its
        /// connection, through the connection's handler, which owns the closing handshake.
        static func close(_ channel: any Channel, reason: String?, signIn: String? = nil) {
            channel.eventLoop.execute {
                channel.pipeline.fireUserInboundEventTriggered(
                    SessionClosing(reason: reason, signIn: signIn))
            }
        }

        /// Writes the control message that tells a page why its connection is closing: a
        /// refusal, after which the page stops, or that its session expired, after which it
        /// starts a new one.
        static func writeClosing(_ closing: SessionClosing, to channel: any Channel) {
            if let reason = closing.reason {
                var control: [String: any Sendable] = ["refused": reason]
                if let signIn = closing.signIn {
                    control["signIn"] = signIn
                }
                write(control: control, to: channel)
            } else {
                write(control: ["expired": true], to: channel)
            }
        }

        /// Writes a control message: a text message the supervisor sends, never a frame.
        private static func write(control: [String: any Sendable], to channel: any Channel) {
            guard
                let json = try? JSONSerialization.data(
                    withJSONObject: control, options: [.sortedKeys])
            else { return }
            let message = WebSocketFrame(
                fin: true, opcode: .text, data: channel.allocator.buffer(bytes: json))
            channel.writeAndFlush(message, promise: nil)
        }
    }

    /// What a session asks of its server when it asks a desktop app to open a window: to admit
    /// the page that joins as it.
    struct ExpectWindow: Codable {
        var openWindow: String
    }

    /// How many messages a page may send: a bucket of `burst` that refills at `perSecond`.
    struct MessageRate {
        let perSecond: Int
        let burst: Int
        private var tokens: Double
        private var refilled: NIODeadline?

        init(perSecond: Int, burst: Int) {
            self.perSecond = perSecond
            self.burst = burst
            tokens = Double(burst)
        }

        /// Takes `count` messages' worth, if there's that much, at `now`.
        mutating func take(_ count: Int = 1, at now: NIODeadline) -> Bool {
            if let refilled {
                let seconds = Double((now - refilled).nanoseconds) / 1_000_000_000
                tokens = min(Double(burst), tokens + seconds * Double(perSecond))
            }
            refilled = now
            guard tokens >= Double(count) else { return false }
            tokens -= Double(count)
            return true
        }
    }

    /// The server is closing a client's connection, with the reason it gives the page, or none
    /// for a session that expired. Sent through the pipeline to the connection's handler.
    struct SessionClosing: Sendable {
        let reason: String?
        /// The server's sign-in page, when the reason is that the client isn't signed in.
        var signIn: String? = nil
    }
#endif
