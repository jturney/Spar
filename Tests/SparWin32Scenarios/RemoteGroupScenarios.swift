#if os(Windows)
    import CWebView2
    import Foundation
    import Observation
    import SparApp
    import SparCore
    import SparHostWin32
    import SparNative
    import SparRuntime

    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif

    /// What happens, in order, and how often the app quit.
    @MainActor
    private final class Log {
        var entries: [String] = []
        var quits = 0
    }

    /// Reaches the remote group from the quit handler, which is made before it exists.
    @MainActor
    private final class GroupBox {
        var group: Win32RemoteGroup?
    }

    private let localGroupID = "spar-test-remote-local"

    private struct NoServer: LocalizedError {
        var errorDescription: String? { "no server address is set" }
    }

    /// Nothing listens there: the window says so at once.
    private let nowhere = URL(string: "http://127.0.0.1:9/") ?? URL(fileURLWithPath: "/")

    /// A remote window group beside a local group, and settings.
    private struct Beside: Scene {
        var body: some Scene {
            RemoteWindowGroup(server: nowhere)
            WindowGroup("Local", id: localGroupID) { Text("local page") }
            Settings { Text("settings page") }
        }
    }

    /// A remote group that can't start, and settings, and nothing else.
    private struct RemoteAndSettings: Scene {
        var body: some Scene {
            RemoteWindowGroup { _ in throw NoServer() }
            Settings { Text("settings page") }
        }
    }

    /// A local group first, then a remote one.
    private struct LocalFirst: Scene {
        var body: some Scene {
            WindowGroup("Local", id: localGroupID) { Text("local page") }
            RemoteWindowGroup(server: nowhere)
        }
    }

    private struct TwoRemoteGroups: Scene {
        let second: URL

        var body: some Scene {
            RemoteWindowGroup("First", server: nowhere)
            RemoteWindowGroup("Second", server: second)
        }
    }

    private struct CantStart: Scene {
        var body: some Scene {
            RemoteWindowGroup { _ in throw NoServer() }
        }
    }

    /// What the app's own menu item reads and does.
    @MainActor
    @Observable
    private final class MenuTools {
        var runs = 0
        var label = "Local Tool"
    }

    /// A remote group with a menu of the app's own.
    private struct WithCommands: Scene {
        let server: URL
        let tools: MenuTools

        var body: some Scene {
            RemoteWindowGroup(server: server)
                .commands {
                    CommandMenu("Tools") {
                        Button(tools.label) { tools.runs += 1 }
                    }
                }
        }
    }

    private struct Sized: Scene {
        var body: some Scene {
            // Small enough for a CI machine's screen, which Windows shrinks a larger window to.
            RemoteWindowGroup { _ in throw NoServer() }
                .defaultSize(width: 800, height: 600)
        }
    }

    @MainActor
    extension Scenarios {
        static let remoteGroup: [String: @MainActor (Check) async -> Void] = [
            "a-remote-group-sits-beside-a-local-group-and-settings": remoteBesideLocalAndSettings,
            "a-remote-group-after-a-local-one-does-not-open-at-launch": remoteAfterLocalDoesNotOpen,
            "closing-the-last-remote-window-with-only-settings-open-quits":
                lastRemoteWindowWithSettingsQuits,
            "a-local-window-keeps-the-app-alive-when-the-remote-ones-close":
                localWindowKeepsAppAlive,
            "a-remote-window-keeps-the-app-alive-when-the-local-ones-close":
                remoteWindowKeepsAppAlive,
            "the-quit-tells-the-remote-pages-they-are-leaving-before-the-handlers":
                quitTellsRemotePagesFirst,
            "a-second-remote-window-group-warns-and-is-ignored": secondRemoteGroupIsIgnored,
            "the-cant-start-page-has-no-settings-button-without-a-settings-scene":
                cantStartHasNoSettingsButtonWithoutSettings,
            "the-cant-start-pages-settings-button-opens-settings-and-the-window-stays":
                cantStartSettingsButtonOpensSettings,
            "a-default-size-sizes-the-first-remote-window-which-saves-its-size":
                defaultSizeSizesAndSavesRemoteWindow,
            "a-remote-page-cant-reach-the-apps-own-scheme": remotePageCantReachAppScheme,
            "a-remote-app-signs-in-through-the-browser": remoteAppSignsInThroughTheBrowser,
            "a-remote-pages-menu-bar-is-the-sessions-merged-with-the-apps-own":
                remoteMenuBarIsMerged,
            "a-lock-page-loads-in-a-frame-of-the-remote-window-and-resumes":
                lockPageLoadsInAFrameAndResumes,
        ]

        private static func running(
            _ scene: any Scene, _ log: Log, placements: URL? = nil
        ) -> Win32DesktopApplication {
            let app = Win32DesktopApplication(
                name: "Fixture", placements: WindowPlacements(file: placements),
                userData: FileManager.default.temporaryDirectory.appendingPathComponent(
                    "spar-remote-profile-\(UUID().uuidString)", isDirectory: true),
                scene: scene)
            // The quit is recorded, not carried out, so the scenario's loop goes on.
            app.quitCoordinator.quit = { log.quits += 1 }
            return app
        }

        private static func run(_ script: String, in window: Win32RemoteWindow) async -> String? {
            await withCheckedContinuation { done in
                window.evaluate(script) { done.resume(returning: $0) }
            }
        }

        private static func text(of window: Win32RemoteWindow) async -> String {
            await run("document.body ? document.body.innerText : ''", in: window) ?? ""
        }

        private static func waitFor(
            _ window: Win32RemoteWindow, toShow shown: String, _ check: Check,
            line: Int = #line
        ) async {
            var last = ""
            let found = await check.waitFor("the page to show \(shown)", seconds: 90, line: line) {
                last = await text(of: window)
                return last.contains(shown)
            }
            if !found {
                print("[scenario] the page shows \(last) at \(String(describing: window.address))")
            }
        }

        /// Waits until nothing answers: the window says so, and shows no page of the server's.
        private static func settled(_ window: Win32RemoteWindow, _ check: Check) async {
            await waitFor(window, toShow: "Can't reach Fixture", check)
        }

        private static func closeAll(_ app: Win32DesktopApplication, _ check: Check) async {
            for window in app.windows {
                window.window.close()
            }
            app.remote?.close()
            await check.waitFor("every window to close") {
                app.windows.isEmpty && (app.remote?.windows.windows.isEmpty ?? true)
            }
        }

        private static func idle(_ seconds: Double) async {
            try? await Task.sleep(for: .seconds(seconds))
        }

        // MARK: Beside local windows

        static func remoteBesideLocalAndSettings(_ check: Check) async {
            let log = Log()
            let app = running(Beside(), log)
            check.expect(app.openInitialWindow() == nil, "the remote group is first, so it opens")
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await settled(remote.firstWindow, check)
            check.expect(remote.windows.windows.count == 1, "remote windows")
            check.expect(app.windows.isEmpty, "only the remote window opened at launch")
            guard let local = app.open(id: localGroupID, value: nil) else {
                return check.expect(false, "no local window")
            }
            await check.waitFor("the local page") {
                await evaluate(local.window.page, "document.body.innerText")?
                    .contains("local page") == true
            }
            check.expect(app.openSettings() != nil, "no settings window")
            check.expect(app.windows.count == 2, "windows: \(app.windows.count)")
            check.expect(remote.windows.windows.count == 1, "the remote window went")
            await closeAll(app, check)
        }

        static func remoteAfterLocalDoesNotOpen(_ check: Check) async {
            let app = running(LocalFirst(), Log())
            guard let opened = app.openInitialWindow() else {
                return check.expect(false, "no local window")
            }
            check.expect(opened.groupID == localGroupID, "opened \(opened.groupID)")
            check.expect(app.remote?.windows.windows.isEmpty == true, "the remote group opened")
            await closeAll(app, check)
        }

        // MARK: Quitting

        static func lastRemoteWindowWithSettingsQuits(_ check: Check) async {
            let log = Log()
            let app = running(RemoteAndSettings(), log)
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await waitFor(remote.firstWindow, toShow: "Can't start", check)
            check.expect(app.openSettings() != nil, "no settings window")
            await idle(0.3)
            check.expect(log.quits == 0, "the remote window doesn't keep the app alive")
            remote.firstWindow.close()
            await check.waitFor("the quit") { log.quits == 1 }
            check.expect(app.quitCoordinator.isQuitting, "the app isn't quitting")
            await closeAll(app, check)
        }

        static func localWindowKeepsAppAlive(_ check: Check) async {
            let log = Log()
            let app = running(Beside(), log)
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await settled(remote.firstWindow, check)
            guard let local = app.open(id: localGroupID, value: nil), app.openSettings() != nil
            else { return check.expect(false, "no local or settings window") }
            remote.firstWindow.close()
            await check.waitFor("the remote window to close") { remote.windows.windows.isEmpty }
            await idle(0.5)
            check.expect(log.quits == 0, "the app quit with a local window open")
            local.close()
            await check.waitFor("the quit") { log.quits == 1 }
            await closeAll(app, check)
        }

        static func remoteWindowKeepsAppAlive(_ check: Check) async {
            let log = Log()
            let app = running(Beside(), log)
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await settled(remote.firstWindow, check)
            guard let local = app.open(id: localGroupID, value: nil), app.openSettings() != nil
            else { return check.expect(false, "no local or settings window") }
            local.close()
            await check.waitFor("the local window to close") { app.nonSettingsWindows.isEmpty }
            await idle(0.5)
            check.expect(log.quits == 0, "the app quit with a remote window open")
            remote.firstWindow.close()
            await check.waitFor("the quit") { log.quits == 1 }
            await closeAll(app, check)
        }

        /// Python on `PATH`, which serves the page.
        private static var serverPython: URL? {
            (ProcessInfo.processInfo.environment.first {
                $0.key.caseInsensitiveCompare("PATH") == .orderedSame
            }?.value ?? "")
            .split(separator: ";").map {
                URL(fileURLWithPath: String($0)).appendingPathComponent("python.exe")
            }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        }

        /// The quit's first step tells every remote page it's leaving, and only then do the
        /// app's quit handlers run: a handler that reads the page finds the news already there.
        static func quitTellsRemotePagesFirst(_ check: Check) async {
            guard let python = serverPython else {
                return check.expect(false, "Python isn't on PATH to serve the page")
            }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-remote-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try Data(
                    """
                    <!doctype html><html><head><meta charset="utf-8"><title>Leaving</title></head>
                    <body><p>Leaving test</p><script>
                    window.messages = [];
                    if (window.sparDesktop) {
                      window.sparDesktop.receive = (message) => window.messages.push(JSON.stringify(message));
                    }
                    </script></body></html>
                    """.utf8
                ).write(to: folder.appendingPathComponent("index.html"))
            } catch {
                return check.expect(false, "couldn't write the page: \(error)")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let address = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let server = Process()
            server.executableURL = python
            server.arguments = [
                "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", folder.path,
            ]
            do {
                try server.run()
            } catch {
                return check.expect(false, "the page's server didn't start: \(error)")
            }
            defer { server.terminate() }
            await check.waitFor("the page's server") {
                (try? await URLSession.shared.data(from: address)) != nil
            }
            let log = Log()
            let box = GroupBox()
            let app = running(
                RemoteWindowGroup(server: address).onQuit(timeout: .seconds(3)) {
                    guard let window = box.group?.windows.windows.first else {
                        log.entries.append("no window")
                        return
                    }
                    let seen = await run("window.messages.join('|')", in: window) ?? ""
                    log.entries.append(seen.contains("leaving") ? "page had left" : "page \(seen)")
                }, log)
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            box.group = remote
            await waitFor(remote.firstWindow, toShow: "Leaving test", check)
            app.quitCoordinator.requestQuit()
            await check.waitFor("the quit") { log.quits == 1 }
            check.expect(log.entries == ["page had left"], "the handler saw \(log.entries)")
            await closeAll(app, check)
        }

        // MARK: The menu bar

        /// A page that stands in for a session's: the Windows host has no Spar server of its own,
        /// so it sends the menus a session would, and keeps the bars the app hands back.
        private static let menusPage = """
            <!doctype html><html><head><meta charset="utf-8"><title>Menus</title></head>
            <body><p>Menus test</p><script>
            window.bars = [];
            window.sparDesktop.receive = (message) => { if (message.bar) window.bars.push(message.bar); };
            window.sparDesktop.post(JSON.stringify({ ready: true }));
            window.sparDesktop.post(JSON.stringify({ menus: { version: 3, menus: [
              { title: "File", items: [
                { command: "3.0", title: "Session Item", enabled: true, checked: false },
                { separator: true },
                { standard: "quit", title: "Exit" }] },
              { title: "Help", items: [] }] } }));
            </script></body></html>
            """

        /// The window says it draws the bar, and so gets the session's menus' merge with the
        /// app's own: the session's items keep their ids, the app's are in the `app:` namespace
        /// and run in the app when the page asks, an id the app never issued runs nothing, and a
        /// change to what the app's commands read sends the bar again.
        static func remoteMenuBarIsMerged(_ check: Check) async {
            guard let python = serverPython else {
                return check.expect(false, "Python isn't on PATH to serve the page")
            }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-remote-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try Data(menusPage.utf8).write(to: folder.appendingPathComponent("index.html"))
            } catch {
                return check.expect(false, "couldn't write the page: \(error)")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let address = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let server = Process()
            server.executableURL = python
            server.arguments = [
                "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", folder.path,
            ]
            do {
                try server.run()
            } catch {
                return check.expect(false, "the page's server didn't start: \(error)")
            }
            defer { server.terminate() }
            await check.waitFor("the page's server") {
                (try? await URLSession.shared.data(from: address)) != nil
            }
            let tools = MenuTools()
            let app = running(WithCommands(server: address, tools: tools), Log())
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            let window = remote.firstWindow
            let last = "window.bars[window.bars.length - 1]"
            let titles = "window.bars.length ? \(last).menus.map(m => m.title).join(',') : ''"
            var seen = ""
            let merged = await check.waitFor("the merged bar", seconds: 90) {
                seen = await run(titles, in: window) ?? ""
                return seen == "File,Tools,Help"
            }
            guard merged else {
                print("[scenario] the page's bars have the menus \(seen)")
                return await closeAll(app, check)
            }
            let says = await run("String(window.sparDesktop.drawsBar)", in: window)
            check.expect(says == "true", "the bridge's drawsBar is \(String(describing: says))")
            let version = await run("String(\(last).version)", in: window)
            check.expect(
                version == "3", "the bar has the session's version, \(String(describing: version))")
            let commands =
                await run(
                    "\(last).menus.flatMap(m => m.items).filter(i => i.command).map(i => i.command).join(',')",
                    in: window) ?? ""
            let ids = commands.split(separator: ",").map(String.init)
            check.expect(
                ids.count == 2 && ids[0] == "3.0" && ids[1].hasPrefix("app:"),
                "the commands are \(commands)")
            guard ids.count == 2 else { return await closeAll(app, check) }

            // The app's item runs here, once; nothing else the page names does.
            let ask = { (id: String) async in
                _ = await run(
                    "window.sparDesktop.post(JSON.stringify({ appCommand: '\(id)' })); 'ok'",
                    in: window)
            }
            await ask(ids[1])
            await check.waitFor("the app's command to run") { tools.runs == 1 }
            await ask("app:9.9")
            await ask(ids[0])
            await idle(1)
            check.expect(tools.runs == 1, "the app's command ran \(tools.runs) times")

            // What the app's commands read changed: the bar is sent again, as the session's.
            tools.label = "Renamed Tool"
            await check.waitFor("the renamed command's bar", seconds: 30) {
                await run("String(JSON.stringify(\(last)).includes('Renamed Tool'))", in: window)
                    == "true"
            }
            let after = await run("String(\(last).version)", in: window)
            check.expect(after == "3", "the renamed bar has version \(String(describing: after))")
            await closeAll(app, check)
        }

        // MARK: Signing in

        /// A server with a sign-in, as the fixture server has it, for the Windows host, which
        /// has no Spar server of its own: its page hands the sign-in to the desktop app, its
        /// sign-in address sends the code back to the app's callback, and its completion route
        /// checks the PKCE verifier against the challenge, as Spar's does.
        private static let signInServer = #"""
            import base64, hashlib, http.server, secrets, sys, urllib.parse

            codes = {}

            PAGE = b'''<!doctype html><html><head><meta charset="utf-8"><title>Sign in</title></head>
            <body><h1>Sign in to the fixture</h1><button id="go">Sign in</button>
            <script>
            document.getElementById("go").addEventListener("click", function () {
              if (window.sparDesktop && window.sparDesktop.signIn) { window.sparDesktop.signIn(); }
            });
            </script></body></html>'''

            class Handler(http.server.BaseHTTPRequestHandler):
                def log_message(self, *args):
                    pass

                def reply(self, status, body=b'', headers=()):
                    self.send_response(status)
                    for name, value in headers:
                        self.send_header(name, value)
                    self.send_header('Content-Length', str(len(body)))
                    self.send_header('Cache-Control', 'no-store')
                    self.end_headers()
                    self.wfile.write(body)

                def do_GET(self):
                    url = urllib.parse.urlsplit(self.path)
                    query = urllib.parse.parse_qs(url.query)
                    signed_in = 'user=ada' in self.headers.get('Cookie', '')
                    html = [('Content-Type', 'text/html; charset=utf-8')]
                    if url.path == '/':
                        if signed_in:
                            self.reply(200, b'<!doctype html><title>App</title><p>Signed in as Ada</p><p>Client desktop</p>', html)
                        else:
                            self.reply(303, b'', [('Location', '/sign-in?return=/')])
                    elif url.path == '/sign-in' and 'redirect_uri' in query:
                        code = secrets.token_hex(16)
                        codes[code] = query['code_challenge'][0]
                        target = query['redirect_uri'][0] + '?' + urllib.parse.urlencode({'code': code, 'state': query['state'][0]})
                        self.reply(303, b'', [('Location', target)])
                    elif url.path == '/sign-in':
                        self.reply(200, PAGE, html)
                    elif url.path == '/spar/sign-in':
                        challenge = codes.pop(query.get('code', [''])[0], None)
                        verifier = query.get('code_verifier', [''])[0]
                        digest = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b'=').decode()
                        if challenge is not None and challenge == digest:
                            self.reply(303, b'', [('Location', '/'), ('Set-Cookie', 'user=ada; Path=/; HttpOnly')])
                        else:
                            self.reply(400, b'expired', html)
                    else:
                        self.reply(404)

            http.server.ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1])), Handler).serve_forever()
            """#

        /// What the user's browser does with the sign-in address the app hands it.
        /// What the scenario has the browser do, and the addresses it was asked to open.
        @MainActor
        private final class Played {
            var mode = BrowserMode.approve
            var opened: [URL] = []
        }

        private enum BrowserMode {
            /// Signs in on the server's page and goes to the app's callback.
            case approve
            /// Does so with another state.
            case forgedState
            /// Does so with an error, as when the user declines.
            case declined
            /// First asks the listener for another path, which it must refuse.
            case otherPathFirst
            /// Opens, and the user takes their time: no callback comes.
            case wait
        }

        /// Doesn't follow a redirect, and keeps where it led, so the callback in it can be read.
        private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
            private let lock = NSLock()
            private var target: URL?

            var location: URL? { lock.withLock { target } }

            func urlSession(
                _ session: URLSession, task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse,
                newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
            ) {
                lock.withLock { target = request.url }
                completionHandler(nil)
            }
        }

        /// The user's browser, as the scenario plays it: it asks the server's sign-in page for the
        /// callback, as the browser would without the app's cookies, and goes to the app's
        /// loopback listener with it.
        private static func browse(_ url: URL, mode: BrowserMode, _ check: Check) {
            guard mode != .wait else { return }
            Task.detached {
                let catcher = NoRedirect()
                let browser = URLSession(
                    configuration: .ephemeral, delegate: catcher, delegateQueue: nil)
                _ = try? await browser.data(from: url)
                guard let location = catcher.location,
                    var callback = URLComponents(url: location, resolvingAgainstBaseURL: false)
                else {
                    await MainActor.run { check.expect(false, "the sign-in page sent no callback") }
                    return
                }
                if mode == .forgedState {
                    callback.queryItems = callback.queryItems?.map {
                        $0.name == "state" ? URLQueryItem(name: "state", value: "forged") : $0
                    }
                }
                if mode == .declined {
                    callback.queryItems = [URLQueryItem(name: "error", value: "access_denied")]
                }
                if mode == .otherPathFirst, let port = callback.port,
                    let other = URL(string: "http://127.0.0.1:\(port)/other")
                {
                    let status = (try? await URLSession.shared.data(from: other))
                        .flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
                    await MainActor.run {
                        let got = String(describing: status)
                        check.expect(status == 404, "another path got \(got)")
                    }
                }
                if let callbackURL = callback.url {
                    _ = try? await URLSession.shared.data(from: callbackURL)
                }
            }
        }

        /// A desktop app whose server has a sign-in: a window that isn't signed in is at the
        /// server's sign-in page, whose button hands the sign-in to the default browser, which
        /// the scenario plays; a callback of another state, an error, a Cancel and a timeout each
        /// leave the window signed out, and a good one signs it in.
        static func remoteAppSignsInThroughTheBrowser(_ check: Check) async {
            guard let python = serverPython else {
                return check.expect(false, "Python isn't on PATH to serve the page")
            }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-remote-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let script = folder.appendingPathComponent("server.py")
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try Data(signInServer.utf8).write(to: script)
            } catch {
                return check.expect(false, "couldn't write the server: \(error)")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let address = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let server = Process()
            server.executableURL = python
            server.arguments = [script.path, "\(port)"]
            do {
                try server.run()
            } catch {
                return check.expect(false, "the server didn't start: \(error)")
            }
            defer { server.terminate() }
            await check.waitFor("the server") {
                (try? await URLSession.shared.data(from: address)) != nil
            }
            let app = running(RemoteWindowGroup(server: address), Log())
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            let window = remote.firstWindow
            let played = Played()
            remote.openURL.launch = { url in
                played.opened.append(url)
                browse(url, mode: played.mode, check)
                return true
            }
            let clickSignIn = {
                _ = await run("document.querySelector('button').click(); 'ok'", in: window)
            }
            // Waits briefly for the page to show `shown`, saying what it shows when it doesn't,
            // so a failure ends the scenario and its server, not the test run.
            let step = { (shown: String) async -> Bool in
                var last = ""
                let found = await check.waitFor("the page to show \(shown)", seconds: 20) {
                    last = await text(of: window)
                    return last.contains(shown)
                }
                if !found {
                    let at = String(describing: window.address)
                    print("[scenario] the page shows \(last) at \(at)")
                }
                return found
            }
            let finish = { await closeAll(app, check) }
            let tryAgain = { () async -> Bool in
                _ = await run("document.querySelector('a.spar-button').click(); 'ok'", in: window)
                return await step("Sign in to the fixture")
            }
            guard await step("Sign in to the fixture") else { return await finish() }

            // A callback with another state signs nobody in.
            played.mode = .forgedState
            await clickSignIn()
            let mismatch = "The sign-in didn't come back to this window."
            guard await step(mismatch) else { return await finish() }
            guard await tryAgain() else { return await finish() }

            // A declined sign-in neither.
            played.mode = .declined
            await clickSignIn()
            guard await step("The sign-in was declined.") else { return await finish() }
            guard await tryAgain() else { return await finish() }

            // The listener refuses another path, and goes on waiting for the callback.
            played.mode = .otherPathFirst
            await clickSignIn()
            guard await step("Signed in as Ada") else { return await finish() }
            check.expect(!remote.signIn.isActive, "the sign-in is still running")
            let count = played.opened.count
            check.expect(count == 3, "the browser was asked to open \(count) pages")
            if let first = played.opened.first {
                let items = URLComponents(url: first, resolvingAgainstBaseURL: false)?.queryItems
                let redirect = items?.first { $0.name == "redirect_uri" }?.value ?? ""
                check.expect(first.path == "/sign-in", "it opened \(first.path)")
                check.expect(
                    redirect.hasPrefix("http://127.0.0.1:") && redirect.hasSuffix("/spar-callback"),
                    "the redirect was \(redirect)")
                check.expect(
                    items?.contains { $0.name == "code_verifier" } == false,
                    "the verifier went to the browser")
            }

            // A user who takes too long, and one who cancels, are signed out.
            remote.signIn.timeout = .milliseconds(1500)
            played.mode = .wait
            _ = await run("location.assign('/sign-in'); 'ok'", in: window)
            guard await step("Sign in to the fixture") else { return await finish() }
            await clickSignIn()
            guard await step("Continue signing in in your browser") else { return await finish() }
            guard await step("The sign-in took too long.") else { return await finish() }
            check.expect(!remote.signIn.isActive, "the sign-in is still running after the timeout")
            // Try Again loads the server, which still has the window signed in from before.
            _ = await run("document.querySelector('a.spar-button').click(); 'ok'", in: window)
            guard await step("Signed in as Ada") else { return await finish() }
            _ = await run("location.assign('/sign-in'); 'ok'", in: window)
            guard await step("Sign in to the fixture") else { return await finish() }
            remote.signIn.timeout = .seconds(600)
            await clickSignIn()
            guard await step("Continue signing in in your browser") else { return await finish() }
            _ = await run("location.href = 'spar-remote:cancel'; 'ok'", in: window)
            guard await step("The sign-in was cancelled.") else { return await finish() }
            check.expect(!remote.signIn.isActive, "the sign-in is still running after Cancel")
            await closeAll(app, check)
        }

        // MARK: Suspending

        /// The page a Spar server's renderer leaves behind when its session suspends, as a stand-in
        /// for the Windows host, which has no Spar server of its own: the app's page hides itself
        /// behind a frame of the lock page, the same origin's, and the lock page, which reaches
        /// the desktop bridge only through its parent, brings the app back.
        static func lockPageLoadsInAFrameAndResumes(_ check: Check) async {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-remote-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try Data(
                    """
                    <!doctype html><html><head><meta charset="utf-8"><title>App</title></head>
                    <body><p id="app">The app is showing</p><button id="lock">Lock</button><script>
                    window.sparSession = { resume: function () {
                      document.querySelector('iframe.spar-suspended').remove();
                      document.getElementById('app').hidden = false;
                      document.getElementById('app').textContent = 'The app is back';
                    } };
                    document.getElementById('lock').addEventListener('click', function () {
                      document.getElementById('app').hidden = true;
                      var frame = document.createElement('iframe');
                      frame.className = 'spar-suspended';
                      frame.src = '/lock.html';
                      document.body.append(frame);
                    });
                    </script></body></html>
                    """.utf8
                ).write(to: folder.appendingPathComponent("index.html"))
                try Data(
                    """
                    <!doctype html><html><head><meta charset="utf-8"><title>Locked</title></head>
                    <body><h1>The fixture is locked</h1><button id="unlock">Unlock</button>
                    <p id="hand-off"></p><script>
                    var handOff = parent.sparDesktop && typeof parent.sparDesktop.signIn === 'function';
                    document.getElementById('hand-off').textContent = handOff ? 'Hand-off available' : 'No hand-off';
                    document.getElementById('unlock').addEventListener('click', function () {
                      parent.sparSession.resume();
                    });
                    </script></body></html>
                    """.utf8
                ).write(to: folder.appendingPathComponent("lock.html"))
            } catch {
                return check.expect(false, "couldn't write the pages: \(error)")
            }
            guard let python = serverPython else {
                return check.expect(false, "Python isn't on PATH to serve the page")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let address = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let server = Process()
            server.executableURL = python
            server.arguments = [
                "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", folder.path,
            ]
            do {
                try server.run()
            } catch {
                return check.expect(false, "the page's server didn't start: \(error)")
            }
            defer { server.terminate() }
            await check.waitFor("the page's server") {
                (try? await URLSession.shared.data(from: address)) != nil
            }
            let app = running(RemoteWindowGroup(server: address), Log())
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            let window = remote.firstWindow
            await waitFor(window, toShow: "The app is showing", check)
            _ = await run("document.getElementById('lock').click(); 'ok'", in: window)
            let frameText = { () async -> String in
                await run(
                    """
                    (function () {
                      var frame = document.querySelector('iframe.spar-suspended');
                      return frame && frame.contentDocument ? frame.contentDocument.body.innerText : '';
                    })()
                    """, in: window) ?? ""
            }
            await check.waitFor("the lock page in its frame", seconds: 90) {
                await frameText().contains("The fixture is locked")
            }
            // The bridge is the top frame's, which the lock page reaches through its parent.
            let lockPage = await frameText()
            check.expect(
                lockPage.contains("Hand-off available"), "the lock page says \(lockPage)")
            _ = await run(
                "document.querySelector('iframe.spar-suspended').contentDocument"
                    + ".getElementById('unlock').click(); 'ok'", in: window)
            await waitFor(window, toShow: "The app is back", check)
            await closeAll(app, check)
        }

        // MARK: The scene

        static func secondRemoteGroupIsIgnored(_ check: Check) async {
            var warnings: [String] = []
            let write = Win32DesktopApplication.writeWarning
            Win32DesktopApplication.writeWarning = { warnings.append($0) }
            defer { Win32DesktopApplication.writeWarning = write }
            let second = URL(string: "http://127.0.0.1:2/") ?? nowhere
            let app = running(TwoRemoteGroups(second: second), Log())
            check.expect(
                warnings == [
                    "[Spar] warning: an app has one RemoteWindowGroup; the others are ignored\n"
                ], "warnings: \(warnings)")
            check.expect(app.scenes.ignoredRemoteGroupCount == 1, "the second group counts")
            guard let group = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            check.expect(group.title == "First", "the title is \(group.title)")
            check.expect(group.launch.policy?.server == nowhere, "the first group's server")
        }

        static func cantStartHasNoSettingsButtonWithoutSettings(_ check: Check) async {
            let app = running(CantStart(), Log())
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await waitFor(remote.firstWindow, toShow: "no server address is set", check)
            check.expect(
                !(await text(of: remote.firstWindow)).contains("Open Settings"),
                "the page has a settings button")
            await closeAll(app, check)
        }

        static func cantStartSettingsButtonOpensSettings(_ check: Check) async {
            let app = running(RemoteAndSettings(), Log())
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await waitFor(remote.firstWindow, toShow: "Open Settings…", check)
            _ = await run(
                "document.querySelector('a[href=\"spar-remote:settings\"]').click(); 'ok'",
                in: remote.firstWindow)
            await check.waitFor("the settings window") { app.settingsWindow != nil }
            check.expect(app.windows.filter(\.isSettings).count == 1, "settings windows")
            await waitFor(remote.firstWindow, toShow: "Can't start Fixture", check)
            await closeAll(app, check)
        }

        static func defaultSizeSizesAndSavesRemoteWindow(_ check: Check) async {
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-remote-windows-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: file) }
            let first = running(Sized(), Log(), placements: file)
            _ = first.openInitialWindow()
            guard let remote = first.remote else {
                return check.expect(false, "the app has no remote group")
            }
            let expected = SavedWindowPlacement(
                Size(width: 800, height: 600), scale: spar_win_scale())
            let opened = remote.firstWindow.placement
            check.expect(
                opened.width == expected.width && opened.height == expected.height,
                "the size is \(opened.width) by \(opened.height)")
            await waitFor(remote.firstWindow, toShow: "Can't start", check)
            spar_win_set_placement(
                remote.firstWindow.handle, Int32(opened.x ?? 0), Int32(opened.y ?? 0), 700, 500, 0)
            let left = remote.firstWindow.placement
            remote.firstWindow.close()
            await check.waitFor("the window to close") { remote.windows.windows.isEmpty }

            // The size the user left it at wins over the default.
            let second = running(Sized(), Log(), placements: file)
            _ = second.openInitialWindow()
            guard let reopened = second.remote else {
                return check.expect(false, "the second app has no remote group")
            }
            let again = reopened.firstWindow.placement
            check.expect(
                again.width == left.width && again.height == left.height,
                "the size is \(again.width) by \(again.height), not \(left.width) by \(left.height)"
            )
            await closeAll(second, check)
        }

        // MARK: The app scheme

        static func remotePageCantReachAppScheme(_ check: Check) async {
            let app = running(Beside(), Log())
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await settled(remote.firstWindow, check)
            guard let local = app.open(id: localGroupID, value: nil) else {
                return check.expect(false, "no local window")
            }
            await check.waitFor("the local page", seconds: 90) {
                await evaluate(local.window.page, "document.body.innerText")?
                    .contains("local page") == true
            }
            // The app's own pages load from `app:`; the remote windows are in an environment of
            // their own, with a folder of their own and no handler for it.
            check.expect(Win32Page.schemeRequests > 0, "the host answered the local page")
            check.expect(local.window.page.environmentRole == 0, "the local page's environment")
            check.expect(
                remote.firstWindow.environmentRole == 1, "the remote window's environment")
            check.expect(
                local.window.page.userDataFolder != nil
                    && remote.firstWindow.userDataFolder == remote.userData.path
                    && local.window.page.userDataFolder != remote.firstWindow.userDataFolder,
                "the folders are \(String(describing: local.window.page.userDataFolder)) and \(String(describing: remote.firstWindow.userDataFolder))"
            )

            var opened: [URL] = []
            remote.openURL.launch = {
                opened.append($0)
                return true
            }
            let before = Win32Page.schemeRequests
            _ = await run(
                """
                window.__answer = 'pending';
                fetch('app://spar/index.html').then(
                  (answer) => { window.__answer = 'answered ' + answer.status; },
                  () => { window.__answer = 'refused'; });
                'ok'
                """, in: remote.firstWindow)
            await check.waitFor("the fetch to finish") {
                await run("window.__answer", in: remote.firstWindow) != "pending"
            }
            let answer = await run("window.__answer", in: remote.firstWindow)
            check.expect(answer == "refused", "the fetch was \(answer ?? "nothing")")
            // Nor can the page go there.
            _ = await run("location.href = 'app://spar/index.html'; 'ok'", in: remote.firstWindow)
            await idle(0.7)
            check.expect(
                Win32Page.schemeRequests == before, "a request reached the host's handler")
            check.expect(opened.isEmpty, "the page opened \(opened) outside")
            await closeAll(app, check)
        }
    }
#endif
