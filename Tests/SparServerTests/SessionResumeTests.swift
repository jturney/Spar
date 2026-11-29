#if !os(WASI) && !os(Windows)
    import Testing

    @testable import SparServer

    /// What lets a client that lost its connection come back to its session: the frames the
    /// session keeps, and what the client asks for when it returns.
    @Suite struct SessionResumeTests {
        @Test func theLogReplaysTheMessagesAfterThoseTheClientHas() {
            var log = ReplayLog(byteLimit: 1000)
            log.append(.binary([1]))
            log.append(.text(#"{"loaded":{}}"#))
            log.append(.binary([3]))
            log.append(.binary([4]))
            #expect(log.sent == 4)
            #expect(log.messages(after: 4) == [])
            #expect(log.messages(after: 2) == [.binary([3]), .binary([4])])
            #expect(
                log.messages(after: 0)
                    == [.binary([1]), .text(#"{"loaded":{}}"#), .binary([3]), .binary([4])])
        }

        @Test func theLogKeepsItsLatestFramesUpToItsLimitAndAlwaysTheLastOne() {
            var log = ReplayLog(byteLimit: 10)
            log.append(.binary(Array(repeating: 1, count: 6)))
            log.append(.binary(Array(repeating: 2, count: 6)))
            // The first frame was dropped to make room, so a client without it can't resume.
            #expect(log.messages(after: 0) == nil)
            #expect(log.messages(after: 1) == [.binary(Array(repeating: 2, count: 6))])
            log.append(.text(String(repeating: "x", count: 20)))
            #expect(log.messages(after: 2) == [.text(String(repeating: "x", count: 20))])
        }

        @Test func aClientClaimingFramesNeverSentCantResume() {
            var log = ReplayLog(byteLimit: 100)
            log.append(.binary([1]))
            #expect(log.messages(after: 2) == nil)
        }

        @Test func aRequestIsNewOrAReturnWithAValidTokenAndCount() {
            let token = SessionRegistry.newToken()
            #expect(SessionRegistry.isToken(token))
            #expect(SessionRegistry.newToken() != token)
            #expect(SessionRequest(uri: "/session") == .new)
            #expect(
                SessionRequest(uri: "/session?session=\(token)&received=12")
                    == .resume(token: token, window: "1", received: 12))
            // A desktop app's other windows join and return by their ids.
            #expect(
                SessionRequest(uri: "/session?session=\(token)&window=7&received=0")
                    == .resume(token: token, window: "7", received: 0))
            for uri in [
                "/session?session=\(token)",
                "/session?window=2",
                "/session?session=\(token)&window=&received=0",
                "/session?session=\(token)&window=two&received=0",
                "/session?session=\(token)&window=1234567&received=0",
                "/session?session=\(token)&window=-1&received=0",
                "/session?received=3",
                "/session?session=\(token)&received=-1",
                "/session?session=\(token)&received=many",
                "/session?session=NOTATOKEN&received=0",
                "/session?session=\(token.uppercased())&received=0",
            ] {
                #expect(SessionRequest(uri: uri) == .invalid, "\(uri)")
            }
        }
    }
#endif
