#if !os(WASI) && !os(Windows)
    import Foundation
    import SparApp
    import Testing

    @testable import SparServer

    /// What a session may ask when it suspends.
    @MainActor
    @Suite(.serialized) struct SessionSuspendTests {
        @Test func aGoodPathReachesTheServerOnceAndABadOneDoesNot() {
            var asked: [String] = []
            ServerSession.suspendTo = { asked.append($0) }
            ServerSession.connection.isSuspended = false
            defer {
                ServerSession.suspendTo = nil
                ServerSession.connection.isSuspended = false
            }
            ServerSession.suspend(toPath: "//evil.example")
            ServerSession.suspend(toPath: "https://evil.example/")
            ServerSession.suspend(toPath: "/a\\b")
            #expect(asked.isEmpty)
            #expect(!ServerSession.connection.isSuspended)
            ServerSession.suspend(toPath: "/lock/?from=app")
            // Suspended already: nothing more goes to the server.
            ServerSession.suspend(toPath: "/other")
            #expect(asked == ["/lock/?from=app"])
            #expect(ServerSession.connection.isSuspended)
        }

        @Test func outsideAServerItDoesNothing() {
            ServerSession.suspendTo = nil
            ServerSession.connection.isSuspended = false
            ServerSession.suspend(toPath: "/lock/")
            #expect(!ServerSession.connection.isSuspended)
        }

        @Test func aReconnectToResumeAsksWithTheResumeFlagAndPurpose() {
            let token = SessionRegistry.newToken()
            #expect(
                SessionRequest(uri: "/session?session=\(token)&received=3&resume=1")
                    == .resume(token: token, window: "1", received: 3, isResume: true))
            #expect(
                SessionRequest(uri: "/session?session=\(token)&received=3&resume=0")
                    == .resume(token: token, window: "1", received: 3, isResume: false))
            #expect(SparServer.Limits().suspendTime == .seconds(8 * 60 * 60))
            #expect(ServerRequest.Purpose.resume != .session)
        }
    }
#endif
