#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOConcurrencyHelpers
    import NIOCore
    import NIOEmbedded
    import NIOWebSocket
    import SparApp
    import Testing

    @testable import SparServer

    /// What the `suspendPath` hook makes of a user the authentication hook admitted, for each
    /// kind of request, through the registry that decides it.
    @Suite struct SessionSuspendPathTests {
        /// A registry whose hooks the test steers, and the sessions' side of what it started.
        private final class Lab: Sendable {
            let registry: SessionRegistry
            /// What the hook answers now, and how many times it has been asked.
            let answer = NIOLockedValueBox<String?>(nil)
            let asked = NIOLockedValueBox(0)
            /// Whether the authentication hook admits ada.
            let admitsAda = NIOLockedValueBox(true)
            /// The sessions the server ended because their page can't be suspended.
            let outdated = NIOLockedValueBox<[String]>([])
            /// Where the session processes' input goes.
            let records: URL

            init() {
                let records = FileManager.default.temporaryDirectory.appendingPathComponent(
                    "spar-suspend-path-\(UUID().uuidString)")
                self.records = records
                let answer = answer
                let asked = asked
                let admitsAda = admitsAda
                registry = SessionRegistry(
                    launcher: SessionLauncher(
                        executable: URL(fileURLWithPath: "/bin/sh"),
                        arguments: ["-c", "cat >> '\(records.path)'"]),
                    configuration: .init(
                        authenticate: { _ in
                            admitsAda.withLockedValue { $0 }
                                ? ServerUser(id: "ada", name: "Ada") : nil
                        },
                        suspendPath: { _, _ in
                            asked.withLockedValue { $0 += 1 }
                            return answer.withLockedValue { $0 }
                        }),
                    replayLimit: 1 << 20)
            }

            deinit { try? FileManager.default.removeItem(at: records) }

            let request = ServerRequest(uri: "/session", headers: [], remoteAddress: "203.0.113.7")
            let ada = ServerUser(id: "ada", name: "Ada")

            func start(path: String? = nil, on channel: NIOAsyncTestingChannel) throws
                -> ClientSession
            {
                try registry.start(for: ada, request: request, on: channel, suspendPath: path)
                    .get()
            }

            /// Whether the registry still has the session, as a page returning to it finds out.
            func isOpen(_ session: ClientSession) -> Bool {
                registry.resume(
                    session.token, window: "1", received: 0, isResume: false, user: ada,
                    request: request, on: NIOAsyncTestingChannel()) != nil
            }

            /// What the session processes were sent, once it includes `text`.
            func records(including text: String) async -> String {
                var written = ""
                for _ in 0..<200 {
                    written = String(
                        decoding: (try? Data(contentsOf: records)) ?? Data(), as: UTF8.self)
                    if written.contains(text) { break }
                    try? await Task.sleep(for: .milliseconds(25))
                }
                return written
            }
        }

        /// The messages written to a channel so far: a text message as its text, a frame as
        /// `"frame"`.
        private func written(to channel: NIOAsyncTestingChannel) async throws -> [String] {
            var messages: [String] = []
            await channel.testingEventLoop.run()
            while var frame = try await channel.readOutbound(as: WebSocketFrame.self) {
                switch frame.opcode {
                case .text:
                    messages.append(frame.data.readString(length: frame.data.readableBytes) ?? "")
                case .binary:
                    messages.append("frame")
                default:
                    break
                }
            }
            return messages
        }

        private let hello = #"{"t":"hello","protocol":[1,1],"suspend":true}"#
        private let oldHello = #"{"t":"hello","protocol":[1,1]}"#

        @Test func aNewConnectWithAPathStartsSuspendedAndSendsNoFrameBeforeTheSuspend() async throws
        {
            let lab = Lab()
            let channel = NIOAsyncTestingChannel()
            let session = try lab.start(path: "/lock", on: channel)
            #expect(session.isSuspended)
            // What the app sends before its page has said anything, or after, is held.
            session.send(.binary([1]), to: "1")
            #expect(session.receive(hello, from: "1"))
            session.send(.binary([2]), to: "1")
            session.send(.text(#"{"loaded":{}}"#), to: "1")
            #expect(
                try await written(to: channel) == [
                    #"{"session":"\#(session.token)"}"#, #"{"suspend":"\/lock"}"#,
                ])
            // The app's runtime mounts: it is given the page's hello, and nothing else the page
            // sends while suspended.
            #expect(session.receive(#"{"t":"event","h":1}"#, from: "1"))
            let records = await lab.records(including: "hello")
            #expect(records.contains(#"{"t":"hello""#))
            #expect(!records.contains(#"{"t":"event""#))
            // The session is told it is suspended, so its app sees it.
            #expect(records.contains(#"{"suspended":"\/lock"}"#))
            session.end()
        }

        @Test func aNewConnectWithoutAPathStartsAsItDid() async throws {
            let lab = Lab()
            let channel = NIOAsyncTestingChannel()
            let session = try lab.start(on: channel)
            #expect(!session.isSuspended)
            session.send(.binary([1]), to: "1")
            #expect(
                try await written(to: channel) == [#"{"session":"\#(session.token)"}"#, "frame"])
            session.end()
        }

        @Test func aReauthenticationPassSuspendsARunningSession() async throws {
            let lab = Lab()
            let channel = NIOAsyncTestingChannel()
            let session = try lab.start(on: channel)
            #expect(session.receive(hello, from: "1"))
            session.send(.binary([1]), to: "1")
            _ = try await written(to: channel)
            await lab.registry.reauthenticate()
            #expect(!session.isSuspended)
            lab.answer.withLockedValue { $0 = "/lock" }
            await lab.registry.reauthenticate()
            #expect(session.isSuspended)
            #expect(try await written(to: channel) == [#"{"suspend":"\/lock"}"#])
            // From then on nothing reaches the page.
            session.send(.binary([2]), to: "1")
            #expect(try await written(to: channel).isEmpty)
            #expect(await lab.records(including: "suspended").contains(#"{"suspended":"\/lock"}"#))
            session.end()
        }

        @Test func aPassDoesNotEndASuspendedSessionAndItKeepsItsPath() async throws {
            let lab = Lab()
            let channel = NIOAsyncTestingChannel()
            lab.answer.withLockedValue { $0 = "/lock" }
            let session = try lab.start(path: "/lock", on: channel)
            _ = try await written(to: channel)
            lab.answer.withLockedValue { $0 = "/other" }
            await lab.registry.reauthenticate()
            await lab.registry.reauthenticate()
            #expect(lab.isOpen(session))
            #expect(session.isSuspended)
            // A page that returns is sent the path the session was suspended at.
            let back = NIOAsyncTestingChannel()
            #expect(
                session.reattach(
                    back, window: "1", received: 0, isResume: false, request: lab.request))
            #expect(try await written(to: back) == [#"{"suspend":"\/lock"}"#])
            // The hook saying nothing leaves it suspended, until its page resumes.
            lab.answer.withLockedValue { $0 = nil }
            await lab.registry.reauthenticate()
            #expect(lab.isOpen(session))
            #expect(session.isSuspended)
            session.end()
        }

        @Test func aPassStillEndsASessionWhoseUserIsRefused() async throws {
            let lab = Lab()
            let session = try lab.start(on: NIOAsyncTestingChannel())
            lab.answer.withLockedValue { $0 = "/lock" }
            lab.admitsAda.withLockedValue { $0 = false }
            let before = lab.asked.withLockedValue { $0 }
            await lab.registry.reauthenticate()
            #expect(!lab.isOpen(session))
            // The hook is asked only for a user the authentication hook admitted.
            #expect(lab.asked.withLockedValue { $0 } == before)
            session.end()
        }

        @Test func aReconnectOfARunningSessionIsSuspendedBeforeItIsSentAnything() async throws {
            let lab = Lab()
            let session = try lab.start(on: NIOAsyncTestingChannel())
            #expect(session.receive(hello, from: "1"))
            session.send(.binary([1]), to: "1")
            let back = NIOAsyncTestingChannel()
            let result = lab.registry.resume(
                session.token, window: "1", received: 0, isResume: false, user: lab.ada,
                request: lab.request, on: back, suspendPath: "/lock")
            guard case .success = try #require(result) else {
                Issue.record("the reconnect was refused")
                return
            }
            #expect(session.isSuspended)
            // Not the frame it missed.
            #expect(try await written(to: back) == [#"{"suspend":"\/lock"}"#])
            session.end()
        }

        @Test func aResumeIsRefusedWhileTheHookGivesAPathAndAdmittedOnceItDoesNot() async throws {
            let lab = Lab()
            lab.answer.withLockedValue { $0 = "/lock" }
            let session = try lab.start(path: "/lock", on: NIOAsyncTestingChannel())
            let channel = NIOAsyncTestingChannel()
            func resume(path: String?) -> Result<ClientSession, Refusal>? {
                lab.registry.resume(
                    session.token, window: "1", received: 0, isResume: true, user: lab.ada,
                    request: ServerRequest(
                        uri: "/session", headers: [], remoteAddress: nil, purpose: .resume),
                    on: channel, suspendPath: path)
            }
            guard case .failure(let refusal) = try #require(resume(path: "/lock")) else {
                Issue.record("the resume was admitted")
                return
            }
            #expect(refusal == Refusal(SessionRegistry.locked))
            #expect(session.isSuspended)
            #expect(try await written(to: channel).isEmpty)
            // The hook's own answer, for the resume request, is what decides.
            let admission = await lab.registry.admit(
                ServerRequest(uri: "/session", headers: [], remoteAddress: nil, purpose: .resume))
            #expect(admission?.suspendPath == "/lock")
            lab.answer.withLockedValue { $0 = nil }
            let unlocked = await lab.registry.admit(
                ServerRequest(uri: "/session", headers: [], remoteAddress: nil, purpose: .resume))
            #expect(unlocked?.suspendPath == nil)
            guard case .success = try #require(resume(path: unlocked?.suspendPath)) else {
                Issue.record("the resume was refused")
                return
            }
            #expect(!session.isSuspended)
            #expect(try await written(to: channel).first == #"{"resume":{"received":0}}"#)
            session.end()
        }

        @Test func aPathThatIsntLocalIsReportedAndTreatedAsNone() async {
            let lab = Lab()
            let request = ServerRequest(uri: "/session", headers: [], remoteAddress: nil)
            for bad in ["//evil.example/x", "https://evil.example/", "/a\\b", "lock", ""] {
                lab.answer.withLockedValue { $0 = bad }
                let admission = await lab.registry.admit(request)
                #expect(admission?.user == lab.ada, "\(bad)")
                #expect(admission?.suspendPath == nil, "\(bad)")
            }
            lab.answer.withLockedValue { $0 = "/lock?from=app" }
            #expect(await lab.registry.admit(request)?.suspendPath == "/lock?from=app")
        }

        @Test func theHookIsNotAskedForAUserTheAuthenticationRefused() async {
            let lab = Lab()
            lab.admitsAda.withLockedValue { $0 = false }
            lab.answer.withLockedValue { $0 = "/lock" }
            let request = ServerRequest(
                uri: "/", headers: [], remoteAddress: nil, purpose: .page)
            #expect(await lab.registry.admit(request) == nil)
            #expect(lab.asked.withLockedValue { $0 } == 0)
            lab.admitsAda.withLockedValue { $0 = true }
            // A page request is asked too, and the page is served whatever the answer.
            #expect(await lab.registry.admit(request)?.user == lab.ada)
            #expect(lab.asked.withLockedValue { $0 } == 1)
        }

        @Test func aPageThatCantSuspendEndsTheSessionTheHookSuspended() throws {
            // At a new connection, once its hello says so.
            let lab = Lab()
            let ended = NIOLockedValueBox(0)
            let started = try ClientSession(
                SessionLauncher(
                    executable: URL(fileURLWithPath: "/bin/sh"),
                    arguments: ["-c", "cat >/dev/null"]),
                token: "t", description: ServerSession(id: "a", user: lab.ada, client: .browser),
                request: lab.request, limits: SparServer.Limits(), replayLimit: 1 << 20,
                endSessions: { _ in }, outdatedPage: { _ in ended.withLockedValue { $0 += 1 } },
                ended: { _ in })
            started.suspend(toPath: "/lock", startsSuspended: true)
            #expect(ended.withLockedValue { $0 } == 0)
            #expect(started.receive(oldHello, from: "1"))
            #expect(ended.withLockedValue { $0 } == 1)
            started.end()

            // For a running session, when the hook asks to suspend it.
            let running = try ClientSession(
                SessionLauncher(
                    executable: URL(fileURLWithPath: "/bin/sh"),
                    arguments: ["-c", "cat >/dev/null"]),
                token: "u", description: ServerSession(id: "b", user: lab.ada, client: .browser),
                request: lab.request, limits: SparServer.Limits(), replayLimit: 1 << 20,
                endSessions: { _ in }, outdatedPage: { _ in ended.withLockedValue { $0 += 1 } },
                ended: { _ in })
            #expect(running.receive(oldHello, from: "1"))
            #expect(running.suspend(toPath: "/lock") == .outdated)
            #expect(ended.withLockedValue { $0 } == 2)
            #expect(!running.isSuspended)
            running.end()
        }

        @Test func aReconnectOfAPageThatCantSuspendIsToldSoAndNotSuspended() throws {
            let lab = Lab()
            let session = try lab.start(on: NIOAsyncTestingChannel())
            #expect(session.receive(oldHello, from: "1"))
            let result = lab.registry.resume(
                session.token, window: "1", received: 0, isResume: false, user: lab.ada,
                request: lab.request, on: NIOAsyncTestingChannel(), suspendPath: "/lock")
            guard case .failure(let refusal) = try #require(result) else {
                Issue.record("the reconnect was admitted")
                return
            }
            #expect(refusal == Refusal(SessionRegistry.outdatedPage))
            #expect(!lab.isOpen(session))
        }
    }

    /// What a session process makes of the supervisor suspending it.
    @MainActor
    @Suite(.serialized) struct SessionSuspendedByServerTests {
        @Test func aSuspensionTheServerStartsReachesTheApp() {
            ServerSession.connection.isSuspended = false
            defer { ServerSession.connection.isSuspended = false }
            let session = ServerSession(
                id: "abc", user: ServerUser(id: "u", name: "U"), client: .browser)
            #expect(!session.isSuspended)
            SessionProcess.supervisorSays(SessionSuspended(suspended: "/lock").json)
            #expect(session.isSuspended)
            #expect(SessionSuspended(suspended: "/lock").json == #"{"suspended":"\/lock"}"#)
        }
    }
#endif
