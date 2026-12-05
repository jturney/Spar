// Clients' WebSockets: who they are, the sessions they start or return to, and the limits on
// them.

#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOConcurrencyHelpers
    import NIOCore
    import NIOHTTP1
    import NIOWebSocket
    import SparApp
    import SparNative

    /// The open sessions, by token, and the rules for admitting clients and ending sessions.
    final class SessionRegistry: Sendable {
        /// What a page is told when its user's sessions are ended or they're no longer admitted.
        static let signedOut = "You've been signed out."
        /// What a page is told when its session ends because it couldn't be suspended.
        static let outdatedPage = "This page is out of date, so it can't be locked. Reload it."
        /// What a page is told when it asks to resume while its session must stay suspended.
        static let locked = "This session is locked."
        /// What a page is told when the authentication hook doesn't admit it.
        static let notSignedIn = "You're not signed in."

        private let launcher: SessionLauncher
        private let configuration: SparServer.Configuration
        private let replayLimit: Int
        private let sessions = NIOLockedValueBox<[String: ClientSession]>([:])
        private let trustedProxies: TrustedProxies

        init(
            launcher: SessionLauncher, configuration: SparServer.Configuration, replayLimit: Int
        ) {
            self.launcher = launcher
            self.configuration = configuration
            self.replayLimit = replayLimit
            // The supervisor refuses a configuration whose entries aren't valid before it gets
            // here; trusting nothing is the safe answer to one that does.
            trustedProxies = (try? TrustedProxies(configuration.trustedProxies)) ?? TrustedProxies()
        }

        /// The client's address, from the connection's and the request's headers.
        func resolveAddress(
            peer: String?, headers: [(name: String, value: String)]
        ) -> ClientAddress.Resolution {
            ClientAddress.resolve(
                peer: peer, headers: headers, trusted: trustedProxies,
                header: configuration.forwardedHeader)
        }

        // MARK: Admitting clients

        /// Whether a browser's page at `origin` may open a session on a server it reached as
        /// `host`: its own origin, or one the configuration allows. A request without an
        /// origin isn't from a browser, and only an authentication hook can admit it.
        func admits(origin: String?, host: String?) -> Bool {
            guard let origin else { return configuration.authenticate != nil }
            return Self.permits(
                origin: origin, host: host, allowed: configuration.allowedOrigins)
        }

        /// Whether an origin a browser named is one of the `allowed` ones, or the server's own:
        /// an `http` or `https` URL whose host and port are the `host` the request was sent to.
        /// Schemes aren't compared. Sessions and routes both use it, so they agree.
        static func permits(origin: String, host: String?, allowed: [String]) -> Bool {
            if allowed.contains(origin) { return true }
            guard let host, let url = URL(string: origin),
                let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                let originHost = url.host
            else { return false }
            let port = url.port.map { ":\($0)" } ?? ""
            return "\(originHost)\(port)".lowercased() == host.lowercased()
        }

        /// Who the request is: nobody without the desktop secret, when the server has one; then
        /// whoever the authentication hook says, or anonymous without one.
        func authenticate(_ request: ServerRequest) async -> ServerUser? {
            if let secret = configuration.desktopSecret {
                guard let presented = request.cookies[DesktopCookie.name],
                    Self.isSecret(presented, secret)
                else { return nil }
            }
            guard let authenticate = configuration.authenticate else { return .anonymous }
            return await authenticate(request)
        }

        /// Who the request is, as ``authenticate(_:)`` says, and where the configuration's
        /// `suspendPath` says the user must wait, if anywhere; `nil` if nobody. The hook is
        /// asked only for a user the authentication admitted. A path that isn't a same-origin
        /// path is reported and treated as none.
        func admit(_ request: ServerRequest) async -> Admission? {
            guard let user = await authenticate(request) else { return nil }
            guard let suspendPath = configuration.suspendPath,
                let path = await suspendPath(request, user)
            else { return Admission(user: user, suspendPath: nil) }
            guard ServerSession.isSameOriginPath(path) else {
                StandardError.write(
                    "[Spar] warning: the suspendPath hook gave a path that isn't local, so it "
                        + "was ignored\n")
                return Admission(user: user, suspendPath: nil)
            }
            return Admission(user: user, suspendPath: path)
        }

        /// Whether `presented` is `secret`, in time that depends only on their lengths, so how
        /// long a refusal takes tells nothing of how much of a guess was right.
        static func isSecret(_ presented: String, _ secret: String) -> Bool {
            let presented = Array(presented.utf8)
            let secret = Array(secret.utf8)
            guard presented.count == secret.count, !secret.isEmpty else { return false }
            var difference: UInt8 = 0
            for index in secret.indices {
                difference |= presented[index] ^ secret[index]
            }
            return difference == 0
        }

        /// Starts a session for a new client, attached to its WebSocket; or why it can't.
        ///
        /// With a `suspendPath`, the session starts suspended there: its page is told to suspend
        /// before it is sent anything of the app.
        func start(
            for user: ServerUser, request: ServerRequest, on channel: any Channel,
            forwardingWasMalformed: Bool = false, suspendPath: String? = nil
        ) -> Result<ClientSession, Refusal> {
            let open = sessions.withLockedValue { Array($0.values) }
            guard open.count < configuration.limits.sessions else {
                return .failure(Refusal("The server is busy. Try again in a few minutes."))
            }
            // Without an authentication hook everyone is anonymous, and each anonymous client is
            // someone of their own: only the total bounds them.
            guard
                configuration.authenticate == nil
                    || open.filter({ $0.description.user.id == user.id }).count
                        < configuration.limits.sessionsPerUser
            else {
                return .failure(
                    Refusal("You have too many windows open. Close one and reload this page."))
            }
            // A desktop app's web view says so in its user agent; it only describes the session.
            let isDesktop =
                request.header("User-Agent")?.contains(RemotePolicy.userAgentToken) ?? false
            let description = ServerSession(
                id: String(Self.newToken().prefix(16)), user: user,
                client: isDesktop ? .desktop : .browser)
            if forwardingWasMalformed {
                // The header's value is the client's text, so it isn't written; nor is an address.
                StandardError.write(
                    "[Spar] warning: session \(description.id): a trusted proxy sent a "
                        + "\(configuration.forwardedHeader.name) header with an entry that "
                        + "isn't an address; using the last address a trusted proxy vouched "
                        + "for\n")
            }
            let session: ClientSession
            do {
                session = try ClientSession(
                    launcher, token: Self.newToken(), description: description, request: request,
                    limits: configuration.limits, replayLimit: replayLimit,
                    endSessions: { [weak self] user in
                        self?.endSessions(of: user, reason: Self.signedOut)
                    },
                    outdatedPage: { [weak self] session in
                        self?.end(session, reason: Self.outdatedPage)
                    },
                    ended: { [weak self] session in self?.remove(session) })
            } catch {
                StandardError.write("[Spar] error: a session couldn't start: \(error)\n")
                return .failure(Refusal("The server couldn't start a session."))
            }
            sessions.withLockedValue { $0[session.token] = session }
            guard session.attachNew(channel) else {
                end(session)
                return .failure(Refusal("The server couldn't start a session."))
            }
            if let suspendPath {
                session.suspend(toPath: suspendPath, startsSuspended: true)
            }
            return .success(session)
        }

        /// The session a page names, with its window reattached to the page's new WebSocket:
        /// a page returning to its window, or joining one the session opened. It must be the same
        /// user's, and the window must still be able to replay what the page missed; `nil` if the
        /// session or the window has ended. A page whose window is suspended is told so, and
        /// comes back only with `isResume`, which the authentication hook has admitted.
        ///
        /// With a `suspendPath`, a resume is refused, and the session stays suspended; any other
        /// return suspends the session first, so the page is sent nothing of the app.
        func resume(
            _ token: String, window: String, received: Int, isResume: Bool, user: ServerUser,
            request: ServerRequest, on channel: any Channel, suspendPath: String? = nil
        ) -> Result<ClientSession, Refusal>? {
            guard let session = sessions.withLockedValue({ $0[token] }) else { return nil }
            guard session.description.user.id == user.id else {
                return .failure(Refusal(Self.signedOut))
            }
            if let suspendPath {
                if isResume { return .failure(Refusal(Self.locked)) }
                if session.suspend(toPath: suspendPath) == .outdated {
                    return .failure(Refusal(Self.outdatedPage))
                }
            }
            return session.reattach(
                channel, window: window, received: received, isResume: isResume,
                request: request)
                ? .success(session) : nil
        }

        // MARK: Ending sessions

        /// A window's WebSocket dropped: the window waits for its page to come back, and goes if
        /// it hasn't within the reconnect window.
        func disconnected(_ session: ClientSession, window: String, from channel: any Channel) {
            guard let attachments = session.detach(channel, window: window) else { return }
            // A suspended window waits for its user to unlock it, as long as the suspension
            // lasts, not for the reconnect window.
            guard !session.isSuspended(window: window) else { return }
            channel.eventLoop.scheduleTask(in: TimeAmount(configuration.reconnectWindow)) {
                [weak self] in
                guard session.isStillDetached(window, since: attachments) else { return }
                self?.windowLeft(session, window: window)
            }
        }

        /// A window's page has gone for good; the session ends with its last window.
        func windowLeft(_ session: ClientSession, window: String) {
            if session.windowLeft(window) {
                end(session)
            }
        }

        /// Ends a session; its page, if connected, is told why, or that it expired.
        func end(_ session: ClientSession, reason: String? = nil) {
            remove(session)
            session.end(reason: reason, signIn: signInPath(for: reason))
        }

        /// The sign-in page a page refused for `reason` is sent to: only when the reason is that
        /// it isn't, or is no longer, signed in, and the server has a sign-in.
        func signInPath(for reason: String?) -> String? {
            guard reason == Self.notSignedIn || reason == Self.signedOut else { return nil }
            return configuration.signIn?.path
        }

        /// Ends every session of a user.
        func endSessions(of user: ServerUser.ID, reason: String) {
            let theirs = sessions.withLockedValue {
                $0.values.filter { $0.description.user.id == user }
            }
            for session in theirs {
                end(session, reason: reason)
            }
        }

        private func remove(_ session: ClientSession) {
            sessions.withLockedValue { sessions in
                if sessions[session.token] === session {
                    sessions[session.token] = nil
                }
            }
        }

        // MARK: Checking on sessions

        /// Checks every few seconds that each session is within its memory and has been active
        /// lately, and, as often as the configuration asks, that its user is still admitted.
        func watch(on eventLoop: any EventLoop) {
            eventLoop.scheduleRepeatedTask(initialDelay: .seconds(5), delay: .seconds(5)) {
                [weak self] _ in
                self?.checkSessions()
            }
            if let interval = configuration.reauthenticateEvery {
                let amount = TimeAmount(interval)
                eventLoop.scheduleRepeatedTask(initialDelay: amount, delay: amount) {
                    [weak self] _ in
                    guard let self else { return }
                    Task { await self.reauthenticate() }
                }
            }
        }

        func checkSessions() {
            let open = sessions.withLockedValue { Array($0.values) }
            let idleSince = NIODeadline.now() - TimeAmount(configuration.limits.idleTime)
            let suspendedSince = NIODeadline.now() - TimeAmount(configuration.limits.suspendTime)
            for session in open {
                if session.isSuspensionOver(since: suspendedSince) {
                    end(session)
                    continue
                }
                for window in session.windowsSuspended(before: suspendedSince) {
                    windowLeft(session, window: window)
                }
                if session.isIdle(since: idleSince) {
                    end(session)
                } else if let resident = ProcessMemory.residentWithDescendants(session.processID),
                    resident > configuration.limits.memoryPerSession
                {
                    StandardError.write(
                        "[Spar] warning: session \(session.description.id) ended: it used "
                            + "\(resident) bytes, over its limit\n")
                    end(
                        session,
                        reason: "This session ran out of memory. Reload the page to start again.")
                }
            }
        }

        /// Runs the authentication hook again for each session, with its latest request.
        func reauthenticate() async {
            let open = sessions.withLockedValue { Array($0.values) }
            for session in open {
                var request = session.request
                request.purpose = .session
                request.lastUserInput = session.lastUserInput
                let admission = await admit(request)
                if admission?.user.id != session.description.user.id {
                    end(session, reason: Self.signedOut)
                } else if let path = admission?.suspendPath {
                    session.suspend(toPath: path)
                }
            }
        }

        // MARK: Tokens

        /// 128 random bits, as hexadecimal.
        static func newToken() -> String {
            var generator = SystemRandomNumberGenerator()
            return (0..<2).map { _ in
                let value = generator.next() as UInt64
                let hex = String(value, radix: 16)
                return String(repeating: "0", count: 16 - hex.count) + hex
            }.joined()
        }

        /// Whether a token is one this server could have made.
        static func isToken(_ token: String) -> Bool {
            token.utf8.count == 32
                && token.unicodeScalars.allSatisfy {
                    ("0"..."9").contains($0) || ("a"..."f").contains($0)
                }
        }
    }

    /// Who the authentication hook admitted, and where the suspend hook says they must wait.
    struct Admission: Sendable {
        let user: ServerUser
        let suspendPath: String?
    }

    /// Why a client is turned away, in words for the person using the page.
    struct Refusal: Error, Equatable {
        let reason: String

        init(_ reason: String) {
            self.reason = reason
        }
    }

    /// What a client asks for when it opens `/session`: a new session, or to return to one of
    /// its windows, or join one the session opened, as `?session=<token>&window=<id>&received=<n>`.
    /// Without `window`, it's the first window.
    enum SessionRequest: Equatable {
        case new
        case resume(token: String, window: String, received: Int, isResume: Bool = false)
        /// Parameters that aren't a new session or a valid return.
        case invalid

        init(uri: String) {
            let items = URLComponents(string: uri)?.queryItems ?? []
            let token = items.first { $0.name == "session" }?.value
            let received = items.first { $0.name == "received" }?.value
            let window = items.first { $0.name == "window" }?.value
            let isResume = items.first { $0.name == "resume" }?.value == "1"
            switch (token, received) {
            case (nil, nil) where window == nil:
                self = .new
            case (let token?, let received?):
                let window = window ?? ClientSession.firstWindow
                guard SessionRegistry.isToken(token), Self.isWindow(window),
                    let count = Int(received), count >= 0
                else {
                    self = .invalid
                    return
                }
                self = .resume(
                    token: token, window: window, received: count, isResume: isResume)
            default:
                self = .invalid
            }
        }

        /// Whether an id is one a session could give a window: a number, of up to six digits.
        static func isWindow(_ id: String) -> Bool {
            !id.isEmpty && id.utf8.count <= 6 && id.utf8.allSatisfy { (0x30...0x39).contains($0) }
        }
    }

    /// A client's WebSocket: frames from its session go out as binary messages, and its text
    /// messages go to the session.
    ///
    /// Before a session is attached, the handler checks the page's origin and asks the
    /// authentication hook who the client is; messages that arrive meanwhile wait.
    final class SessionHandler: ChannelInboundHandler {
        typealias InboundIn = WebSocketFrame
        typealias OutboundOut = WebSocketFrame

        private let registry: SessionRegistry
        private let head: HTTPRequestHead
        private var session: ClientSession?
        /// The session's window this connection is: the first, unless it names another.
        private var window = ClientSession.firstWindow
        /// Messages that arrived before the session was attached; `nil` once there's no
        /// session to wait for.
        private var waiting: [String]? = []
        private var isLeaving = false
        /// Whether a trusted proxy's forwarding header had an entry that couldn't be used.
        private var forwardingWasMalformed = false
        /// Whether the server has sent its close frame, and waits for the page's.
        private var isClosing = false

        init(registry: SessionRegistry, head: HTTPRequestHead) {
            self.registry = registry
            self.head = head
        }

        func handlerAdded(context: ChannelHandlerContext) {
            let channel = context.channel
            guard
                registry.admits(
                    origin: head.headers.first(name: "Origin"),
                    host: head.headers.first(name: "Host"))
            else {
                refuse("This page can't open a session on this server.", on: channel)
                return
            }
            let headers = head.headers.map { (name: $0.name, value: $0.value) }
            let resolution = registry.resolveAddress(
                peer: channel.remoteAddress?.ipAddress, headers: headers)
            forwardingWasMalformed = resolution.isMalformed
            let kind = SessionRequest(uri: head.uri)
            var purpose = ServerRequest.Purpose.session
            if case .resume(_, _, _, true) = kind { purpose = .resume }
            let request = ServerRequest(
                uri: head.uri, headers: headers, remoteAddress: resolution.address,
                peerAddress: resolution.peer, purpose: purpose)
            let registry = self.registry
            let promise = channel.eventLoop.makePromise(of: Admission?.self)
            promise.completeWithTask { await registry.admit(request) }
            let handler = NIOLoopBound(self, eventLoop: channel.eventLoop)
            promise.futureResult.whenSuccess { admission in
                handler.value.admit(admission, request: request, kind: kind, on: channel)
            }
        }

        /// Starts or resumes the client's session, once the hook has said who it is.
        private func admit(
            _ admission: Admission?, request: ServerRequest, kind: SessionRequest,
            on channel: any Channel
        ) {
            guard channel.isActive else { return }
            guard let admission else {
                refuse(SessionRegistry.notSignedIn, on: channel)
                return
            }
            let user = admission.user
            let result: Result<ClientSession, Refusal>?
            switch kind {
            case .new:
                result = registry.start(
                    for: user, request: request, on: channel,
                    forwardingWasMalformed: forwardingWasMalformed,
                    suspendPath: admission.suspendPath)
            case .resume(let token, let window, let received, let isResume):
                self.window = window
                result = registry.resume(
                    token, window: window, received: received, isResume: isResume, user: user,
                    request: request, on: channel, suspendPath: admission.suspendPath)
            case .invalid:
                result = nil
            }
            switch result {
            case .success(let session):
                self.session = session
                let waiting = self.waiting ?? []
                self.waiting = nil
                for message in waiting {
                    receive(message, on: channel)
                }
            case .failure(let refusal):
                refuse(refusal.reason, on: channel)
            case nil:
                waiting = nil
                ClientSession.close(channel, reason: nil)
            }
        }

        private func refuse(_ reason: String, on channel: any Channel) {
            waiting = nil
            ClientSession.close(channel, reason: reason, signIn: registry.signInPath(for: reason))
        }

        /// Closes the connection as the WebSocket protocol asks: the reason, then a close frame,
        /// then reading on until the page's close frame comes back, or two seconds pass. Closing
        /// the socket at once, with the page's messages still unread, would reset it, and the
        /// page could lose the reason.
        func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
            guard let closing = event as? SessionClosing else {
                context.fireUserInboundEventTriggered(event)
                return
            }
            guard !isClosing, context.channel.isActive else { return }
            isClosing = true
            waiting = nil
            session = nil
            let channel = context.channel
            ClientSession.writeClosing(closing, to: channel)
            var code = channel.allocator.buffer(capacity: 2)
            code.writeInteger(UInt16(closing.reason == nil ? 1000 : 1008))
            context.writeAndFlush(
                wrapOutboundOut(WebSocketFrame(fin: true, opcode: .connectionClose, data: code)),
                promise: nil)
            channel.eventLoop.scheduleTask(in: .seconds(2)) {
                channel.close(promise: nil)
            }
        }

        private func receive(_ message: String, on channel: any Channel) {
            guard !isClosing else { return }
            guard let session else {
                // A page says hello and little else before it's admitted.
                if let count = waiting?.count, count >= 64 {
                    refuse("This page sent too much at once.", on: channel)
                    return
                }
                waiting?.append(message)
                return
            }
            if !session.receive(message, from: window) {
                // A page sending that fast isn't a person using it.
                StandardError.write(
                    "[Spar] warning: session \(session.description.id) ended: its page sent "
                        + "messages faster than its limit\n")
                self.session = nil
                registry.end(
                    session, reason: "This page sent too much at once, so its session ended.")
            }
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let message = unwrapInboundIn(data)
            switch message.opcode {
            case .text:
                var data = message.unmaskedData
                let text = data.readString(length: data.readableBytes) ?? ""
                receive(text, on: context.channel)
            case .ping:
                let pong = WebSocketFrame(fin: true, opcode: .pong, data: message.unmaskedData)
                context.writeAndFlush(wrapOutboundOut(pong), promise: nil)
            case .connectionClose where isClosing:
                // The page's answer to the server's close frame.
                context.close(promise: nil)
            case .connectionClose:
                // A page that closes normally (1000) or goes away (1001), as closing its tab
                // does, has left on purpose. A dropped connection sends nothing, and a proxy or
                // anything else closing it says something else; their sessions wait for the
                // client to come back.
                var data = message.unmaskedData
                let code = data.readInteger(as: UInt16.self)
                isLeaving = code == 1000 || code == 1001
                let reply = WebSocketFrame(
                    fin: true, opcode: .connectionClose,
                    data: context.channel.allocator.buffer(capacity: 0))
                let channel = context.channel
                context.writeAndFlush(wrapOutboundOut(reply)).whenComplete { _ in
                    channel.close(promise: nil)
                }
            case .binary:
                // The page sends only text; anything else is a client that isn't the renderer.
                context.close(promise: nil)
            default:
                break
            }
        }

        func channelInactive(context: ChannelHandlerContext) {
            waiting = nil
            if let session {
                if isLeaving {
                    // A desktop app's window closing leaves the session to its others; a
                    // connection another has already replaced leaves nothing.
                    if session.detach(context.channel, window: window) != nil {
                        registry.windowLeft(session, window: window)
                    }
                } else {
                    registry.disconnected(session, window: window, from: context.channel)
                }
            }
            session = nil
            context.fireChannelInactive()
        }
    }
#endif
