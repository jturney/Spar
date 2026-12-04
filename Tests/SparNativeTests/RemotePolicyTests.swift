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

        @Test func aClosureAppsUnreachablePageRunsTheClosureAgain() {
            let page = RemotePolicy.unreachablePage(
                app: "Library", server: URL(string: "http://127.0.0.1:5123/")!,
                problem: "the connection was refused", retriesClosure: true)
            #expect(
                page.contains(#"<a class="spar-button" href="spar-remote:retry">Try Again</a>"#))
            #expect(!page.contains(#"href="http://127.0.0.1:5123/""#))
        }

        @Test func theStartingPageShowsTheSpinnerAndFadesIn() {
            let page = RemotePolicy.startingPage(app: "Field <Stations>")
            #expect(page.contains("Starting Field &lt;Stations&gt;…"))
            #expect(!page.contains("<Stations>"))
            #expect(
                page.contains(
                    #"class="spar-progress spar-progress-circular spar-progress-indeterminate""#))
            #expect(page.contains(#"<circle class="spar-progress-circle-fill""#))
            #expect(page.contains("--spar-color-bg"), "it has Spar's styles")
            // It fades in only after a quarter of a second, at the theme's pace.
            #expect(page.contains("var(--spar-duration-fast) var(--spar-easing-standard) 250ms"))
            #expect(!page.contains("<a "), "it has no buttons")
        }

        @Test func theCantStartPageSaysWhyAndTriesAgainThroughTheShell() {
            let page = RemotePolicy.cantStartPage(
                app: "Field <Stations>", problem: "port \"5123\" is <taken>")
            #expect(page.contains("Can't start Field &lt;Stations&gt;"))
            #expect(page.contains("Field &lt;Stations&gt; couldn't start its server."))
            #expect(
                page.contains(
                    #"<p class="spar-unreachable-detail">port &quot;5123&quot; is &lt;taken&gt;</p>"#
                ))
            #expect(
                page.contains(#"<a class="spar-button" href="spar-remote:retry">Try Again</a>"#))
            #expect(page.contains("--spar-color-bg"), "it has Spar's styles")
            #expect(!page.contains("Open Settings"), "an app without settings has no such button")
        }

        @Test func theCantStartPageOfAnAppWithSettingsOpensThemBesideTryAgain() {
            let page = RemotePolicy.cantStartPage(
                app: "Field Stations", problem: "no server address is set", opensSettings: true)
            #expect(
                page.contains(
                    #"<a class="spar-button" href="spar-remote:retry">Try Again</a>"#
                        + "\n"
                        + #"<a class="spar-button spar-button-style-bordered" href="spar-remote:settings">Open Settings…</a>"#
                ))
            #expect(page.contains(#"<div class="spar-unreachable-actions">"#))
        }

        @Test func theShellsOwnLinksAreFollowedOnlyFromItsOwnPages() {
            let retry = URL(string: "spar-remote:retry")
            #expect(RemotePolicy.hostLink(retry, fromShellPage: true) == .retry)
            // A server's page can't follow it: the policy refuses it as any unknown scheme.
            #expect(RemotePolicy.hostLink(retry, fromShellPage: false) == nil)
            #expect(policy.decide(retry) == .refuse)
            let settings = URL(string: "spar-remote:settings")
            #expect(RemotePolicy.hostLink(settings, fromShellPage: true) == .settings)
            #expect(RemotePolicy.hostLink(settings, fromShellPage: false) == nil)
            #expect(policy.decide(settings) == .refuse)
            #expect(
                RemotePolicy.hostLink(URL(string: "spar-remote:other"), fromShellPage: true)
                    == nil)
            #expect(
                RemotePolicy.hostLink(URL(string: "https://stations.example/"), fromShellPage: true)
                    == nil)
            #expect(RemotePolicy.hostLink(nil, fromShellPage: true) == nil)
        }

        @Test func beforeTheServerIsKnownOnlyTheShellsOwnPagesLoad() {
            #expect(RemotePolicy.decide(URL(string: "about:blank"), under: nil) == .allow)
            #expect(RemotePolicy.decide(URL(string: "data:text/html,hi"), under: nil) == .allow)
            #expect(
                RemotePolicy.decide(URL(string: "https://docs.example/"), under: nil) == .refuse)
            #expect(RemotePolicy.decide(URL(string: "spar-remote:retry"), under: nil) == .refuse)
            #expect(RemotePolicy.decide(nil, under: nil) == .refuse)
            #expect(
                RemotePolicy.decide(URL(string: "https://stations.example/"), under: policy)
                    == .allow)
        }

        @Test func theDesktopCookieIsOnlyForAServerOnThisMachine() {
            for address in [
                "http://127.0.0.1:5123/", "http://localhost:80/", "https://127.9.0.1/",
                "http://[::1]:8080/", "HTTP://LOCALHOST/",
            ] {
                let cookie = DesktopCookie(secret: "s", for: URL(string: address)!)
                #expect(cookie != nil, "\(address)")
            }
            #expect(
                DesktopCookie(secret: "s", for: URL(string: "http://[::1]:8080/")!)?.host == "::1")
            #expect(
                DesktopCookie(secret: "s", for: URL(string: "http://LocalHost/")!)?.host
                    == "localhost")
            for address in [
                "https://stations.example/", "http://128.0.0.1/", "http://127.0.0.1.example/",
                "http://localhost.example/", "http://10.0.0.1/", "ws://127.0.0.1/",
                "file:///tmp/x", "http://127.0.0.256/", "http://127.1/",
            ] {
                #expect(
                    DesktopCookie(secret: "s", for: URL(string: address)!) == nil, "\(address)")
            }
        }
    }
#endif
