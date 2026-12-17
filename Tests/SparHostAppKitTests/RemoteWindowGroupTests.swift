#if os(macOS)
    import AppKit
    import Foundation
    import SparApp
    import SparNative
    import Testing
    import WebKit

    @testable import SparHostAppKit

    /// The remote group's first window, for tests.
    extension DesktopApplication {
        var group: RemoteGroup {
            get throws { try #require(remote, "the app has no RemoteWindowGroup") }
        }

        var webView: WKWebView {
            get throws { try group.firstWindow.webView }
        }

        var window: NSWindow {
            get throws { try group.firstWindow.window }
        }
    }

    /// A desktop app whose page comes from a Spar server through its `RemoteWindowGroup`: the
    /// fixture server (`Tests/ServerFixture`), built beside the tests, with a real window and web
    /// view kept offscreen.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(2)))
    final class RemoteWindowGroupTests {
        private var servers: [Process] = []

        deinit {
            for server in servers where server.isRunning {
                server.terminate()
            }
        }

        /// A port nothing listens on yet.
        private static var nextPort = 8840

        func freePort() -> Int {
            defer { Self.nextPort += 1 }
            return Self.nextPort
        }

        /// The fixture server's address on `port`.
        func address(_ port: Int) throws -> URL {
            try #require(URL(string: "http://127.0.0.1:\(port)/"))
        }

        /// Starts the fixture server, admitting everyone, and waits until it answers.
        @discardableResult
        func startServer(port: Int, arguments: [String] = ["--open"]) async throws -> Process {
            let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            let executable = products.appendingPathComponent("ServerFixture")
            try #require(
                FileManager.default.isExecutableFile(atPath: executable.path),
                "ServerFixture isn't built next to the tests: swift build")
            let server = Process()
            server.executableURL = executable
            server.arguments = ["--port", "\(port)"] + arguments
            server.standardError = FileHandle.nullDevice
            try server.run()
            servers.append(server)
            let url = try address(port)
            for _ in 0..<200 {
                if (try? await URLSession.shared.data(from: url)) != nil { return server }
                try await Task.sleep(for: .milliseconds(25))
            }
            Issue.record("the fixture server didn't start")
            return server
        }

        /// An app whose only scene is a remote window group on the fixture server at `port`.
        func remote(port: Int, allowing origins: [String] = []) throws
            -> DesktopApplication
        {
            DesktopApplication(
                name: "Fixture", showsWindows: false,
                scene: RemoteWindowGroup(server: try address(port), allowedNavigation: origins))
        }

        /// An app whose only scene is `scene`.
        func app(_ scene: any Scene) -> DesktopApplication {
            DesktopApplication(name: "Fixture", showsWindows: false, scene: scene)
        }

        func text(of webView: WKWebView) async -> String {
            (try? await webView.callAsyncJavaScriptBounded(
                "return document.body ? document.body.innerText : '';", arguments: [:], in: nil,
                contentWorld: .page)) as? String ?? ""
        }

        func waitForText(
            _ text: String, in remote: DesktopApplication,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            try await waitForText(text, in: remote.webView, sourceLocation: sourceLocation)
        }

        func waitForText(
            _ text: String, in webView: WKWebView,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            for _ in 0..<600 {
                if await self.text(of: webView).contains(text) { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record(
                "timed out waiting for \"\(text)\"; the page says: \(await self.text(of: webView))",
                sourceLocation: sourceLocation)
        }

        /// Clicks the page's button whose text starts with `label`.
        func click(_ label: String, in webView: WKWebView) async throws {
            _ = try await webView.callAsyncJavaScriptBounded(
                """
                [...document.querySelectorAll('button')]
                  .find((each) => each.innerText.startsWith(label)).click();
                """, arguments: ["label": label], in: nil, contentWorld: .page)
        }

        func clickLink(_ label: String, in webView: WKWebView) async throws {
            _ = try await webView.callAsyncJavaScriptBounded(
                """
                [...document.querySelectorAll('a')]
                  .find((each) => each.innerText.startsWith(label)).click();
                """, arguments: ["label": label], in: nil, contentWorld: .page)
        }

        /// Waits until `check` holds.
        func wait(
            for what: String, sourceLocation: SourceLocation = #_sourceLocation,
            _ check: () -> Bool
        ) async throws {
            for _ in 0..<600 {
                if check() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        /// The titles of a menu bar's items, menu by menu.
        func titles(_ menu: NSMenu?) -> [String] {
            (menu?.items ?? []).flatMap { holder in
                [holder.title] + (holder.submenu?.items.map(\.title) ?? [])
            }
        }

        @Test func theWindowShowsTheServersAppAsADesktopSession() async throws {
            let port = freePort()
            try await startServer(port: port)
            let remote = try remote(port: port)
            remote.openInitialWindow()
            try await waitForText("Signed in as anonymous", in: remote)
            // The server tells desktop apps from browsers by the web view's user agent.
            try await waitForText("Client desktop", in: remote)
            let agent =
                try await remote.webView.callAsyncJavaScriptBounded(
                    "return navigator.userAgent;", arguments: [:], in: nil, contentWorld: .page)
                as? String
            #expect(agent?.contains(RemotePolicy.userAgentToken) == true)
            // The window takes the page's title.
            #expect(try remote.window.title == "Fixture")
            // The app answers clicks, as in a browser.
            _ = try await remote.webView.callAsyncJavaScriptBounded(
                """
                [...document.querySelectorAll('button')]
                  .find((each) => each.innerText.startsWith('Count')).click();
                """, arguments: [:], in: nil, contentWorld: .page)
            try await waitForText("Count 1", in: remote)
        }

        @Test func theSessionsMenusAreNativeAndItsWindowsJoinIt() async throws {
            let port = freePort()
            try await startServer(port: port)
            let remote = try remote(port: port)
            remote.openInitialWindow()
            let group = try remote.group
            try await waitForText("Shared 0", in: remote)
            // The session sends its menu bar, which the app draws natively.
            try await wait(for: "the session's menus") {
                titles(remote.menuBar.menu).contains("Add One")
            }
            let menu = remote.menuBar.menu
            #expect(menu.items.map(\.title) == ["Fixture", "File", "Edit", "Fixture", "Window"])
            let add = try #require(menu.items[3].submenu?.items.first)
            #expect(add.keyEquivalent == "k")
            #expect(add.keyEquivalentModifierMask == [.command, .shift])
            // The page draws no menu bar of its own.
            let bars =
                try await remote.webView.callAsyncJavaScriptBounded(
                    "return document.querySelectorAll('[role=menubar]').length;", arguments: [:],
                    in: nil, contentWorld: .page) as? Int
            #expect(bars == 0)

            // Choosing a command runs it in the session.
            #expect(remote.choose("Add One"))
            try await waitForText("Shared 1", in: remote)

            // The session opens a note in a window of its own, which joins the session.
            try await click("Open note 1", in: remote.webView)
            try await wait(for: "the note's window") { group.windows.windows.count == 2 }
            let note = group.windows.windows[1]
            #expect(note.identity.window == "2")
            try await waitForText("Note 1", in: note.webView)
            try await waitForText("Shared 1", in: note.webView)

            // The menus follow the key window.
            group.windows.keyChanged(group.firstWindow, isKey: true)
            try await wait(for: "the main window's menus") {
                titles(remote.menuBar.menu).contains("Frontmost: Main")
            }
            group.windows.keyChanged(group.firstWindow, isKey: false)
            group.windows.keyChanged(note, isKey: true)
            try await wait(for: "the note's menus") {
                titles(remote.menuBar.menu).contains("Frontmost: Note 1")
            }
            #expect(remote.choose("Add One"))
            try await waitForText("Shared 2", in: note.webView)
            try await waitForText("Shared 2", in: remote)

            // The note closes itself; the main window carries on.
            try await click("Close note", in: note.webView)
            try await wait(for: "the note to close") { group.windows.windows.count == 1 }
            try await click("Count", in: remote.webView)
            try await waitForText("Count 1", in: remote)
        }

        @Test func linksElsewhereOpenInTheBrowserAndTheWindowStays() async throws {
            let port = freePort()
            try await startServer(port: port)
            let remote = try remote(port: port, allowing: ["https://login.example"])
            var opened: [URL] = []
            remote.openURL.launch = {
                opened.append($0)
                return true
            }
            remote.openInitialWindow()
            try await waitForText("Signed in as anonymous", in: remote)
            // Each navigation is decided before the next starts, so none replaces another.
            _ = try await remote.webView.callAsyncJavaScriptBounded(
                "location.href = 'https://docs.example/help';", arguments: [:], in: nil,
                contentWorld: .page)
            try await wait(for: "the help page to open") { opened.count == 1 }
            _ = try await remote.webView.callAsyncJavaScriptBounded(
                "location.href = 'file:///etc/passwd';", arguments: [:], in: nil,
                contentWorld: .page)
            // A link that would open a window goes the same way.
            _ = try await remote.webView.callAsyncJavaScriptBounded(
                "window.open('https://news.example/');", arguments: [:], in: nil,
                contentWorld: .page)
            try await wait(for: "the news page to open") { opened.count == 2 }
            #expect(
                opened.map(\.absoluteString).sorted() == [
                    "https://docs.example/help", "https://news.example/",
                ])
            #expect(try remote.webView.url?.host == "127.0.0.1")
            try await waitForText("Signed in as anonymous", in: remote)
        }

        @Test func aLinkOpensInTheBrowserAndTheWindowStays() async throws {
            let port = freePort()
            try await startServer(port: port)
            // The sign-in origin is allowed in the window, so only a link's own rule sends it out.
            let remote = try remote(port: port, allowing: ["https://login.example"])
            var opened: [URL] = []
            remote.openURL.launch = {
                opened.append($0)
                return true
            }
            remote.openInitialWindow()
            try await waitForText("Signed in as anonymous", in: remote)
            try await waitForText("File link", in: remote)
            let anchors =
                try await remote.webView.callAsyncJavaScriptBounded(
                    """
                    return [...document.querySelectorAll('a.spar-link')].map((each) => [
                      each.innerText, each.getAttribute('href'), each.getAttribute('target'),
                      each.getAttribute('rel')]);
                    """, arguments: [:], in: nil, contentWorld: .page) as? [[Any]]
            #expect(anchors?.count == 3)
            #expect(anchors?.first?[1] as? String == "https://docs.example/help")
            #expect(anchors?.first?[2] as? String == "_blank")
            #expect(anchors?.first?[3] as? String == "noopener noreferrer")
            // The file link has no address, so it is inert.
            #expect(anchors?.last?[1] is NSNull)

            try await clickLink("Help link", in: remote.webView)
            try await wait(for: "the help link to open") { opened.count == 1 }
            // A link to an origin the window may load still opens outside.
            try await clickLink("Sign-in link", in: remote.webView)
            try await wait(for: "the sign-in link to open") { opened.count == 2 }
            try await clickLink("File link", in: remote.webView)
            try await Task.sleep(for: .milliseconds(200))
            #expect(
                opened.map(\.absoluteString) == [
                    "https://docs.example/help", "https://login.example/start",
                ])
            #expect(try remote.webView.url?.host == "127.0.0.1")
            try await waitForText("Signed in as anonymous", in: remote)
        }

        @Test func aCommandClickedLinkOpensInTheBrowserAndTheWindowStays() async throws {
            let port = freePort()
            try await startServer(port: port)
            let remote = try remote(port: port)
            var opened: [URL] = []
            remote.openURL.launch = {
                opened.append($0)
                return true
            }
            remote.openInitialWindow()
            try await waitForText("Signed in as anonymous", in: remote)
            try await waitForText("File link", in: remote)
            _ = try await remote.webView.callAsyncJavaScriptBounded(
                """
                const link = [...document.querySelectorAll('a')]
                  .find((each) => each.innerText.startsWith('Help link'));
                link.dispatchEvent(new MouseEvent('click', {
                  bubbles: true, cancelable: true, metaKey: true, view: window }));
                """, arguments: [:], in: nil, contentWorld: .page)
            try await wait(for: "the link to open") { opened.count == 1 }
            #expect(opened.map(\.absoluteString) == ["https://docs.example/help"])
            #expect(try remote.webView.url?.host == "127.0.0.1")
            try await waitForText("Signed in as anonymous", in: remote)
        }

        @Test func theSessionsAppOpensURLsThroughTheDesktopAppAndLearnsWhetherItDid() async throws {
            let port = freePort()
            try await startServer(port: port)
            let remote = try remote(port: port)
            var opened: [URL] = []
            remote.openURL.launch = {
                opened.append($0)
                return true
            }
            remote.openInitialWindow()
            try await waitForText("Signed in as anonymous", in: remote)

            // The app's call crosses the page and the bridge, and the answer comes back.
            try await click("Help address", in: remote.webView)
            try await waitForText("https://docs.example/help opened: true", in: remote)
            try await click("Mail address", in: remote.webView)
            try await waitForText("mailto:help@docs.example opened: true", in: remote)
            // A file would be on the server's machine, and a custom scheme starts any handler.
            try await click("File address", in: remote.webView)
            try await waitForText("file:///etc/hosts opened: false", in: remote)
            try await click("Custom address", in: remote.webView)
            try await waitForText("slack://open opened: false", in: remote)
            #expect(
                opened.map(\.absoluteString) == [
                    "https://docs.example/help", "mailto:help@docs.example",
                ])

            // The system saying no is passed on.
            remote.openURL.launch = { _ in false }
            try await click("Help address", in: remote.webView)
            try await waitForText("https://docs.example/help opened: false", in: remote)
        }

        /// Starts `Tests/CookieProbe/cookie-probe.py`, which logs the cookies each request
        /// carries, and returns its log and its address.
        private func startProbe() async throws -> (log: URL, server: URL) {
            let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("CookieProbe/cookie-probe.py")
            let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
            let python = try #require(
                (path.split(separator: ":").map(String.init) + ["/usr/bin"])
                    .map { URL(fileURLWithPath: $0).appendingPathComponent("python3") }
                    .first { FileManager.default.isExecutableFile(atPath: $0.path) },
                "python3 isn't on PATH to run the cookie probe")
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-cookie-probe-\(UUID().uuidString).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            let probe = Process()
            probe.executableURL = python
            probe.arguments = [script.path, log.path]
            try probe.run()
            servers.append(probe)
            for _ in 0..<400 {
                if let port = Self.probeLog(log).first?["port"] as? Int {
                    return (log, try #require(URL(string: "http://127.0.0.1:\(port)/")))
                }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw ProbeDidNotStart()
        }

        private struct ProbeDidNotStart: Error {}

        /// The probe's log, a record per line.
        private static func probeLog(_ log: URL) -> [[String: Any]] {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                .split(separator: "\n")
                .compactMap {
                    try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
                }
        }

        @Test func theDesktopCookieGoesWithThePageAndItsWebSocketAndOnlyForTheSession()
            async throws
        {
            let (log, server) = try await startProbe()
            defer { try? FileManager.default.removeItem(at: log) }
            let remote = DesktopApplication(
                name: "Probe", showsWindows: false, scene: RemoteWindowGroup(server: server))
            let secret = UUID().uuidString
            let cookie = try #require(DesktopCookie(secret: secret, for: server))
            try await remote.group.setCookie(cookie)
            remote.openInitialWindow()
            try await wait(for: "the page's WebSocket") {
                (try? remote.window.title) == "Socket open"
            }
            let records = Self.probeLog(log)
            for path in ["/", "/probe.txt", "/session"] {
                let request = records.first { $0["path"] as? String == path }
                #expect(request != nil, "no request for \(path): \(records)")
                #expect(
                    (request?["cookie"] as? String)?.contains("spar-desktop=\(secret)") == true,
                    "\(path) carried \(request?["cookie"] ?? "nothing")")
            }
            #expect(
                records.first { $0["path"] as? String == "/session" }?["upgrade"] as? Bool == true)
            // In the store, it's the session's alone, and the page's script can't read it.
            let stored = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
                .first { $0.name == DesktopCookie.name && $0.domain == "127.0.0.1" }
            #expect(stored?.isSessionOnly == true)
            #expect(stored?.isHTTPOnly == true)
            #expect(stored?.sameSitePolicy == .sameSiteStrict)
            #expect(stored?.expiresDate == nil)
            let visible =
                try await remote.webView.callAsyncJavaScriptBounded(
                    "return document.cookie;", arguments: [:], in: nil, contentWorld: .page)
                as? String
            #expect(visible?.contains("spar-desktop") == false)
            try await remote.group.removeCookie(cookie)
            let left = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            #expect(!left.contains { $0.name == DesktopCookie.name })
        }

        struct NoServer: LocalizedError {
            var errorDescription: String? { "no server address is set" }
        }

        /// What happened, in order, for tests that watch a quit.
        @MainActor
        private final class Journal {
            var entries: [String] = []
        }

        @Test func aClosureAppShowsItsStartingPageThenTheServersApp() async throws {
            let port = freePort()
            try await startServer(port: port)
            var runs = 0
            let journal = Journal()
            let url = try address(port)
            let remote = app(
                RemoteWindowGroup { _ in
                    runs += 1
                    while !journal.entries.contains("released") {
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    return url
                })
            remote.openInitialWindow()
            try await waitForText("Starting Fixture…", in: remote)
            #expect(try remote.webView.url?.absoluteString == "about:blank")
            journal.entries.append("released")
            try await waitForText("Signed in as anonymous", in: remote)
            #expect(runs == 1)
            // The bridge came with the address: the session's menus arrive.
            try await wait(for: "the session's menus") {
                titles(remote.menuBar.menu).contains("Add One")
            }
        }

        @Test func aClosureThatThrowsSaysWhyAndTryAgainRunsItAgain() async throws {
            let port = freePort()
            try await startServer(port: port)
            var runs = 0
            let url = try address(port)
            let remote = app(
                RemoteWindowGroup { _ in
                    runs += 1
                    if runs == 1 { throw NoServer() }
                    return url
                })
            remote.openInitialWindow()
            try await waitForText("Can't start Fixture", in: remote)
            try await waitForText("no server address is set", in: remote)
            // Try Again, as a person would.
            _ = try await remote.webView.callAsyncJavaScriptBounded(
                "document.querySelector('a.spar-button').click();", arguments: [:], in: nil,
                contentWorld: .page)
            try await waitForText("Signed in as anonymous", in: remote)
            #expect(runs == 2)
            // The server's page can't follow the app's own link.
            _ = try await remote.webView.callAsyncJavaScriptBounded(
                "location.href = 'spar-remote:retry';", arguments: [:], in: nil,
                contentWorld: .page)
            try await Task.sleep(for: .milliseconds(300))
            #expect(runs == 2)
            try await waitForText("Signed in as anonymous", in: remote)
        }

        @Test func restartingRunsTheClosureAgainAndStartsTheWindowsOver() async throws {
            let port = freePort()
            try await startServer(port: port)
            var runs = 0
            let url = try address(port)
            let remote = app(
                RemoteWindowGroup { _ in
                    runs += 1
                    return url
                })
            remote.openInitialWindow()
            let group = try remote.group
            try await waitForText("Shared 0", in: remote)
            try await click("Count", in: remote.webView)
            try await waitForText("Count 1", in: remote)
            try await click("Open note 1", in: remote.webView)
            try await wait(for: "the note's window") { group.windows.windows.count == 2 }

            // What RemoteConnection.restart() calls.
            let restart = try #require(group.launch.restart)
            restart()
            try await wait(for: "the session's windows to close") {
                group.windows.windows.count == 1
            }
            // A new session: the count starts again.
            try await waitForText("Count 0", in: remote)
            #expect(runs == 2)
            #expect(group.firstWindow.identity == .first)
        }

        @Test func theClosuresSecretGoesToItsServerAsTheDesktopCookie() async throws {
            let (log, server) = try await startProbe()
            defer { try? FileManager.default.removeItem(at: log) }
            var secrets: [String] = []
            let remote = DesktopApplication(
                name: "Probe", showsWindows: false,
                scene: RemoteWindowGroup { secret in
                    secrets.append(secret)
                    return server
                })
            remote.openInitialWindow()
            try await wait(for: "the page's WebSocket") {
                (try? remote.window.title) == "Socket open"
            }
            let secret = try #require(secrets.first)
            let upgrade = Self.probeLog(log).first { $0["path"] as? String == "/session" }
            #expect(
                (upgrade?["cookie"] as? String)?.contains("spar-desktop=\(secret)") == true,
                "the upgrade carried \(upgrade?["cookie"] ?? "nothing")")
            if let cookie = try remote.group.launch.cookie {
                try await remote.group.removeCookie(cookie)
            }
        }

        @Test func quittingLetsThePagesLeaveThenRunsTheHandlerOnceThenAnswers() async throws {
            let port = freePort()
            try await startServer(port: port)
            let journal = Journal()
            let remote = app(
                RemoteWindowGroup(server: try address(port))
                    .onQuit(timeout: .seconds(3)) {
                        try? await Task.sleep(for: .milliseconds(100))
                        journal.entries.append("handler")
                    })
            remote.replyToTerminate = { journal.entries.append("reply \($0)") }
            remote.openInitialWindow()
            try await waitForText("Signed in as anonymous", in: remote)
            let reply = remote.delegate.applicationShouldTerminate(NSApplication.shared)
            #expect(reply == .terminateLater)
            // Asking again while it quits changes nothing.
            #expect(
                remote.delegate.applicationShouldTerminate(NSApplication.shared)
                    == .terminateLater)
            try await wait(for: "the reply") { journal.entries.contains("reply true") }
            try await Task.sleep(for: .milliseconds(200))
            #expect(journal.entries == ["handler", "reply true"])
            // The page was told it's leaving before the handler ran: it's no longer the app's.
            #expect(remote.quitCoordinator.hasFinished)
        }

        @Test func sigtermQuitsAsQuitDoes() async throws {
            let journal = Journal()
            let remote = app(
                RemoteWindowGroup(server: try address(1))
                    .onQuit(timeout: .seconds(3)) { journal.entries.append("handler") })
            remote.replyToTerminate = { journal.entries.append("reply \($0)") }
            remote.terminate = {
                journal.entries.append("terminate")
                _ = remote.delegate.applicationShouldTerminate(NSApplication.shared)
            }
            remote.handleSignals()
            defer { remote.stopHandlingSignals() }
            kill(getpid(), SIGTERM)
            try await wait(for: "the reply") { journal.entries.contains("reply true") }
            #expect(journal.entries == ["terminate", "handler", "reply true"])
        }

        @Test func aServerThatDoesntAnswerIsShownAsSuchUntilItDoes() async throws {
            let port = freePort()
            let remote = try remote(port: port)
            remote.openInitialWindow()
            try await waitForText("Can't reach Fixture", in: remote)
            try await waitForText("Try Again", in: remote)
            // Once the server is up, Try Again opens the app.
            try await startServer(port: port)
            _ = try await remote.webView.callAsyncJavaScriptBounded(
                "document.querySelector('a.spar-button').click();", arguments: [:], in: nil,
                contentWorld: .page)
            try await waitForText("Signed in as anonymous", in: remote)
        }
    }
#endif
