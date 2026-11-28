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

    /// A client's session process, seen from the supervisor, and the client's WebSocket while
    /// one is attached.
    ///
    /// Frames from the process go to the attached WebSocket and into the replay log; while none
    /// is attached, they go into the log only, and a client that reconnects in time gets those
    /// it missed. Its state is behind a lock, since the process's output, the WebSockets'
    /// event loops and the reconnect window's timer all reach it; writes to the process's input
    /// go through a serial queue of their own, so a slow session never blocks an event loop.
    final class ClientSession: Sendable {
        /// The one window a browser tab has.
        static let window = "1"

        /// What the client reconnects with.
        let token: String
        /// The session's id, user and client, as the app sees them.
        let description: ServerSession

        private struct State {
            var log: ReplayLog
            /// How many messages from the page the session has been given.
            var received = 0
            /// The client's WebSocket, while it's connected.
            var channel: (any Channel)?
            /// Counts attachments, so a reconnect window's timer knows whether the client came
            /// back since it was set.
            var attachments = 0
            var hasEnded = false
            /// When the page last sent a message, or connected.
            var lastActive = NIODeadline.now()
            /// The request the client's latest connection opened with, for reauthentication.
            var request: ServerRequest
            var rate: MessageRate
        }

        private let state: NIOLockedValueBox<State>
        private let process: Process
        private let input: FileHandle
        private let writes = DispatchQueue(label: "spar.session.input")

        /// Starts a session process; `ended` runs once, when it exits or its output closes.
        init(
            _ launcher: SessionLauncher, token: String, description: ServerSession,
            request: ServerRequest, limits: SparServer.Limits, replayLimit: Int,
            endSessions: @escaping @Sendable (ServerUser.ID) -> Void,
            ended: @escaping @Sendable (ClientSession) -> Void
        ) throws {
            self.token = token
            self.description = description
            state = NIOLockedValueBox(
                State(
                    log: ReplayLog(byteLimit: replayLimit), request: request,
                    rate: MessageRate(
                        perSecond: limits.messagesPerSecond, burst: limits.messageBurst)))
            let process = Process()
            process.executableURL = launcher.executable
            process.arguments = launcher.arguments
            var environment = ProcessInfo.processInfo.environment
            environment[SparServer.sessionVariable] = String(
                decoding: try JSONEncoder().encode(description), as: UTF8.self)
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
                            case .frame(_, let bytes):
                                self?.send(.binary(bytes))
                            case .message(_, let text):
                                self?.send(.text(text))
                            case .info(let text):
                                if let request = try? JSONDecoder().decode(
                                    EndSessions.self, from: Data(text.utf8))
                                {
                                    endSessions(request.endSessionsOf)
                                }
                            }
                        }
                    } catch {
                        FileHandle.standardError.write(
                            Data(
                                "[Spar] error: a session sent a record that isn't valid: \(error)\n"
                                    .utf8))
                        ends = true
                    }
                }
                if ends {
                    handle.readabilityHandler = nil
                    guard let self else { return }
                    let channel = state.withLockedValue { state in
                        state.hasEnded = true
                        return state.channel
                    }
                    channel?.close(promise: nil)
                    ended(self)
                }
            }
            try process.run()
        }

        /// Sends a message from the session to the client, keeping it for a reconnect.
        private func send(_ message: Outgoing) {
            state.withLockedValue { state in
                state.log.append(message)
                if let channel = state.channel {
                    Self.write(message, to: channel)
                }
            }
        }

        /// The session process's id.
        var processID: Int32 { process.processIdentifier }

        /// The request the client's latest connection opened with.
        var request: ServerRequest { state.withLockedValue { $0.request } }

        /// Whether the page has sent nothing since `deadline`, and isn't connected.
        func isIdle(since deadline: NIODeadline) -> Bool {
            state.withLockedValue { $0.lastActive < deadline }
        }

        /// Attaches a new client's WebSocket, telling the page its session's token.
        func attachNew(_ channel: any Channel) -> Bool {
            state.withLockedValue { state in
                guard !state.hasEnded, state.channel == nil, state.attachments == 0 else {
                    return false
                }
                state.channel = channel
                state.attachments += 1
                Self.write(control: ["session": token], to: channel)
                return true
            }
        }

        /// Attaches a returning client's WebSocket, if the session still has every frame the
        /// page missed: it tells the page how many of its messages arrived, so the page sends
        /// the rest, then replays the frames after the page's `received`. A WebSocket still
        /// attached from before is closed.
        func reattach(_ channel: any Channel, received: Int, request: ServerRequest) -> Bool {
            let (attached, previous) = state.withLockedValue {
                state -> (Bool, (any Channel)?) in
                guard !state.hasEnded, let missed = state.log.messages(after: received) else {
                    return (false, nil)
                }
                let previous = state.channel
                state.channel = channel
                state.attachments += 1
                state.request = request
                state.lastActive = .now()
                Self.write(control: ["resume": ["received": state.received]], to: channel)
                for message in missed {
                    Self.write(message, to: channel)
                }
                return (true, previous)
            }
            previous?.close(promise: nil)
            return attached
        }

        /// Detaches a WebSocket that closed, if it's still the attached one, and returns the
        /// attachment count a reconnect window's timer compares against; `nil` if another
        /// WebSocket has taken its place.
        func detach(_ channel: any Channel) -> Int? {
            state.withLockedValue { state in
                guard let current = state.channel, current === channel else { return nil }
                state.channel = nil
                return state.attachments
            }
        }

        /// Whether no client has come back since the attachment count was `attachments`.
        func isStillDetached(since attachments: Int) -> Bool {
            state.withLockedValue { $0.channel == nil && $0.attachments == attachments }
        }

        /// Sends a message from the page to the session; `false`, sending nothing, if the page
        /// has sent more than its rate allows.
        func receive(_ message: String) -> Bool {
            let allowed = state.withLockedValue { state in
                guard state.rate.take(at: .now()) else { return false }
                state.received += 1
                state.lastActive = .now()
                return true
            }
            guard allowed else { return false }
            let record = HelperRecord.message(instance: Self.window, text: message).encoded
            let input = self.input
            writes.async {
                try? input.write(contentsOf: record)
            }
            return true
        }

        /// Ends the session: closing its input ends it, and it's stopped in case it doesn't. A
        /// connected page is told why, if there's a reason, and stops; without one, as when the
        /// session sat idle, it's told the session expired, and starts a new one.
        func end(reason: String? = nil) {
            let channel = state.withLockedValue { state in
                state.hasEnded = true
                let channel = state.channel
                state.channel = nil
                return channel
            }
            if let channel {
                Self.close(channel, reason: reason)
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
        static func close(_ channel: any Channel, reason: String?) {
            channel.eventLoop.execute {
                channel.pipeline.fireUserInboundEventTriggered(SessionClosing(reason: reason))
            }
        }

        /// Writes the control message that tells a page why its connection is closing: a
        /// refusal, after which the page stops, or that its session expired, after which it
        /// starts a new one.
        static func writeClosing(_ closing: SessionClosing, to channel: any Channel) {
            if let reason = closing.reason {
                write(control: ["refused": reason], to: channel)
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

        /// Takes one message's worth, if there is one, at `now`.
        mutating func take(at now: NIODeadline) -> Bool {
            if let refilled {
                let seconds = Double((now - refilled).nanoseconds) / 1_000_000_000
                tokens = min(Double(burst), tokens + seconds * Double(perSecond))
            }
            refilled = now
            guard tokens >= 1 else { return false }
            tokens -= 1
            return true
        }
    }

    /// The server is closing a client's connection, with the reason it gives the page, or none
    /// for a session that expired. Sent through the pipeline to the connection's handler.
    struct SessionClosing: Sendable {
        let reason: String?
    }
#endif
