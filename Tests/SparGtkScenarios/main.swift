// End-to-end scenarios for the Linux host that need a real app's threading, each run as its own
// process.
//
// Under the test runner the main actor runs on Dispatch's worker threads, and launching a
// process, such as an extension's helper, can move it to another; GTK's GL context and
// WebKitGTK refuse that. Here, as in an app, the main thread runs GTK's loop and Swift's main
// queue with it. SparHostGTKTests launches one scenario per test and checks that it exits 0.
//
//   SparGtkScenarios <scenario>

#if os(Linux)
    import CGtk
    import Crypto
    import Foundation
    import SparBundleSigning
    import SparApp
    import SparCore
    import SparHostGTK
    import SparNative
    import SparRuntime

    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif

    /// Writes a line to standard error, which isn't buffered, so nothing is lost if the scenario
    /// is killed.
    func say(_ line: String) {
        FileHandle.standardError.write(Data("\(line)\n".utf8))
    }

    /// What a scenario checks, and how many checks failed.
    @MainActor
    final class Check {
        private(set) var failures = 0

        func expect(_ condition: Bool, _ message: @autoclosure () -> String, line: Int = #line) {
            if !condition {
                failures += 1
                say("[scenario] line \(line): \(message())")
            }
        }

        /// Waits up to `seconds` for `condition`, while the loop runs, and records a failure if
        /// it never holds.
        @discardableResult
        func waitFor(
            _ what: String, seconds: Double = 60, line: Int = #line,
            until condition: () async -> Bool
        ) async -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if await condition() {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            expect(false, "timed out waiting for \(what)", line: line)
            return false
        }
    }

    @MainActor
    func evaluate(_ page: GtkPage, _ script: String) async -> String? {
        await withCheckedContinuation { done in
            page.evaluate(script) { done.resume(returning: $0) }
        }
    }

    private struct StampInput: Codable {
        var city: String
    }

    private enum StampEvent: Codable {
        case stamped(city: String)
    }

    /// An app with a Stamps card, which shows what it reports.
    private struct Passport: View {
        @State private var status = "none"
        @State private var last = "none"

        var body: some View {
            VStack {
                Text("status: \(status)")
                Text("last stamp: \(last)")
                ExtensionView(
                    "stamps/card", input: StampInput(city: "Kyoto"),
                    onStatus: { (value: ExtensionStatus) in
                        switch value {
                        case .loading: status = "loading"
                        case .ready: status = "ready"
                        case .failed(let reason): status = "failed: \(reason)"
                        }
                    },
                    onEvent: { (event: StampEvent) in
                        if case .stamped(let city) = event {
                            last = city
                        }
                    }
                )
                .frame(height: 120)
            }
        }
    }

    /// A split view whose detail column has a toolbar with one button.
    private struct Toolbarred: View {
        @State private var taps = 0

        var body: some View {
            NavigationSplitView {
                Text("Sidebar")
            } detail: {
                Text("Taps \(taps)")
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) { Button("Add") { taps += 1 } }
                    }
            }
        }
    }

    private struct ToolbarScene: Scene {
        var body: some Scene {
            WindowGroup("Toolbar", id: "spar-test-toolbar") { Toolbarred() }
        }
    }

    private struct PassportScene: Scene {
        var body: some Scene {
            WindowGroup("Passport", id: "spar-test-passport") { Passport() }
        }
    }

    @MainActor
    enum Scenarios {
        static let all: [String: @MainActor (Check, UnsafeMutableRawPointer) async -> Void] = [
            "an-extension-renders-and-tells-the-app": extensionRendersAndTellsTheApp,
            "a-remote-app-shows-the-servers-app": remoteAppShowsTheServersApp,
            "a-remote-app-draws-the-sessions-menus-and-windows": remoteAppDrawsMenusAndWindows,
            "a-remote-app-signs-in-through-the-browser": remoteAppSignsInThroughTheBrowser,
            "a-lock-page-loads-in-a-frame-of-the-remote-window-and-resumes":
                lockPageLoadsInAFrameAndResumes,
            "the-desktop-cookie-goes-with-the-page-and-its-websocket": desktopCookieGoesWithThePage,
            "a-closure-app-starts-fails-tries-again-and-restarts": closureAppStartsAndRestarts,
            "a-toolbar-sits-below-the-safe-area-and-its-buttons-reach-swift":
                toolbarSitsBelowTheSafeArea,
        ]

        /// The apps the scenarios make, kept for as long as the process runs: a remote group
        /// holds its app weakly.
        static var apps: [GtkDesktopApplication] = []

        /// An app the way a test makes one, with `scene` and no saved window placements, whose
        /// remote group it returns; the app is kept.
        static func remoteApp(
            _ scene: some Scene, _ check: Check, _ application: UnsafeMutableRawPointer,
            name: String = "Fixture"
        ) -> GtkRemoteGroup? {
            let app = GtkDesktopApplication(
                name: name, application: application, placements: WindowPlacements(file: nil),
                scene: scene)
            apps.append(app)
            guard let remote = app.remote else {
                check.expect(false, "the app has no remote group")
                return nil
            }
            return remote
        }

        /// Runs a remote app as `RemoteApp.run` does, an app whose only scene is a remote window
        /// group, whose server's closure says when it has started and whose quit handler says
        /// when it ran, and quits it `how`: `sigterm` waits for the test to send SIGTERM,
        /// `last-window` closes its window, and `quit` chooses Quit. Doesn't return.
        static func runRemoteApp(quitting how: String) -> Never {
            GtkApplicationHost.run(name: "Spar Quit Scenario \(how)") {
                RemoteWindowGroup { _ in
                    say("[scenario] started")
                    switch how {
                    case "last-window":
                        Task { @MainActor in
                            // Once the window shows that nothing answers, as a person would.
                            for _ in 0..<200 {
                                guard let window = GtkApplicationHost.current?.remote?.firstWindow
                                else { break }
                                let shown = await withCheckedContinuation { done in
                                    window.evaluate("document.body ? document.body.innerText : ''")
                                    {
                                        done.resume(returning: $0 ?? "")
                                    }
                                }
                                if shown.contains("Can't reach") { break }
                                try? await Task.sleep(for: .milliseconds(50))
                            }
                            say("[scenario] closing the window")
                            GtkApplicationHost.current?.remote?.firstWindow.close()
                        }
                    case "quit":
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1))
                            _ = GtkApplicationHost.current?.menuBar.performStandard?(.quit)
                        }
                    default:
                        break
                    }
                    // Nothing answers here, so the window says so; the quit doesn't care.
                    return URL(string: "http://127.0.0.1:9/") ?? URL(fileURLWithPath: "/")
                }
                .onQuit(timeout: .seconds(3)) {
                    try? await Task.sleep(for: .milliseconds(200))
                    say("[scenario] quit handler ran")
                }
            }
        }

        /// A remote app whose server comes from a closure: it says it's starting, says why when
        /// the closure throws, runs the closure again on Try Again, which the server's page can't
        /// follow, and starts over on a restart.
        static func closureAppStartsAndRestarts(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            guard let products = Bundle.main.executableURL?.deletingLastPathComponent() else {
                return check.expect(false, "no executable folder")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let server = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let fixture = Process()
            fixture.executableURL = products.appendingPathComponent("ServerFixture")
            fixture.arguments = ["--port", "\(port)", "--open"]
            do {
                try fixture.run()
            } catch {
                return check.expect(false, "the fixture server didn't start: \(error)")
            }
            defer { fixture.terminate() }
            struct NoServer: LocalizedError {
                var errorDescription: String? { "no server address is set" }
            }
            @MainActor final class Runs {
                var count = 0
            }
            let runs = Runs()
            guard
                let remote = remoteApp(
                    RemoteWindowGroup { _ in
                        runs.count += 1
                        if runs.count == 1 { throw NoServer() }
                        // The server answers before the closure returns, as its contract says.
                        for _ in 0..<200 {
                            if (try? await URLSession.shared.data(from: server)) != nil { break }
                            try await Task.sleep(for: .milliseconds(50))
                        }
                        return server
                    }, check, application)
            else { return }
            let launch = remote.launch
            let text = { () async -> String in
                await withCheckedContinuation { done in
                    remote.evaluate("document.body ? document.body.innerText : ''") {
                        done.resume(returning: $0 ?? "")
                    }
                }
            }
            let run = { (script: String) async in
                _ = await withCheckedContinuation { done in
                    remote.evaluate(script) { done.resume(returning: $0) }
                }
            }
            remote.open()
            await check.waitFor("the can't-start page") {
                await text().contains("Can't start Fixture")
            }
            let shown = await text()
            check.expect(shown.contains("no server address is set"), "the page says \(shown)")
            await run("document.querySelector('a.spar-button').click(); 'ok'")
            await check.waitFor("the server's app") {
                await text().contains("Signed in as anonymous")
            }
            check.expect(runs.count == 2, "the closure ran \(runs.count) times")

            // The server's page can't follow the app's own link.
            await run("location.href = 'spar-remote:retry'; 'ok'")
            try? await Task.sleep(for: .milliseconds(300))
            check.expect(runs.count == 2, "the server's page reran the closure")

            await run(
                "[...document.querySelectorAll('button')].find((b) => b.innerText.startsWith('Count')).click(); 'ok'"
            )
            await check.waitFor("the count") { await text().contains("Count 1") }
            launch.restart?()
            await check.waitFor("a new session") { await text().contains("Count 0") }
            check.expect(runs.count == 3, "the closure ran \(runs.count) times")
            remote.close()
        }

        static func toolbarSitsBelowTheSafeArea(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            let app = GtkDesktopApplication(
                name: "Test", application: application, placements: WindowPlacements(file: nil),
                scene: ToolbarScene())
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            let page = window.window.page
            let text = { await evaluate(page, "document.body.textContent") ?? "" }
            await check.waitFor("the first render") { await text().contains("Taps 0") }
            let script = """
                (() => {
                  const bar = document.querySelector('[role=toolbar]');
                  const area = parseFloat(
                    getComputedStyle(document.documentElement).getPropertyValue('--spar-safe-area-top')) || 0;
                  return bar === null ? 'none' : String(bar.getBoundingClientRect().top >= area);
                })()
                """
            let below = await evaluate(page, script)
            check.expect(below == "true", "the bar is below the safe area: \(below ?? "nil")")
            _ = await evaluate(
                page,
                "[...document.querySelectorAll('[role=toolbar] button')].find((b) => b.textContent.trim() === 'Add').click(); 'ok'"
            )
            await check.waitFor("the click's update") { await text().contains("Taps 1") }
            for open in app.windows {
                open.window.close()
            }
        }

        /// Takes a string GLib allocated.
        private static func take(_ raw: UnsafeMutablePointer<CChar>?) -> String? {
            guard let raw else { return nil }
            defer { g_free(raw) }
            return String(cString: raw)
        }

        /// The application's menu bar: each item's label and action, menu by menu.
        private static func menuItems(_ application: UnsafeMutableRawPointer) -> [(
            label: String, action: String
        )] {
            guard let model = spar_application_menubar(application) else { return [] }
            var items: [(String, String)] = []
            for menu in 0..<spar_menu_model_count(model) {
                items.append((take(spar_menu_model_string(model, menu, "label")) ?? "", ""))
                guard let submenu = spar_menu_model_link(model, menu, "submenu") else { continue }
                for section in 0..<spar_menu_model_count(submenu) {
                    guard let entries = spar_menu_model_link(submenu, section, "section") else {
                        continue
                    }
                    for item in 0..<spar_menu_model_count(entries) {
                        items.append(
                            (
                                take(spar_menu_model_string(entries, item, "label")) ?? "",
                                take(spar_menu_model_string(entries, item, "action")) ?? ""
                            ))
                    }
                    spar_object_unref(entries)
                }
                spar_object_unref(submenu)
            }
            return items
        }

        /// The `spar-desktop` cookie, set in the store every web view shares, goes with the page's
        /// request, its fetches and its WebSocket's upgrade to a loopback server
        /// (`Tests/CookieProbe/cookie-probe.py`, which logs each request's cookies), and is a
        /// session cookie that the page's script can't read.
        static func desktopCookieGoesWithThePage(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("CookieProbe/cookie-probe.py")
            let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
            guard
                let python = (path.split(separator: ":").map(String.init) + ["/usr/bin"])
                    .map({ URL(fileURLWithPath: $0).appendingPathComponent("python3") })
                    .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
            else {
                return check.expect(false, "python3 isn't on PATH to run the cookie probe")
            }
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-cookie-probe-\(UUID().uuidString).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            defer { try? FileManager.default.removeItem(at: log) }
            let probe = Process()
            probe.executableURL = python
            probe.arguments = [script.path, log.path]
            do {
                try probe.run()
            } catch {
                return check.expect(false, "the cookie probe didn't start: \(error)")
            }
            defer { probe.terminate() }
            let records = { () -> [[String: Any]] in
                ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                    .split(separator: "\n")
                    .compactMap {
                        try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
                    }
            }
            await check.waitFor("the probe's port") { records().first?["port"] is Int }
            guard let port = records().first?["port"] as? Int,
                let server = URL(string: "http://127.0.0.1:\(port)/")
            else { return }

            guard
                let remote = remoteApp(
                    RemoteWindowGroup(server: server), check, application, name: "Probe")
            else { return }
            let secret = UUID().uuidString
            guard let cookie = DesktopCookie(secret: secret, for: server) else {
                return check.expect(false, "no cookie for \(server)")
            }
            await remote.setCookie(cookie)
            remote.open()
            await check.waitFor("the page's WebSocket") { remote.windowTitle == "Socket open" }
            let seen = records()
            for path in ["/", "/probe.txt", "/session"] {
                let request = seen.first { $0["path"] as? String == path }
                check.expect(
                    (request?["cookie"] as? String)?.contains("spar-desktop=\(secret)") == true,
                    "\(path) carried \(String(describing: request?["cookie"])); the probe saw \(seen)"
                )
            }
            check.expect(
                seen.first { $0["path"] as? String == "/session" }?["upgrade"] as? Bool == true,
                "/session wasn't a WebSocket upgrade: \(seen)")
            let stored = await remote.cookies(for: server)
            say("[scenario] the store has: \(stored)")
            check.expect(
                stored.contains(
                    "spar-desktop=\(secret) domain=127.0.0.1 httponly=1 session=1 samesite=2"),
                "the store has \(stored)")
            let visible = await withCheckedContinuation { done in
                remote.evaluate("document.cookie") { done.resume(returning: $0 ?? "") }
            }
            check.expect(!visible.contains("spar-desktop"), "the page reads \(visible)")
            await remote.removeCookie(cookie)
            let left = await remote.cookies(for: server)
            check.expect(!left.contains("spar-desktop"), "the cookie stayed: \(left)")
            remote.close()
        }

        /// What the user's browser does with the sign-in address the app hands it.
        /// What the scenario has the browser do, and the addresses it was asked to open.
        @MainActor
        final class Played {
            var mode = BrowserMode.approve
            var opened: [URL] = []
        }

        enum BrowserMode {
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
        final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
            private let lock = NSLock()
            private var target: URL?

            var location: URL? { lock.withLock { target } }

            func urlSession(
                _ session: URLSession, task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse,
                newRequest request: URLRequest,
                completionHandler: @escaping (URLRequest?) -> Void
            ) {
                lock.withLock { target = request.url }
                completionHandler(nil)
            }
        }

        /// The user's browser, as a scenario plays it: it asks the server's sign-in page for the
        /// callback, as the browser would without the app's cookies, and goes to the app's
        /// loopback listener with it.
        static func browse(
            _ url: URL, mode: BrowserMode, _ check: Check,
            opened: @escaping @MainActor (URL) -> Void
        ) {
            opened(url)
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
        static func remoteAppSignsInThroughTheBrowser(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            guard let products = Bundle.main.executableURL?.deletingLastPathComponent() else {
                return check.expect(false, "no executable folder")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let server = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let fixture = Process()
            fixture.executableURL = products.appendingPathComponent("ServerFixture")
            fixture.arguments = ["--port", "\(port)", "--sign-in"]
            do {
                try fixture.run()
            } catch {
                return check.expect(false, "the fixture server didn't start: \(error)")
            }
            defer { fixture.terminate() }
            guard let remote = remoteApp(RemoteWindowGroup(server: server), check, application)
            else { return }
            let text = { () async -> String in
                await withCheckedContinuation { done in
                    remote.evaluate("document.body ? document.body.innerText : ''") {
                        done.resume(returning: $0 ?? "")
                    }
                }
            }
            let run = { (script: String) async in
                _ = await withCheckedContinuation { done in
                    remote.evaluate(script + "; 'ok'") { done.resume(returning: $0) }
                }
            }
            let clickSignIn = {
                await run(
                    "[...document.querySelectorAll('button')].find((b) => b.innerText.startsWith('Sign in')).click()"
                )
            }
            // The addresses the browser was asked to open, and what it does with them.
            let played = Played()
            remote.openURL.launch = { url in
                browse(url, mode: played.mode, check) { played.opened.append($0) }
                return true
            }
            remote.open()
            // The fixture's server may still be starting: Try Again until it answers.
            await check.waitFor("the sign-in page") {
                let shown = await text()
                if shown.contains("Can't reach") {
                    remote.load()
                    try? await Task.sleep(for: .milliseconds(500))
                }
                return shown.contains("Ready to sign in")
            }
            let tryAgain = {
                await run("document.querySelector('a.spar-button').click()")
                await check.waitFor("the sign-in page again") {
                    await text().contains("Ready to sign in")
                }
            }

            // A callback with another state signs nobody in.
            played.mode = .forgedState
            await clickSignIn()
            await check.waitFor("the can't-sign-in page") {
                await text().contains("The sign-in didn't come back to this window.")
            }
            await tryAgain()

            // A declined sign-in neither.
            played.mode = .declined
            await clickSignIn()
            await check.waitFor("the declined page") {
                await text().contains("The sign-in was declined.")
            }
            await tryAgain()

            // The listener refuses another path, and goes on waiting for the callback.
            played.mode = .otherPathFirst
            await clickSignIn()
            await check.waitFor("the window to be signed in") {
                await text().contains("Signed in as Ada")
            }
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
            await check.waitFor("the desktop session") { await text().contains("Client desktop") }

            // A user who closes the browser and cancels, and one who takes too long, are signed
            // out; the cookie from the sign-in above is gone before each.
            remote.signIn.timeout = .milliseconds(1500)
            played.mode = .wait
            await run("location.assign('/sign-in?return=/')")
            await check.waitFor("the sign-in page for the last two") {
                await text().contains("Ready to sign in")
            }
            await clickSignIn()
            await check.waitFor("the waiting page") {
                await text().contains("Continue signing in in your browser")
            }
            await check.waitFor("the timeout") {
                await text().contains("The sign-in took too long.")
            }
            check.expect(!remote.signIn.isActive, "the sign-in is still running after the timeout")
            // Try Again loads the server, which still has the window signed in from before.
            await run("document.querySelector('a.spar-button').click()")
            await check.waitFor("the signed-in app") { await text().contains("Signed in as Ada") }
            await run("location.assign('/sign-in')")
            await check.waitFor("the sign-in page once more") {
                await text().contains("Ready to sign in")
            }
            remote.signIn.timeout = .seconds(600)
            await clickSignIn()
            await check.waitFor("the waiting page again") {
                await text().contains("Continue signing in in your browser")
            }
            await run("location.href = 'spar-remote:cancel'")
            await check.waitFor("the cancelled page") {
                await text().contains("The sign-in was cancelled.")
            }
            check.expect(!remote.signIn.isActive, "the sign-in is still running after Cancel")
            remote.close()
        }

        /// A desktop app whose session suspends its window: the server's lock page loads in a
        /// frame of the window, reaches the desktop bridge through its parent, and unlocking
        /// brings the app back with its state.
        static func lockPageLoadsInAFrameAndResumes(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            guard let products = Bundle.main.executableURL?.deletingLastPathComponent() else {
                return check.expect(false, "no executable folder")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let server = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let fixture = Process()
            fixture.executableURL = products.appendingPathComponent("ServerFixture")
            fixture.arguments = ["--port", "\(port)", "--open", "--lock"]
            do {
                try fixture.run()
            } catch {
                return check.expect(false, "the fixture server didn't start: \(error)")
            }
            defer { fixture.terminate() }
            guard let remote = remoteApp(RemoteWindowGroup(server: server), check, application)
            else { return }
            let text = { () async -> String in
                await withCheckedContinuation { done in
                    remote.evaluate("document.body ? document.body.innerText : ''") {
                        done.resume(returning: $0 ?? "")
                    }
                }
            }
            let frameText = { () async -> String in
                await withCheckedContinuation { done in
                    remote.evaluate(
                        """
                        (function () {
                          var frame = document.querySelector('iframe.spar-suspended');
                          return frame && frame.contentDocument ? frame.contentDocument.body.innerText : '';
                        })()
                        """
                    ) { done.resume(returning: $0 ?? "") }
                }
            }
            let run = { (script: String) async in
                _ = await withCheckedContinuation { done in
                    remote.evaluate(script + "; 'ok'") { done.resume(returning: $0) }
                }
            }
            remote.open()
            // The fixture's server may still be starting: Try Again until it answers.
            await check.waitFor("the server's app") {
                let shown = await text()
                if shown.contains("Can't reach") {
                    remote.load()
                    try? await Task.sleep(for: .milliseconds(500))
                }
                return shown.contains("Count 0")
            }
            // What the page's connections do from here on, for the failure's report.
            await run(
                """
                (function () {
                  var Original = window.WebSocket;
                  window.sparSockets = [];
                  var Logged = function (url, protocols) {
                    var socket = new Original(url);
                    var log = function (entry) { window.sparSockets.push(entry); };
                    log('new ' + url.replace(/^.*\\/session/, ''));
                    socket.addEventListener('open', function () { log('open'); });
                    var send = socket.send.bind(socket);
                    socket.send = function (data) { log('send ' + String(data).slice(0, 70)); send(data); };
                    socket.addEventListener('close', function (e) { log('close ' + e.code); });
                    socket.addEventListener('message', function (e) {
                      log(typeof e.data === 'string' ? e.data.slice(0, 80) : 'frame ' + e.data.byteLength);
                    });
                    return socket;
                  };
                  Logged.prototype = Original.prototype;
                  window.WebSocket = Logged;
                })()
                """)
            await run(
                "[...document.querySelectorAll('button')].find((b) => b.innerText.startsWith('Count')).click()"
            )
            await check.waitFor("the count") { await text().contains("Count 1") }
            await run(
                "[...document.querySelectorAll('button')].find((b) => b.innerText.startsWith('Lock')).click()"
            )
            let found = await check.waitFor("the lock page in its frame") {
                await frameText().contains("The fixture is locked")
            }
            if !found {
                let details = await withCheckedContinuation { done in
                    remote.evaluate(
                        """
                        (function () {
                          var frames = document.querySelectorAll('iframe');
                          var frame = frames[0];
                          var ready = 'none';
                          var doc = 'none';
                          try { ready = frame.contentDocument ? frame.contentDocument.readyState : 'no document'; } catch (e) { ready = String(e); }
                          return JSON.stringify({ frames: frames.length, src: frame ? frame.src : '', ready: ready,
                            location: String(location), text: document.body.innerText.slice(0, 200) });
                        })()
                        """
                    ) { done.resume(returning: $0 ?? "no answer") }
                }
                say("[scenario] the window shows \(details)")
            }
            // The bridge is the top frame's, which the lock page reaches through its parent.
            let lockPage = await frameText()
            check.expect(lockPage.contains("Hand-off available"), "the lock page says \(lockPage)")
            await run(
                "document.querySelector('iframe.spar-suspended').contentDocument.getElementById('unlock').click()"
            )
            let back = await check.waitFor("the app to come back") {
                let shown = await text()
                return shown.contains("Count 1") && shown.contains("Suspended no")
            }
            if !back {
                let details = await withCheckedContinuation { done in
                    remote.evaluate(
                        """
                        JSON.stringify({
                          frames: document.querySelectorAll('iframe').length,
                          app: document.getElementById('app') ? document.getElementById('app').children.length : -1,
                          resume: typeof (window.sparSession && window.sparSession.resume),
                          status: [...document.querySelectorAll('.spar-connection-status')].map((e) => e.hidden + ':' + e.textContent),
                          sockets: window.sparSockets,
                          text: document.body.innerText.slice(0, 400)
                        })
                        """
                    ) { done.resume(returning: $0 ?? "no answer") }
                }
                say("[scenario] after the unlock the window shows \(details)")
            }
            remote.close()
        }

        /// A desktop app whose session sends its menu bar, which GTK shows as the application's
        /// menus, and opens a note in a window of its own, which joins the session.
        static func remoteAppDrawsMenusAndWindows(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            guard let products = Bundle.main.executableURL?.deletingLastPathComponent() else {
                return check.expect(false, "no executable folder")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let server = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let fixture = Process()
            fixture.executableURL = products.appendingPathComponent("ServerFixture")
            fixture.arguments = ["--port", "\(port)", "--open"]
            do {
                try fixture.run()
            } catch {
                return check.expect(false, "the fixture server didn't start: \(error)")
            }
            defer { fixture.terminate() }
            guard let remote = remoteApp(RemoteWindowGroup(server: server), check, application)
            else { return }
            let text = { (window: GtkRemoteWindow) async -> String in
                await withCheckedContinuation { done in
                    window.evaluate("document.body ? document.body.innerText : ''") {
                        done.resume(returning: $0 ?? "")
                    }
                }
            }
            let click = { (label: String, window: GtkRemoteWindow) async in
                _ = await withCheckedContinuation { done in
                    window.evaluate(
                        "[...document.querySelectorAll('button')].find((b) => b.innerText.startsWith('\(label)')).click(); 'ok'"
                    ) { done.resume(returning: $0) }
                }
            }
            let labels = { menuItems(application).map(\.label) }
            remote.open()
            // The fixture's server may still be starting: Try Again until it answers.
            await check.waitFor("the server's app") {
                let shown = await text(remote.firstWindow)
                if shown.contains("Can't reach") {
                    remote.load()
                    try? await Task.sleep(for: .milliseconds(500))
                }
                return shown.contains("Shared 0")
            }
            await check.waitFor("the session's menus") { labels().contains("Add One") }
            check.expect(
                Array(labels().prefix(1)) == ["File"],
                "the menus start with \(labels().prefix(3))")
            guard let add = menuItems(application).first(where: { $0.label == "Add One" })?.action
            else { return check.expect(false, "no Add One") }
            // The menu names the action `app.<name>`; the application knows it as `<name>`.
            spar_application_activate_action(
                application, add.replacingOccurrences(of: "app.", with: ""))
            await check.waitFor("the command to run") {
                await text(remote.firstWindow).contains("Shared 1")
            }

            await click("Open note 1", remote.firstWindow)
            await check.waitFor("the note's window") { remote.windows.windows.count == 2 }
            guard remote.windows.windows.count == 2 else { return }
            let note = remote.windows.windows[1]
            check.expect(note.identity.window == "2", "the note is window \(note.identity.window)")
            await check.waitFor("the note") { await text(note).contains("Note 1") }

            remote.windows.keyChanged(remote.firstWindow, isKey: true)
            await check.waitFor("the main window's menus") {
                labels().contains("Frontmost: Main")
            }
            remote.windows.keyChanged(remote.firstWindow, isKey: false)
            remote.windows.keyChanged(note, isKey: true)
            await check.waitFor("the note's menus") { labels().contains("Frontmost: Note 1") }

            await click("Close note", note)
            await check.waitFor("the note to close") { remote.windows.windows.count == 1 }
            await click("Count", remote.firstWindow)
            await check.waitFor("the main window to carry on") {
                await text(remote.firstWindow).contains("Count 1")
            }
            remote.close()
        }

        /// A desktop app whose page comes from the fixture server, built beside the scenarios:
        /// it shows the server's app as a desktop session, opens other links outside, and says
        /// when the server can't be reached, until it can.
        static func remoteAppShowsTheServersApp(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            guard let products = Bundle.main.executableURL?.deletingLastPathComponent() else {
                return check.expect(false, "no executable folder")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let server = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            guard let remote = remoteApp(RemoteWindowGroup(server: server), check, application)
            else { return }
            var opened: [URL] = []
            remote.openURL.launch = {
                opened.append($0)
                return true
            }
            let text = { () async -> String in
                await withCheckedContinuation { done in
                    remote.evaluate("document.body ? document.body.innerText : ''") {
                        done.resume(returning: $0 ?? "")
                    }
                }
            }
            let run = { (script: String) async in
                _ = await withCheckedContinuation { done in
                    remote.evaluate(script) { done.resume(returning: $0) }
                }
            }
            // Nothing answers yet.
            remote.open()
            await check.waitFor("the unreachable page") {
                await text().contains("Can't reach Fixture")
            }

            let fixture = Process()
            fixture.executableURL = products.appendingPathComponent("ServerFixture")
            fixture.arguments = ["--port", "\(port)", "--open"]
            do {
                try fixture.run()
            } catch {
                return check.expect(false, "the fixture server didn't start: \(error)")
            }
            defer { fixture.terminate() }
            // Try Again, as a person would, until the server has started and answers.
            await check.waitFor("the server's app") {
                let shown = await text()
                if shown.contains("Can't reach") {
                    await run("document.querySelector('a.spar-button').click(); 'ok'")
                    try? await Task.sleep(for: .milliseconds(500))
                }
                return shown.contains("Signed in as anonymous")
            }
            await check.waitFor("a desktop session") { await text().contains("Client desktop") }
            check.expect(
                remote.userAgent.contains(RemotePolicy.userAgentToken),
                "the user agent is \(remote.userAgent)")
            await check.waitFor("the page's title on the window") {
                remote.windowTitle == "Fixture"
            }

            await run("location.href = 'https://docs.example/help'; 'ok'")
            await run("window.open('https://news.example/'); 'ok'")
            await check.waitFor("the links to open outside") { opened.count == 2 }
            // Each opens on its own; the order they're decided in is WebKit's.
            check.expect(
                opened.map(\.absoluteString).sorted() == [
                    "https://docs.example/help", "https://news.example/",
                ],
                "opened \(opened)")
            check.expect(
                remote.address?.host == "127.0.0.1",
                "the window went to \(String(describing: remote.address))")
            // A Link is an anchor with a target: a click opens it outside, and the window stays.
            opened = []
            await run(
                "[...document.querySelectorAll('a')].find((a) => a.innerText.startsWith('Help link')).click(); 'ok'"
            )
            await check.waitFor("the link to open outside") { opened.count == 1 }
            await run(
                "[...document.querySelectorAll('a')].find((a) => a.innerText.startsWith('File link')).click(); 'ok'"
            )
            try? await Task.sleep(for: .milliseconds(300))
            check.expect(
                opened.map(\.absoluteString) == ["https://docs.example/help"],
                "the links opened \(opened)")
            check.expect(
                remote.address?.host == "127.0.0.1",
                "a link moved the window to \(String(describing: remote.address))")
            // The app's own openURL crosses the page and the bridge to the desktop app, which
            // hands what its policy allows to the system (here, the seam) and answers.
            let click = { (label: String) async in
                await run(
                    "[...document.querySelectorAll('button')].find((b) => b.innerText.startsWith('\(label)')).click(); 'ok'"
                )
            }
            opened = []
            await click("Help address")
            await check.waitFor("the app's link to open") {
                await text().contains("https://docs.example/help opened: true")
            }
            await click("File address")
            await check.waitFor("a file link to be refused") {
                await text().contains("file:///etc/hosts opened: false")
            }
            await click("Custom address")
            await check.waitFor("a custom scheme to be refused") {
                await text().contains("slack://open opened: false")
            }
            check.expect(
                opened.map(\.absoluteString) == ["https://docs.example/help"],
                "the app's links opened \(opened)")
            await run(
                "[...document.querySelectorAll('button')].find((b) => b.innerText.startsWith('Count')).click(); 'ok'"
            )
            await check.waitFor("the app to answer") { await text().contains("Count 1") }
            remote.close()
        }

        static func extensionRendersAndTellsTheApp(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            // A flat bundle of the real Stamps helper, signed with a key of the scenario's own.
            guard let products = Bundle.main.executableURL?.deletingLastPathComponent() else {
                return check.expect(false, "no executable folder")
            }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "spar-gtk-extensions-\(UUID().uuidString)", isDirectory: true)
            let bundle = directory.appendingPathComponent("stamps.sparextension", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let extensions: DesktopExtensions
            do {
                try FileManager.default.createDirectory(
                    at: bundle, withIntermediateDirectories: true)
                try FileManager.default.copyItem(
                    at: products.appendingPathComponent("Stamps"),
                    to: bundle.appendingPathComponent("Stamps"))
                try Data(
                    #"{"id":"stamps","protocol":[5,5],"elements":["card"],"executable":"Stamps"}"#
                        .utf8
                ).write(to: bundle.appendingPathComponent("manifest.json"))
                let key = Curve25519.Signing.PrivateKey()
                _ = try BundleSigning.sign(bundle, with: key)
                extensions = DesktopExtensions(
                    directories: [directory],
                    trust: BundleSignatureTrust(
                        key: try BundlePublicKey(
                            base64: key.publicKey.rawRepresentation.base64EncodedString())),
                    report: { _, message in say("[scenario] extensions: \(message)") })
            } catch {
                return check.expect(false, "couldn't make the signed bundle: \(error)")
            }
            let app = GtkDesktopApplication(
                name: "Test", application: application, placements: WindowPlacements(file: nil),
                extensions: extensions, scene: PassportScene())
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            let text = { await evaluate(window.window.page, "document.body.innerText") ?? "" }
            await check.waitFor("the card to be ready") { await text().contains("status: ready") }
            await check.waitFor("the card") { await text().contains("Passport: Kyoto") }
            check.expect(extensions.launchCount == 1, "launched \(extensions.launchCount) times")
            // The card's button, inside the instance's own root, tells the app.
            _ = await evaluate(
                window.window.page,
                "[...document.querySelectorAll('[data-spar-extension] button')].find((b) => b.innerText.trim() === 'Stamp').click(); 'ok'"
            )
            await check.waitFor("the stamp to reach the app") {
                await text().contains("last stamp: Kyoto")
            }
            if !(await text().contains("last stamp: Kyoto")) {
                say("[scenario] the page shows: \(await text())")
            }
            for open in app.windows {
                open.window.close()
            }
        }
    }

    let arguments = CommandLine.arguments.dropFirst()
    // A remote app that runs as an app does, with its own GtkApplication, until it quits.
    if arguments.first == "a-remote-app-runs-its-quit-handler",
        let how = arguments.dropFirst().first
    {
        MainActor.assumeIsolated { Scenarios.runRemoteApp(quitting: how) }
    }
    guard let name = arguments.first, let scenario = Scenarios.all[name] else {
        print("usage: SparGtkScenarios <\(Scenarios.all.keys.sorted().joined(separator: "|"))>")
        exit(2)
    }
    gtk_init()
    guard
        let application = spar_application_new(
            "dev.spar.scenarios.gtk\(UInt32.random(in: 0...UInt32.max))"),
        spar_application_register(application) != 0
    else {
        say("[scenario] the session bus is missing")
        exit(1)
    }
    // Swift's main queue runs on GTK's loop, on this thread, as in an app.
    MainLoop.runMainQueueInGTK()
    let loop = g_main_loop_new(nil, 0)
    Task { @MainActor in
        let check = Check()
        await scenario(check, application)
        say(check.failures == 0 ? "[scenario] passed" : "[scenario] failed")
        exit(check.failures == 0 ? 0 : 1)
    }
    g_main_loop_run(loop)
#else
    print("SparGtkScenarios runs on Linux only")
#endif
