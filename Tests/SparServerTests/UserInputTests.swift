#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOCore
    import NIOEmbedded
    import Observation
    import SparApp
    import Testing

    @testable import SparServer

    /// Which messages from a page count as the user's input, and how the supervisor and the
    /// session record it.
    @MainActor @Suite(.serialized) struct UserInputTests {
        private let session = ServerSession(
            id: "abc", user: ServerUser(id: "u", name: "U"), client: .browser)

        private func event(_ kind: String) -> String {
            #"{"t":"event","h":42,"kind":"\#(kind)"}"#
        }

        @Test func theKindsThatCountAreThoseOnlyAUserProduces() {
            let counted = [
                "click", "dblclick", "contextmenu", "pointerdown", "keydown", "input",
                "beforeinput", "change", "submit", "paste", "cut", "wheel", "spar-dragstart",
                "spar-drop",
            ]
            let uncounted = [
                "scroll", "pointerenter", "pointerleave", "pointermove", "hover", "focus", "blur",
                "keyup", "popstate", "sizes", "left", "hello", "end", "error", "spar-dragenter",
                "spar-dragleave", "spar-dragend", "spar-other", "Click", "click ", "clicks", "",
            ]
            #expect(UserInput.countedKinds == Set(counted))
            for kind in counted {
                #expect(UserInput.counts(kind: kind), "\(kind)")
                #expect(UserInput.counts(message: event(kind)), "\(kind)")
            }
            for kind in uncounted {
                #expect(!UserInput.counts(kind: kind), "\(kind)")
                #expect(!UserInput.counts(message: event(kind)), "\(kind)")
            }
        }

        @Test func aMessageIsReadWithoutParsingIt() {
            // The renderer's own forms, with fields after the kind.
            #expect(
                UserInput.counts(
                    message: #"{"t":"event","h":43,"kind":"input","value":"12,500","seq":7}"#))
            #expect(
                UserInput.counts(
                    message:
                        #"{"t":"event","h":44,"kind":"keydown","key":"Enter","mods":["meta"]}"#))
            #expect(
                UserInput.counts(
                    message: #"{"t":"event","h":46,"kind":"spar-drop","x":12.5,"y":40}"#))
            // A handler the session doesn't know still counts: the supervisor doesn't know them.
            #expect(UserInput.counts(message: #"{"t":"event","h":999999,"kind":"click"}"#))
            // Other messages from the page don't.
            for message in [
                #"{"t":"hello","protocol":[2,5],"plugins":[],"platform":"apple","kind":"click"}"#,
                #"{"t":"sizes","sizes":[{"h":45,"width":320.5,"height":200}]}"#,
                #"{"t":"left","nodes":[12,40]}"#, #"{"t":"end"}"#,
                #"{"t":"error","code":"unknownOp","offset":312,"detail":"click"}"#,
                #"{"fileRead":"{\"kind\":\"click\"}"}"#,
                #"{"desktop":{"key":true}}"#, #"{"desktop":{"hello":{"version":1}}}"#,
                #"{"load":"click"}"#, #"{"instance":"s","message":"{\"t\":\"event\"}"}"#,
            ] {
                #expect(!UserInput.counts(message: message), "\(message)")
            }
            // A kind that isn't plainly there, or is escaped or cut off, doesn't count.
            let longHandler = String(repeating: "1", count: 200)
            for message in [
                "", "{", "not json", #"{"t":"event","h":1}"#,
                #"{"t":"event","h":1,"kind":"cl\"# + #"u0069ck"}"#,
                #"{"t":"event","h":1,"kind":"click"#,
                #"{"t":"event","kind":"click","h":1}"#, #"{"kind":"click","t":"event","h":1}"#,
                #"{"t":"event","h":1,"value":"\",\"kind\":\"click\"","kind":"focus"}"#,
                #"{"t":"event","h":1,"kind":null}"#, #"{"t":"event","h":1,"kind":7}"#,
                #"{"t":"event","h":\#(longHandler),"kind":"click"}"#,
            ] {
                #expect(!UserInput.counts(message: message), "\(message)")
            }
        }

        @Test func aMenuCommandCountsAndOtherDesktopMessagesDont() {
            #expect(UserInput.counts(message: #"{"desktop":{"command":"find"}}"#))
            #expect(!UserInput.counts(message: #"{"desktop":{"key":true}}"#))
            #expect(!UserInput.counts(message: #"{"desktop":{"key":false}}"#))
            #expect(!UserInput.counts(message: #"{"desktop":{"command":7}}"#))
        }

        // MARK: The session

        @Test func aMessageTheSessionProcessReceivesSetsTheSessionsTime() {
            ServerSession.connection.lastUserInput = nil
            defer { ServerSession.connection.lastUserInput = nil }
            #expect(session.lastUserInput == nil)
            for text in [
                event("pointerenter"), event("focus"), event("scroll"),
                #"{"t":"sizes","sizes":[]}"#, #"{"t":"left","nodes":[]}"#,
                #"{"fileRead":"x"}"#, #"{"desktop":{"key":true}}"#,
            ] {
                SessionProcess.recordUserInput(in: text)
            }
            #expect(session.lastUserInput == nil)
            let before = Date()
            SessionProcess.recordUserInput(in: event("click"))
            let first = session.lastUserInput
            #expect((first ?? .distantPast) >= before)
            SessionProcess.recordUserInput(in: event("pointermove"))
            #expect(session.lastUserInput == first)
            SessionProcess.recordUserInput(in: #"{"desktop":{"command":"find"}}"#)
            #expect((session.lastUserInput ?? .distantPast) >= (first ?? .distantFuture))
        }

        @Test func aChangeOfTheTimeFiresObservationTracking() {
            ServerSession.connection.lastUserInput = nil
            defer { ServerSession.connection.lastUserInput = nil }
            let fired = Fired()
            withObservationTracking {
                _ = session.lastUserInput
            } onChange: {
                MainActor.assumeIsolated { fired.count += 1 }
            }
            SessionProcess.recordUserInput(in: event("focus"))
            #expect(fired.count == 0)
            SessionProcess.recordUserInput(in: event("click"))
            #expect(fired.count == 1)
            #expect(session.lastUserInput != nil)
        }

        @Test func theTimeDoesNotChangeWhatASessionIs() {
            ServerSession.connection.lastUserInput = nil
            defer { ServerSession.connection.lastUserInput = nil }
            let before = session
            SessionProcess.recordUserInput(in: event("click"))
            #expect(before == session)
            #expect(before.hashValue == session.hashValue)
        }

        // MARK: The supervisor

        /// A session whose process is `cat`, which keeps what the supervisor sends it; with
        /// `window`, it first asks the supervisor to expect a second window, as a desktop app's
        /// session would.
        private func makeClient(
            _ output: URL, window: Bool = false, limits: SparServer.Limits = SparServer.Limits()
        ) throws -> ClientSession {
            let open = #"printf '\001\022\000\000\000{"openWindow":"2"}'; "#
            return try ClientSession(
                SessionLauncher(
                    executable: URL(fileURLWithPath: "/bin/sh"),
                    arguments: ["-c", (window ? open : "") + "cat > '\(output.path)'"]),
                token: "token", description: session,
                request: ServerRequest(uri: "/session", headers: [], remoteAddress: nil),
                limits: limits, replayLimit: 1 << 20, endSessions: { _ in },
                outdatedPage: { _ in }, ended: { _ in })
        }

        private func temporaryFile() -> URL {
            FileManager.default.temporaryDirectory.appendingPathComponent(
                "spar-input-\(UUID().uuidString)")
        }

        @Test func aSessionHasNoTimeUntilItsUserDoesSomething() throws {
            let output = temporaryFile()
            defer { try? FileManager.default.removeItem(at: output) }
            let client = try makeClient(output)
            defer { client.end() }
            #expect(client.lastUserInput == nil)
            for text in [
                event("pointerenter"), event("pointerleave"), event("focus"), event("scroll"),
                #"{"t":"sizes","sizes":[{"h":45,"width":320.5,"height":200}]}"#,
                #"{"t":"left","nodes":[12]}"#, #"{"t":"hello","protocol":[2,5]}"#,
                #"{"t":"end"}"#, #"{"fileRead":"{\"id\":1,\"bytes\":\"YQ==\"}"}"#,
                #"{"desktop":{"key":true}}"#,
            ] {
                #expect(client.receive(text, from: "1"))
            }
            #expect(client.lastUserInput == nil)
            let before = Date()
            #expect(client.receive(event("click"), from: "1"))
            let first = try #require(client.lastUserInput)
            #expect(first >= before)
            // A message that doesn't count leaves the time as it was.
            #expect(client.receive(event("pointerenter"), from: "1"))
            #expect(client.receive(#"{"t":"sizes","sizes":[]}"#, from: "1"))
            #expect(client.lastUserInput == first)
        }

        @Test func aClickInEitherWindowSetsTheSessionsTime() async throws {
            let output = temporaryFile()
            defer { try? FileManager.default.removeItem(at: output) }
            let client = try makeClient(output, window: true)
            defer { client.end() }
            // The session opens a window for the supervisor to expect.
            var expected = false
            for _ in 0..<200 where !expected {
                expected = client.reattach(
                    EmbeddedChannel(), window: "2", received: 0,
                    request: ServerRequest(uri: "/session", headers: [], remoteAddress: nil))
                if !expected { try await Task.sleep(for: .milliseconds(25)) }
            }
            try #require(expected)
            #expect(client.receive(event("pointerenter"), from: "2"))
            #expect(client.lastUserInput == nil)
            #expect(client.receive(event("click"), from: "2"))
            let second = try #require(client.lastUserInput)
            #expect(client.receive(event("keydown"), from: "1"))
            let first = try #require(client.lastUserInput)
            #expect(first >= second)
            #expect(client.receive(#"{"desktop":{"command":"find"}}"#, from: "2"))
            #expect(try #require(client.lastUserInput) >= first)
        }

        @Test func aReconnectLeavesTheTimeAsItWas() throws {
            let output = temporaryFile()
            defer { try? FileManager.default.removeItem(at: output) }
            let client = try makeClient(output)
            defer { client.end() }
            func reattach() -> Bool {
                client.reattach(
                    EmbeddedChannel(), window: "1", received: 0,
                    request: ServerRequest(uri: "/session", headers: [], remoteAddress: nil))
            }
            // Before any input, a reconnect gives none.
            #expect(reattach())
            #expect(client.lastUserInput == nil)
            #expect(client.receive(event("click"), from: "1"))
            let time = try #require(client.lastUserInput)
            #expect(reattach())
            #expect(client.lastUserInput == time)
            // The request a reconnect replaces it with has no time of its own.
            #expect(client.request.lastUserInput == nil)
        }

        @Test func aMessageOverTheRateIsNotInput() throws {
            let output = temporaryFile()
            defer { try? FileManager.default.removeItem(at: output) }
            var limits = SparServer.Limits()
            limits.messagesPerSecond = 1
            limits.messageBurst = 1
            let client = try makeClient(output, limits: limits)
            defer { client.end() }
            #expect(client.receive(event("pointerenter"), from: "1"))
            #expect(!client.receive(event("click"), from: "1"))
            #expect(client.lastUserInput == nil)
        }
    }

    @MainActor private final class Fired {
        var count = 0
    }
#endif
