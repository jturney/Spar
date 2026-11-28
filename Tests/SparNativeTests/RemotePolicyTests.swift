#if !os(WASI)
    import Foundation
    import Testing

    @testable import SparNative

    /// Where a desktop app whose page comes from a server lets its web view go.
    @Suite struct RemotePolicyTests {
        private let policy = RemotePolicy(
            server: URL(string: "https://stations.example/")!,
            allowedOrigins: ["https://LOGIN.example:443", "http://127.0.0.1:9000"])

        private func decide(_ url: String) -> RemotePolicy.Decision {
            policy.decide(URL(string: url))
        }

        @Test func theServersPagesAndSignInPagesLoadInTheWindow() {
            #expect(decide("https://stations.example/") == .allow)
            #expect(decide("https://stations.example:443/#/station/3") == .allow)
            #expect(decide("HTTPS://Stations.Example/session") == .allow)
            #expect(decide("https://login.example/authorize?client=spar") == .allow)
            #expect(decide("http://127.0.0.1:9000/callback") == .allow)
            #expect(decide("about:blank") == .allow)
        }

        @Test func otherWebPagesOpenInTheBrowser() {
            #expect(decide("https://docs.example/help") == .openOutside)
            #expect(decide("http://stations.example/") == .openOutside)
            #expect(decide("https://stations.example:8443/") == .openOutside)
            #expect(decide("https://stations.example.evil.example/") == .openOutside)
            #expect(decide("mailto:help@stations.example") == .openOutside)
        }

        @Test func anythingElseIsRefused() {
            #expect(decide("file:///etc/passwd") == .refuse)
            #expect(decide("javascript:alert(1)") == .refuse)
            #expect(decide("app://spar/index.html") == .refuse)
            #expect(decide("x-custom:open") == .refuse)
            #expect(policy.decide(nil) == .refuse)
        }

        @Test func theUnreachablePageNamesTheAppAndServerAndTriesAgain() {
            let page = RemotePolicy.unreachablePage(
                app: "Field <Stations>", server: URL(string: "https://stations.example/")!,
                problem: "the connection was refused")
            #expect(page.contains("Can't reach Field &lt;Stations&gt;"))
            #expect(page.contains("runs on stations.example, which didn't answer"))
            #expect(
                page.contains(
                    #"<a class="spar-button" href="https://stations.example/">Try Again</a>"#))
            #expect(page.contains("the connection was refused"))
            #expect(page.contains("--spar-color-bg"), "it has Spar's styles")
        }
    }
#endif
