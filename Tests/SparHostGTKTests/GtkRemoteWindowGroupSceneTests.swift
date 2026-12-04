#if os(Linux)
    import CGtk
    import Foundation
    import SparApp
    import SparCore
    import SparMenus
    import SparRuntime
    import Testing

    @testable import SparHostGTK
    @testable import SparNative

    /// What happens, in order, and how often the app quit.
    @MainActor
    private final class Log {
        var entries: [String] = []
        var quits = 0
    }

    private let localGroupID = "spar-test-remote-local"

    private struct NoServer: LocalizedError {
        var errorDescription: String? { "no server address is set" }
    }

    /// Nothing listens there: the window says so at once.
    private let nowhere = URL(string: "http://127.0.0.1:1/") ?? URL(fileURLWithPath: "/")

    /// A remote window group beside a local group with commands of its own, and settings.
    private struct Beside: Scene {
        let log: Log

        var body: some Scene {
            RemoteWindowGroup(server: nowhere)
            WindowGroup("Local", id: localGroupID) { Text("local page") }
                .commands {
                    CommandMenu("Tools") {
                        Button("Local Tool") { log.entries.append("tool") }
                    }
                    CommandGroup(after: .appInfo) {
                        Button("Switch Server…") { log.entries.append("switch") }
                    }
                }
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
            RemoteWindowGroup { _ in throw NoServer() }
                .defaultSize(width: 1280, height: 800)
        }
    }

    /// What the server's session puts in its menus.
    private struct SessionCommands: Commands {
        var body: some Commands {
            CommandMenu("Station") {
                Button("New Station") {}
                Button("Pinned") {}
            }
            CommandGroup(replacing: .help) {
                Button("Station Help") {}
            }
        }
    }

    /// A remote window group beside local windows and settings in one app on GTK: the merged
    /// bar, the window that owns it, quitting, the can't-start page's settings button and the
    /// `app` scheme.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(3)))
    struct GtkRemoteWindowGroupSceneTests {
        private let application: UnsafeMutableRawPointer
        private let placementsFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-remote-windows-\(UUID().uuidString).json")

        init() throws {
            gtk_init()
            application = try #require(
                spar_application_new("dev.spar.tests.remote\(UInt32.random(in: 0...UInt32.max))"))
            #expect(spar_application_register(application) != 0, "the session bus is missing")
        }

        /// An app the way the GTK host runs it: held, and quitting itself, with the end of the
        /// quit recorded instead of ending the process.
        private func running(_ scene: any Scene, _ log: Log) -> GtkDesktopApplication {
            let app = GtkDesktopApplication(
                name: "Fixture", application: application,
                placements: WindowPlacements(file: placementsFile), scene: scene)
            app.quitCoordinator.quit = { log.quits += 1 }
            app.keepRunning()
            return app
        }

        private func pump(
            _ what: String, seconds: Double = 30, sourceLocation: SourceLocation = #_sourceLocation,
            until condition: () async -> Bool
        ) async {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                for _ in 0..<200 where g_main_context_iteration(nil, 0) != 0 {}
                if await condition() { return }
                try? await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        private func idle(_ seconds: Double) async {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                for _ in 0..<200 where g_main_context_iteration(nil, 0) != 0 {}
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        private func evaluate(_ script: String, in window: GtkRemoteWindow) async -> String? {
            var result: String??
            window.evaluate(script) { result = .some($0) }
            await pump("the script \(script)", seconds: 10) { result != nil }
            return result ?? nil
        }

        private func evaluate(_ script: String, in page: GtkPage) async -> String? {
            var result: String??
            page.evaluate(script) { result = .some($0) }
            await pump("the script \(script)", seconds: 10) { result != nil }
            return result ?? nil
        }

        private func text(of window: GtkRemoteWindow) async -> String {
            await evaluate("document.body ? document.body.innerText : ''", in: window) ?? ""
        }

        private func waitFor(
            _ window: GtkRemoteWindow, toShow shown: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async {
            var last = ""
            await pump("the page to show \(shown)", sourceLocation: sourceLocation) {
                last = await text(of: window)
                return last.contains(shown)
            }
            if !last.contains(shown) {
                Issue.record(
                    "the page shows \(last) at \(String(describing: window.address))",
                    sourceLocation: sourceLocation)
            }
        }

        /// Waits until the window's first load is over: a server that nothing answers leaves
        /// the page blank, so the window's page isn't the server's and may close at once.
        private func settled(_ window: GtkRemoteWindow) async {
            await pump("the first load to end") {
                window.address?.absoluteString == "about:blank"
            }
        }

        private func take(_ raw: UnsafeMutablePointer<CChar>?) -> String? {
            guard let raw else { return nil }
            defer { g_free(raw) }
            return String(cString: raw)
        }

        /// The application's menu bar: each menu's title, and the labels of its items, a "-"
        /// between sections.
        private func menus() -> [(title: String, items: [String])] {
            guard let model = spar_application_menubar(application) else { return [] }
            var menus: [(String, [String])] = []
            for menu in 0..<spar_menu_model_count(model) {
                let title = take(spar_menu_model_string(model, menu, "label")) ?? ""
                var items: [String] = []
                if let submenu = spar_menu_model_link(model, menu, "submenu") {
                    for section in 0..<spar_menu_model_count(submenu) {
                        guard let entries = spar_menu_model_link(submenu, section, "section")
                        else { continue }
                        if !items.isEmpty { items.append("-") }
                        for item in 0..<spar_menu_model_count(entries) {
                            items.append(take(spar_menu_model_string(entries, item, "label")) ?? "")
                        }
                        spar_object_unref(entries)
                    }
                    spar_object_unref(submenu)
                }
                menus.append((title, items))
            }
            return menus
        }

        private func titles() -> [String] { menus().map(\.title) }

        private func items(in title: String) -> [String] {
            menus().first { $0.title == title }?.items ?? []
        }

        /// The action the menu item labelled `label` runs, as the application knows it.
        private func action(_ label: String) -> String? {
            guard let model = spar_application_menubar(application) else { return nil }
            for menu in 0..<spar_menu_model_count(model) {
                guard let submenu = spar_menu_model_link(model, menu, "submenu") else { continue }
                defer { spar_object_unref(submenu) }
                for section in 0..<spar_menu_model_count(submenu) {
                    guard let entries = spar_menu_model_link(submenu, section, "section")
                    else { continue }
                    defer { spar_object_unref(entries) }
                    for item in 0..<spar_menu_model_count(entries)
                    where take(spar_menu_model_string(entries, item, "label")) == label {
                        return take(spar_menu_model_string(entries, item, "action"))?
                            .replacingOccurrences(of: "app.", with: "")
                    }
                }
            }
            return nil
        }

        /// The session's bar as a server sends it, for a Linux desktop app.
        private func sessionBar() throws -> RemoteMenuBar {
            var bars: [RemoteMenuBar] = []
            let menus = RemoteMenus(
                appName: "Stations", commandSources: [{ SessionCommands() }],
                keyWindow: KeyWindowValues(), platform: .linux, send: { bars.append($0) })
            _ = menus
            return try #require(bars.last)
        }

        private func closeAll(_ app: GtkDesktopApplication) async {
            for window in app.windows {
                window.window.close()
            }
            app.remote?.close()
            await pump("every window to close") {
                app.windows.isEmpty && (app.remote?.windows.windows.isEmpty ?? true)
            }
        }

        /// An app with a remote group beside a local one and settings, whose remote window has
        /// shown that nothing answers and which has been sent the session's menus.
        private func besideApp(_ log: Log) async throws -> GtkDesktopApplication {
            let app = running(Beside(log: log), log)
            #expect(app.openInitialWindow() == nil, "the remote group is first, so it opens")
            let remote = try #require(app.remote)
            await settled(remote.firstWindow)
            remote.sessionSent(try sessionBar())
            return app
        }

        // MARK: Beside local windows

        @Test func aRemoteGroupSitsBesideALocalGroupAndSettingsInOneApp() async throws {
            let log = Log()
            let app = try await besideApp(log)
            let remote = try #require(app.remote)
            #expect(remote.windows.windows.count == 1)
            #expect(app.windows.isEmpty, "only the remote window opened at launch")
            let local = try #require(app.open(id: localGroupID, value: nil))
            await pump("the local page") {
                await evaluate("document.body.innerText", in: local.window.page)?
                    .contains("local page") == true
            }
            _ = try #require(app.openSettings())
            #expect(app.windows.count == 2)
            #expect(remote.windows.windows.count == 1)
            await closeAll(app)
        }

        @Test func aRemoteGroupAfterALocalOneDoesntOpenAtLaunch() async throws {
            let app = running(LocalFirst(), Log())
            let opened = try #require(app.openInitialWindow())
            #expect(opened.groupID == localGroupID)
            #expect(app.remote?.windows.windows.isEmpty == true)
            await closeAll(app)
        }

        // MARK: The merged bar

        @Test func theMergedBarHasTheSessionsMenusAndTheAppsInTheRulesPlaces() async throws {
            let log = Log()
            let app = try await besideApp(log)
            #expect(titles() == ["File", "Edit", "Station", "Tools", "Help"])
            // Settings is Preferences, in File above Quit.
            #expect(Array(items(in: "File").suffix(3)) == ["Preferences", "-", "Quit"])
            // The app's own commands: its menu before Help, and its item after About.
            #expect(items(in: "Tools") == ["Local Tool"])
            #expect(Array(items(in: "Help").suffix(2)) == ["About Stations", "Switch Server…"])
            #expect(items(in: "Station") == ["New Station", "Pinned"])
            // The app's commands run here.
            let tool = try #require(action("Local Tool"))
            spar_application_activate_action(application, tool)
            let switchServer = try #require(action("Switch Server…"))
            spar_application_activate_action(application, switchServer)
            #expect(log.entries == ["tool", "switch"])
            await closeAll(app)
        }

        @Test func preferencesOpensOneSettingsWindowFromARemoteWindowsMenu() async throws {
            let app = try await besideApp(Log())
            let preferences = try #require(action("Preferences"))
            let accelerator = take(
                spar_application_accelerator(application, "app." + preferences))
            #expect(accelerator == GtkMenuBar.accelerator(KeyboardShortcut(",")))
            spar_application_activate_action(application, preferences)
            #expect(app.settingsWindow != nil)
            spar_application_activate_action(application, preferences)
            #expect(app.windows.filter(\.isSettings).count == 1, "never two")
            await closeAll(app)
        }

        @Test func aRemoteWindowAndALocalWindowEachOwnTheBarWhenActive() async throws {
            let app = try await besideApp(Log())
            let remote = try #require(app.remote)
            let local = try #require(app.open(id: localGroupID, value: nil))
            // Checked straight after each change, before GTK's own notices are handled.
            local.window.onActiveChange?(true)
            #expect(
                titles().filter { $0 != "Debug" } == ["File", "Edit", "Tools", "Help"],
                "the app's own bar: \(titles())")
            #expect(!titles().contains("Station"))
            local.window.onActiveChange?(false)
            remote.firstWindow.activeChanged(true)
            #expect(titles() == ["File", "Edit", "Station", "Tools", "Help"])
            local.window.onActiveChange?(true)
            #expect(!titles().contains("Station"))
            await closeAll(app)
        }

        @Test func theBarIsTheAppsOwnUntilTheSessionSendsMenusAndAfterTheLastRemoteWindowCloses()
            async throws
        {
            let log = Log()
            let app = running(Beside(log: log), log)
            _ = app.openInitialWindow()
            let remote = try #require(app.remote)
            #expect(!titles().contains("Station"), "no session menus yet")
            #expect(titles().contains("Tools"))
            await settled(remote.firstWindow)
            remote.sessionSent(try sessionBar())
            #expect(titles().contains("Station"))
            let local = try #require(app.open(id: localGroupID, value: nil))
            remote.firstWindow.close()
            await pump("the remote window to close") { remote.windows.windows.isEmpty }
            #expect(!titles().contains("Station"), "with no remote window the bar is the app's")
            #expect(log.quits == 0, "a local window keeps the app alive")
            _ = local
            await closeAll(app)
        }

        // MARK: Quitting

        @Test func closingTheLastRemoteWindowWithOnlySettingsOpenQuits() async throws {
            let log = Log()
            let app = running(RemoteAndSettings(), log)
            _ = app.openInitialWindow()
            let remote = try #require(app.remote)
            await waitFor(remote.firstWindow, toShow: "Can't start")
            _ = try #require(app.openSettings())
            await idle(0.2)
            #expect(log.quits == 0, "the remote window keeps the app alive")
            remote.firstWindow.close()
            await pump("the quit") { log.quits == 1 }
            #expect(app.quitCoordinator.isQuitting)
            await closeAll(app)
        }

        @Test func aLocalWindowKeepsTheAppAliveWhenTheRemoteOnesClose() async throws {
            let log = Log()
            let app = try await besideApp(log)
            let remote = try #require(app.remote)
            let local = try #require(app.open(id: localGroupID, value: nil))
            _ = try #require(app.openSettings())
            remote.firstWindow.close()
            await pump("the remote window to close") { remote.windows.windows.isEmpty }
            await idle(0.3)
            #expect(log.quits == 0)
            local.close()
            await pump("the quit") { log.quits == 1 }
            await closeAll(app)
        }

        @Test func aRemoteWindowKeepsTheAppAliveWhenTheLocalOnesClose() async throws {
            let log = Log()
            let app = try await besideApp(log)
            let remote = try #require(app.remote)
            let local = try #require(app.open(id: localGroupID, value: nil))
            _ = try #require(app.openSettings())
            local.close()
            await pump("the local window to close") { app.nonSettingsWindows.isEmpty }
            await idle(0.3)
            #expect(log.quits == 0, "the remote window keeps the app alive")
            remote.firstWindow.close()
            await pump("the quit") { log.quits == 1 }
            await closeAll(app)
        }

        // MARK: The scene

        @Test func aSecondRemoteWindowGroupWarnsAndIsIgnored() async throws {
            var warnings: [String] = []
            let write = GtkDesktopApplication.writeWarning
            GtkDesktopApplication.writeWarning = { warnings.append($0) }
            defer { GtkDesktopApplication.writeWarning = write }
            let second = try #require(URL(string: "http://127.0.0.1:2/"))
            let app = running(TwoRemoteGroups(second: second), Log())
            #expect(
                warnings == [
                    "[Spar] warning: an app has one RemoteWindowGroup; the others are ignored\n"
                ])
            #expect(app.scenes.ignoredRemoteGroupCount == 1)
            let group = try #require(app.remote)
            #expect(group.title == "First")
            #expect(group.launch.policy?.server == nowhere)
        }

        @Test func theCantStartPageHasNoSettingsButtonWithoutASettingsScene() async throws {
            let app = running(CantStart(), Log())
            _ = app.openInitialWindow()
            let remote = try #require(app.remote)
            await waitFor(remote.firstWindow, toShow: "no server address is set")
            #expect(!(await text(of: remote.firstWindow)).contains("Open Settings"))
            await closeAll(app)
        }

        @Test func theCantStartPagesOpenSettingsButtonOpensSettingsAndTheWindowStays() async throws
        {
            let app = running(RemoteAndSettings(), Log())
            _ = app.openInitialWindow()
            let remote = try #require(app.remote)
            await waitFor(remote.firstWindow, toShow: "Open Settings…")
            _ = await evaluate(
                "document.querySelector('a[href=\"spar-remote:settings\"]').click(); 'ok'",
                in: remote.firstWindow)
            await pump("the settings window") { app.settingsWindow != nil }
            #expect(app.windows.filter(\.isSettings).count == 1)
            await waitFor(remote.firstWindow, toShow: "Can't start Fixture")
            await closeAll(app)
        }

        @Test func aDefaultSizeSizesTheFirstRemoteWindowWhichSavesItsSize() async throws {
            defer { try? FileManager.default.removeItem(at: placementsFile) }
            let first = running(Sized(), Log())
            _ = first.openInitialWindow()
            let remote = try #require(first.remote)
            var width: Int32 = 0
            var height: Int32 = 0
            spar_window_default_size(remote.firstWindow.window, &width, &height)
            #expect(width == 1280 && height == 800)
            await waitFor(remote.firstWindow, toShow: "Can't start")
            spar_window_set_default_size(remote.firstWindow.window, 900, 600)
            remote.firstWindow.close()
            await pump("the window to close") { remote.windows.windows.isEmpty }

            // The size the user left it at wins over the default.
            let second = running(Sized(), Log())
            _ = second.openInitialWindow()
            let reopened = try #require(second.remote)
            spar_window_default_size(reopened.firstWindow.window, &width, &height)
            #expect(width == 900 && height == 600)
            await closeAll(second)
        }

        // MARK: The app scheme

        @Test func aRemotePageCantReachTheAppsOwnScheme() async throws {
            let app = try await besideApp(Log())
            let remote = try #require(app.remote)
            let local = try #require(app.open(id: localGroupID, value: nil))
            await pump("the local page") {
                await evaluate("document.body.innerText", in: local.window.page)?
                    .contains("local page") == true
            }
            // The app's own pages load from `app:`; the remote windows are on a context of their
            // own, with no handler for it.
            #expect(GtkPage.schemeRequests > 0, "the host answered the local page")
            #expect(spar_web_view_is_on_default_context(local.window.page.webView) != 0)
            #expect(spar_web_view_is_on_default_context(remote.firstWindow.webView) == 0)

            let before = GtkPage.schemeRequests
            _ = await evaluate(
                """
                window.__answer = 'pending';
                fetch('app://spar/index.html').then(
                  (answer) => { window.__answer = 'answered ' + answer.status; },
                  () => { window.__answer = 'refused'; });
                'ok'
                """, in: remote.firstWindow)
            await pump("the fetch to finish") {
                await evaluate("window.__answer", in: remote.firstWindow) != "pending"
            }
            #expect(await evaluate("window.__answer", in: remote.firstWindow) == "refused")
            // Nor can the page go there.
            _ = await evaluate(
                "location.href = 'app://spar/index.html'; 'ok'", in: remote.firstWindow)
            await idle(0.5)
            #expect(GtkPage.schemeRequests == before, "no request reached the host's handler")
            await closeAll(app)
        }
    }
#endif
