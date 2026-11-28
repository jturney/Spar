#if !os(WASI) && !os(Windows)
    import Testing

    @testable import SparServer

    /// What lets a client that lost its connection come back to its session: the frames the
    /// session keeps, and what the client asks for when it returns.
    @Suite struct SessionResumeTests {
        @Test func theLogReplaysTheFramesAfterThoseTheClientHas() {
            var log = ReplayLog(byteLimit: 1000)
            for byte in UInt8(1)...4 {
                log.append([byte])
            }
            #expect(log.sent == 4)
            #expect(log.frames(after: 4) == [])
            #expect(log.frames(after: 2) == [[3], [4]])
            #expect(log.frames(after: 0) == [[1], [2], [3], [4]])
        }

        @Test func theLogKeepsItsLatestFramesUpToItsLimitAndAlwaysTheLastOne() {
            var log = ReplayLog(byteLimit: 10)
            log.append(Array(repeating: 1, count: 6))
            log.append(Array(repeating: 2, count: 6))
            // The first frame was dropped to make room, so a client without it can't resume.
            #expect(log.frames(after: 0) == nil)
            #expect(log.frames(after: 1) == [Array(repeating: 2, count: 6)])
            log.append(Array(repeating: 3, count: 20))
            #expect(log.frames(after: 2) == [Array(repeating: 3, count: 20)])
        }

        @Test func aClientClaimingFramesNeverSentCantResume() {
            var log = ReplayLog(byteLimit: 100)
            log.append([1])
            #expect(log.frames(after: 2) == nil)
        }

        @Test func aRequestIsNewOrAReturnWithAValidTokenAndCount() {
            let token = SessionRegistry.newToken()
            #expect(SessionRegistry.isToken(token))
            #expect(SessionRegistry.newToken() != token)
            #expect(SessionRequest(uri: "/session") == .new)
            #expect(
                SessionRequest(uri: "/session?session=\(token)&received=12")
                    == .resume(token: token, received: 12))
            for uri in [
                "/session?session=\(token)",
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
