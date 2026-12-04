#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOCore
    import NIOEmbedded
    import Observation
    import SparApp
    import Testing

    @testable import SparServer

    /// How a session learns its client's address: at start, and when the client comes back from
    /// another one. The session's address is one per process, so these run one at a time.
    @MainActor @Suite(.serialized) struct SessionAddressTests {
        private let session = ServerSession(
            id: "abc", user: ServerUser(id: "u", name: "U"), client: .browser)

        @Test func theStartCarriesTheSessionAndItsAddress() throws {
            let start = SessionStart(session: session, remoteAddress: "203.0.113.7")
            let decoded = try #require(SessionStart(json: start.json))
            #expect(decoded == start)
            #expect(decoded.remoteAddress == "203.0.113.7")
            let anonymous = try #require(
                SessionStart(json: SessionStart(session: session, remoteAddress: nil).json))
            #expect(anonymous.remoteAddress == nil)
            #expect(anonymous.session == session)
            // The address is optional in the JSON.
            let bare = try #require(
                SessionStart(
                    json: #"{"session":{"id":"abc","user":{"id":"u"},"client":"browser"}}"#))
            #expect(bare.remoteAddress == nil)
            #expect(SessionStart(json: "{}") == nil)
        }

        @Test func aNoticeIsAnInfoRecordHoldingTheAddressOrNull() throws {
            #expect(AddressNotice.json("203.0.113.7") == #"{"remoteAddress":"203.0.113.7"}"#)
            #expect(AddressNotice.json("2001:db8::7") == #"{"remoteAddress":"2001:db8::7"}"#)
            #expect(AddressNotice.json(nil) == #"{"remoteAddress":null}"#)
            for address in ["203.0.113.7", nil] {
                let object =
                    try JSONSerialization.jsonObject(
                        with: Data(AddressNotice.json(address).utf8)) as? [String: Any]
                let notice = try #require(object)
                #expect(AddressNotice.address(in: notice) == .some(address))
            }
            #expect(AddressNotice.address(in: ["windowReturned": "1"]) == nil)
        }

        @Test func theSessionProcessSetsTheAddressFromANotice() {
            ServerSession.connection.address = nil
            SessionProcess.supervisorSays(#"{"remoteAddress":"198.51.100.2"}"#)
            #expect(session.remoteAddress == "198.51.100.2")
            SessionProcess.supervisorSays(#"{"remoteAddress":null}"#)
            #expect(session.remoteAddress == nil)
            SessionProcess.supervisorSays(#"{"remoteAddress":"198.51.100.3"}"#)
            // Other notices, and text that isn't one, leave it.
            SessionProcess.supervisorSays(#"{"windowReturned":"1"}"#)
            SessionProcess.supervisorSays("not json")
            SessionProcess.supervisorSays(#"{"remoteAddress":7}"#)
            #expect(session.remoteAddress == nil)
            ServerSession.connection.address = nil
        }

        @Test func aChangeOfAddressFiresObservationTracking() {
            ServerSession.connection.address = "203.0.113.7"
            let fired = Fired()
            withObservationTracking {
                _ = session.remoteAddress
            } onChange: {
                MainActor.assumeIsolated { fired.count += 1 }
            }
            SessionProcess.supervisorSays(#"{"remoteAddress":"198.51.100.2"}"#)
            #expect(fired.count == 1)
            #expect(session.remoteAddress == "198.51.100.2")
            ServerSession.connection.address = nil
        }

        @Test func theAddressDoesNotChangeWhatASessionIs() {
            ServerSession.connection.address = "203.0.113.7"
            let before = session
            ServerSession.connection.address = "198.51.100.2"
            #expect(before == session)
            #expect(before.hashValue == session.hashValue)
            ServerSession.connection.address = nil
        }

        @Test func aReturnFromAnotherAddressTellsTheSessionBeforeTheWindowReturns() async throws {
            let output = FileManager.default.temporaryDirectory.appendingPathComponent(
                "spar-address-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: output) }
            let client = try ClientSession(
                SessionLauncher(
                    executable: URL(fileURLWithPath: "/bin/sh"),
                    arguments: ["-c", "cat > '\(output.path)'"]),
                token: "token", description: session,
                request: ServerRequest(uri: "/session", headers: [], remoteAddress: "203.0.113.7"),
                limits: SparServer.Limits(), replayLimit: 1 << 20, endSessions: { _ in },
                outdatedPage: { _ in }, ended: { _ in })
            func reattach(_ address: String?) -> Bool {
                client.reattach(
                    EmbeddedChannel(), window: "1", received: 0,
                    request: ServerRequest(uri: "/session", headers: [], remoteAddress: address))
            }
            // The same address sends only the window's return; another sends the address first.
            #expect(reattach("203.0.113.7"))
            #expect(reattach("198.51.100.2"))
            #expect(reattach("198.51.100.2"))
            #expect(reattach(nil))
            #expect(client.request.remoteAddress == nil)

            var text = ""
            for _ in 0..<200 {
                text = String(decoding: (try? Data(contentsOf: output)) ?? Data(), as: UTF8.self)
                if text.components(separatedBy: "windowReturned").count > 4 { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            let notices = text.components(separatedBy: "{\"").dropFirst().map {
                String($0.prefix { $0 != "}" })
            }
            #expect(
                notices == [
                    #"windowReturned":"1""#, #"remoteAddress":"198.51.100.2""#,
                    #"windowReturned":"1""#, #"windowReturned":"1""#, #"remoteAddress":null"#,
                    #"windowReturned":"1""#,
                ])
            client.end()
        }
    }

    @MainActor private final class Fired {
        var count = 0
    }
#endif
