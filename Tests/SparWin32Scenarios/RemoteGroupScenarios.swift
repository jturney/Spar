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
