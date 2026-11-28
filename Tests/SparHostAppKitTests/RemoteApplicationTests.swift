#if os(macOS)
    import AppKit
    import Foundation
    import SparNative
    import Testing
    import WebKit

    @testable import SparHostAppKit

    /// A desktop app whose page comes from a Spar server: the fixture server (`Tests/ServerFixture`),
    /// built beside the tests, with a real window and web view kept offscreen.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(2)))
    final class RemoteApplicationTests {
        private var servers: [Process] = []

        deinit {
            for server in servers where server.isRunning {
                server.terminate()
            }
        }

        /// A port nothing listens on yet.
        private static var nextPort = 8840

        private func freePort() -> Int {
            defer { Self.nextPort += 1 }
            return Self.nextPort
        }

        /// Starts the fixture server, admitting everyone, and waits until it answers.
        @discardableResult
        private func startServer(port: Int) async throws -> Process {
            let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            let executable = products.appendingPathComponent("ServerFixture")
            try #require(
                FileManager.default.isExecutableFile(atPath: executable.path),
                "ServerFixture isn't built next to the tests: swift build")
            let server = Process()
            server.executableURL = executable
            server.arguments = ["--port", "\(port)", "--open"]
            server.standardError = FileHandle.nullDevice
            try server.run()
            servers.append(server)
            let url = URL(string: "http://127.0.0.1:\(port)/")!
            for _ in 0..<200 {
                if (try? await URLSession.shared.data(from: url)) != nil { return server }
                try await Task.sleep(for: .milliseconds(25))
            }
            Issue.record("the fixture server didn't start")
            return server
        }

        private func remote(port: Int, allowing origins: [String] = []) -> RemoteApplication {
            RemoteApplication(
                name: "Fixture",
                policy: RemotePolicy(
                    server: URL(string: "http://127.0.0.1:\(port)/")!, allowedOrigins: origins))
        }

        private func text(of remote: RemoteApplication) async -> String {
            (try? await remote.webView.callAsyncJavaScript(
                "return document.body ? document.body.innerText : '';", arguments: [:], in: nil,
                contentWorld: .page)) as? String ?? ""
        }

        private func waitForText(
            _ text: String, in remote: RemoteApplication,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            for _ in 0..<600 {
                if await self.text(of: remote).contains(text) { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record(
                "timed out waiting for \"\(text)\"; the page says: \(await self.text(of: remote))",
                sourceLocation: sourceLocation)
        }

        @Test func theWindowShowsTheServersAppAsADesktopSession() async throws {
            let port = freePort()
            try await startServer(port: port)
            let remote = remote(port: port)
            remote.load()
            try await waitForText("Signed in as anonymous", in: remote)
            // The server tells desktop apps from browsers by the web view's user agent.
            try await waitForText("Client desktop", in: remote)
            let agent =
                try await remote.webView.callAsyncJavaScript(
                    "return navigator.userAgent;", arguments: [:], in: nil, contentWorld: .page)
                as? String
            #expect(agent?.contains(RemotePolicy.userAgentToken) == true)
            // The window takes the page's title.
            #expect(remote.window.title == "Fixture")
            // The app answers clicks, as in a browser.
            _ = try await remote.webView.callAsyncJavaScript(
                """
                [...document.querySelectorAll('button')]
                  .find((each) => each.innerText.startsWith('Count')).click();
                """, arguments: [:], in: nil, contentWorld: .page)
            try await waitForText("Count 1", in: remote)
        }

        @Test func linksElsewhereOpenInTheBrowserAndTheWindowStays() async throws {
            let port = freePort()
            try await startServer(port: port)
            let remote = remote(port: port, allowing: ["https://login.example"])
            var opened: [URL] = []
            remote.openOutside = { opened.append($0) }
            remote.load()
            try await waitForText("Signed in as anonymous", in: remote)
            for target in ["https://docs.example/help", "file:///etc/passwd"] {
                _ = try await remote.webView.callAsyncJavaScript(
                    "location.href = '\(target)';", arguments: [:], in: nil, contentWorld: .page)
            }
            // A link that would open a window goes the same way.
            _ = try await remote.webView.callAsyncJavaScript(
                "window.open('https://news.example/');", arguments: [:], in: nil,
                contentWorld: .page)
            for _ in 0..<200 where opened.count < 2 {
                try await Task.sleep(for: .milliseconds(10))
            }
            // Each opens on its own; the order they're decided in is WebKit's.
            #expect(
                opened.map(\.absoluteString).sorted() == [
                    "https://docs.example/help", "https://news.example/",
                ])
            #expect(remote.webView.url?.host == "127.0.0.1")
            try await waitForText("Signed in as anonymous", in: remote)
        }

        @Test func aServerThatDoesntAnswerIsShownAsSuchUntilItDoes() async throws {
            let port = freePort()
            let remote = remote(port: port)
            remote.load()
            try await waitForText("Can't reach Fixture", in: remote)
            try await waitForText("Try Again", in: remote)
            // Once the server is up, Try Again opens the app.
            try await startServer(port: port)
            _ = try await remote.webView.callAsyncJavaScript(
                "document.querySelector('a.spar-button').click();", arguments: [:], in: nil,
                contentWorld: .page)
            try await waitForText("Signed in as anonymous", in: remote)
        }
    }
#endif
