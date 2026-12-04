#if !os(WASI) && !os(Windows)
    import Foundation
    import SparApp
    import Testing

    /// What a session may ask its first window's page to go to.
    @MainActor
    @Suite(.serialized) struct SessionNavigateTests {
        @Test func aPathOnTheServersOwnOriginIsAccepted() {
            for path in [
                "/", "/sign-out", "/a/b?c=d", "/a?next=http://other.example/x", "/a%20b",
                "/a.b-c_d~e",
            ] {
                #expect(ServerSession.isSameOriginPath(path), "\(path)")
            }
        }

        @Test func anyOtherPathIsRefused() {
            for path in [
                "", "a", "//evil.example", "//", "///x", "/\\evil.example", "/a\\b", "/a//b",
                "https://evil.example/", "javascript:alert(1)", "/a b", "/a\nb", "/a\tb", " /a",
                "/a\u{7F}", "/" + String(repeating: "a", count: 2048),
            ] {
                #expect(!ServerSession.isSameOriginPath(path), "\(path)")
            }
        }

        @Test func aGoodPathReachesTheServerAndABadOneDoesNot() {
            var asked: [String] = []
            ServerSession.navigateTo = { asked.append($0) }
            defer { ServerSession.navigateTo = nil }
            ServerSession.navigate(toPath: "/sign-out")
            ServerSession.navigate(toPath: "//evil.example")
            ServerSession.navigate(toPath: "https://evil.example/")
            ServerSession.navigate(toPath: "/a\\b")
            ServerSession.navigate(toPath: "/out?x=1")
            #expect(asked == ["/sign-out", "/out?x=1"])
        }

        @Test func outsideAServerItDoesNothing() {
            ServerSession.navigateTo = nil
            ServerSession.navigate(toPath: "/sign-out")
        }
    }
#endif
