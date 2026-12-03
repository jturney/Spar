#if !os(WASI)
    import Foundation
    import SparCore
    import Testing

    @testable import SparNative

    @MainActor
    @Suite struct OpenURLServiceTests {
        /// A service whose launch records what it's given instead of opening it.
        @MainActor private final class Recorder {
            var launched: [String] = []
            var answer = true
            lazy var service = OpenURLService { [unowned self] url in
                launched.append(url.absoluteString)
                return answer
            }
        }

        private func url(_ text: String) throws -> URL { try #require(URL(string: text)) }

        @Test func webAndMailURLsOpenEverywhere() async throws {
            let recorder = Recorder()
            for address in [
                "http://docs.example/help", "https://docs.example/help?q=1#top",
                "mailto:help@docs.example", "HTTPS://DOCS.EXAMPLE/",
            ] {
                #expect(await recorder.service.open(try url(address)), "\(address)")
                #expect(
                    await recorder.service.open(try url(address), allowsFiles: false),
                    "\(address) from a server's page")
            }
            #expect(recorder.launched.count == 8)
        }

        @Test func aFileURLOpensOnlyOnTheDesktopAndOnlyForAFileThatExists() async throws {
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-open-\(UUID().uuidString).txt")
            try Data("hi".utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let missing = file.deletingLastPathComponent()
                .appendingPathComponent("spar-missing-\(UUID().uuidString).txt")

            let recorder = Recorder()
            #expect(await recorder.service.open(file))
            #expect(recorder.launched == [file.absoluteString])
            // A server's app names files on the server's machine, not the user's.
            #expect(await recorder.service.open(file, allowsFiles: false) == false)
            #expect(await recorder.service.open(missing) == false)
            #expect(recorder.launched == [file.absoluteString])
        }

        @Test func everyOtherSchemeIsRefusedAndNeverReachesTheSystem() async throws {
            let recorder = Recorder()
            for address in [
                "ftp://files.example/a", "javascript:alert(1)", "data:text/plain,hi",
                "x-apple.systempreferences:com.apple.preference", "ms-settings:privacy",
                "slack://open", "tel:+15555550100", "about:blank", "/just/a/path", "docs.example",
            ] {
                #expect(await recorder.service.open(try url(address)) == false, "\(address)")
            }
            #expect(recorder.launched.isEmpty)
        }

        @Test func theAnswerIsWhatTheSystemSaid() async throws {
            let recorder = Recorder()
            recorder.answer = false
            #expect(await recorder.service.open(try url("https://docs.example/")) == false)
            #expect(recorder.launched == ["https://docs.example/"])
        }

        @Test func theEnvironmentActionOpensThroughTheServiceUnderTheSamePolicy() async throws {
            let recorder = Recorder()
            let action = recorder.service.action
            #expect(await action(try url("mailto:help@docs.example")))
            #expect(await action(try url("slack://open")) == false)
            #expect(recorder.launched == ["mailto:help@docs.example"])
        }

        @Test func aLinkTheUserFollowsToANewWindowOpensOutsideWhateverTheOrigin() throws {
            // The server's own address and an allowed origin load in the window for a navigation,
            // but a link to either that opens a new window goes to the browser.
            let policy = RemotePolicy(
                server: try url("http://127.0.0.1:8770/"),
                allowedOrigins: ["https://login.example"])
            for address in [
                "http://127.0.0.1:8770/docs", "https://login.example/start",
                "https://docs.example/", "mailto:a@b.example",
            ] {
                #expect(RemotePolicy.outsideLink(try url(address)) != nil, "\(address)")
            }
            #expect(policy.decide(try url("https://login.example/start")) == .allow)
            for address in ["file:///etc/hosts", "slack://open", "data:text/html,hi"] {
                #expect(RemotePolicy.outsideLink(try url(address)) == nil, "\(address)")
            }
            #expect(RemotePolicy.outsideLink(nil) == nil)
        }

        @Test func aPageServerHandsALinkToTheSystemAndRefusesWhatThePolicyDoesnt() async throws {
            let recorder = Recorder()
            let server = PageServer(
                focusedValues: nil, appAssets: nil, openURL: recorder.service
            ) { EmptyView() }
            server.openLink(try url("https://docs.example/help"))
            server.openLink(try url("mailto:help@docs.example"))
            server.openLink(try url("slack://open"))
            server.openLink(try url("file:///etc/hosts"))
            for _ in 0..<200 where recorder.launched.count < 2 {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(recorder.launched == ["https://docs.example/help", "mailto:help@docs.example"])
            // What isn't opened is reported as a blocked navigation, and nothing navigates.
            #expect(
                server.blockedNavigations.map(\.absoluteString) == [
                    "slack://open", "file:///etc/hosts",
                ])

            // A server with nowhere to send links blocks them all.
            let alone = PageServer(focusedValues: nil, appAssets: nil) { EmptyView() }
            alone.openLink(try url("https://docs.example/help"))
            #expect(
                alone.blockedNavigations.map(\.absoluteString) == ["https://docs.example/help"])
        }

        @Test func theRemotePolicyAndTheServiceAgreeOnWhichSchemesLeaveTheApp() throws {
            let policy = RemotePolicy(server: try url("http://127.0.0.1:8770/"))
            for address in ["https://docs.example/", "http://docs.example/", "mailto:a@b.example"] {
                #expect(policy.decide(try url(address)) == .openOutside)
                #expect(OpenURLService.allows(try url(address), allowsFiles: false))
            }
            for address in ["file:///etc/hosts", "slack://open"] {
                #expect(policy.decide(try url(address)) == .refuse)
            }
        }
    }
#endif
