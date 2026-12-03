#if os(Linux)
    import CGtk
    import Foundation
    import Observation
    import SparCore
    import SparRuntime
    import Testing

    @testable import SparHostGTK
    @testable import SparNative

    @MainActor
    private final class Journal {
        var entries: [String] = []
        var quits = 0
    }

    private struct WithSettings: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
            Settings { Text("settings page") }
        }
    }

    private struct WithoutSettings: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
        }
    }

    private struct SizedSettings: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
            Settings { Text("settings page") }
                .defaultSize(width: 640, height: 300)
        }
    }

    private struct QuitHandlers: Scene {
        let journal: Journal

        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
                .onQuit {
                    self.journal.entries.append("slow start")
                    try? await Task.sleep(for: .milliseconds(300))
                    self.journal.entries.append("slow end")
                }
                .onQuit {
                    self.journal.entries.append("fast start")
                    try? await Task.sleep(for: .milliseconds(30))
                    self.journal.entries.append("fast end")
                }
        }
    }

    private struct StuckHandler: Scene {
        let journal: Journal

        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
                .onQuit(timeout: .milliseconds(100)) {
                    do {
                        try await Task.sleep(for: .seconds(30))
                        self.journal.entries.append("stuck finished")
                    } catch {
                        self.journal.entries.append("stuck cancelled")
                    }
                }
        }
    }

    /// The settings scene on GTK: one window, a menu item in File above Quit, and a lifetime that
    /// ignores it; and the app's quit handlers.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(2)))
    struct GtkSettingsSceneTests {
        private let application: UnsafeMutableRawPointer

        init() throws {
            gtk_init()
            application = try #require(
                spar_application_new("dev.spar.tests.settings\(UInt32.random(in: 0...UInt32.max))"))
            #expect(spar_application_register(application) != 0, "the session bus is missing")
        }

        /// An app the way the GTK host runs it: held, and quitting itself, with the end of the
        /// quit recorded instead of ending the process.
        private func running(_ scene: any Scene, _ journal: Journal) -> GtkDesktopApplication {
            let app = GtkDesktopApplication(
                name: "Test", application: application, placements: WindowPlacements(file: nil),
                scene: scene)
            app.quitCoordinator.quit = {
                journal.quits += 1
                journal.entries.append("quit")
            }
            app.keepRunning()
            return app
        }

        private func pump(
            _ what: String, seconds: Double = 30, sourceLocation: SourceLocation = #_sourceLocation,
            until condition: () -> Bool
        ) async {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                for _ in 0..<200 where g_main_context_iteration(nil, 0) != 0 {}
                if condition() { return }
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

        private func take(_ raw: UnsafeMutablePointer<CChar>?) -> String? {
            guard let raw else { return nil }
            defer { g_free(raw) }
            return String(cString: raw)
        }

        /// The File menu's labels and actions, in order.
        private func fileMenu() -> [(label: String, action: String)] {
            guard let model = spar_application_menubar(application) else { return [] }
            var items: [(String, String)] = []
            for menu in 0..<spar_menu_model_count(model) {
                guard take(spar_menu_model_string(model, menu, "label")) == "File",
                    let submenu = spar_menu_model_link(model, menu, "submenu")
                else { continue }
                for section in 0..<spar_menu_model_count(submenu) {
                    guard let entries = spar_menu_model_link(submenu, section, "section")
                    else { continue }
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

        private func closeAll(_ app: GtkDesktopApplication) async {
            for window in app.windows {
                window.window.close()
            }
            await pump("every window to close") { app.windows.isEmpty }
        }

        // MARK: Opening

        @Test func openSettingsOpensOneWindowAndASecondCallBringsItForward() async throws {
            let app = running(WithSettings(), Journal())
            let first = try #require(app.openSettings())
            #expect(first.window.title == "Settings")
            #expect(first.isSettings)
            let second = try #require(app.openSettings())
            #expect(second === first, "the window already open is the one brought forward")
            #expect(app.windows.filter(\.isSettings).count == 1, "never two")
            await closeAll(app)
        }

        @Test func theWindowOpensAt520By420UnlessItsSceneSaysOtherwise() async throws {
            let plain = running(WithSettings(), Journal())
            let window = try #require(plain.openSettings())
            #expect(window.window.savedPlacement.width == 520)
            #expect(window.window.savedPlacement.height == 420)
            await closeAll(plain)

            let sized = running(SizedSettings(), Journal())
            let custom = try #require(sized.openSettings())
            #expect(custom.window.savedPlacement.width == 640)
            #expect(custom.window.savedPlacement.height == 300)
            await closeAll(sized)
        }

        @Test func theMenuItemIsPreferencesInFileAboveQuitWithControlComma() async throws {
            let app = running(WithSettings(), Journal())
            let items = fileMenu()
            let labels = items.map(\.label)
            let settings = try #require(labels.firstIndex(of: "Preferences"))
            let quit = try #require(labels.firstIndex(of: "Quit"))
            #expect(settings < quit, "above Quit")
            let action = items[settings].action
            let accelerator = take(spar_application_accelerator(application, action))
            #expect(accelerator == GtkMenuBar.accelerator(KeyboardShortcut(",")))
            #expect(accelerator?.hasPrefix("<Control>") == true)

            spar_application_activate_action(
                application, action.replacingOccurrences(of: "app.", with: ""))
            #expect(app.settingsWindow != nil, "the item opens the window")
            spar_application_activate_action(
                application, action.replacingOccurrences(of: "app.", with: ""))
            #expect(app.windows.filter(\.isSettings).count == 1, "a second use adds none")
            await closeAll(app)
        }

        @Test func anAppWithoutSettingsHasNoItemAndOpenSettingsDoesNothing() throws {
            let app = running(WithoutSettings(), Journal())
            #expect(!fileMenu().map(\.label).contains("Preferences"))
            OpenSettingsAction.warnedOfMissingSettings = false
            #expect(app.openSettings() == nil)
            #expect(app.windows.isEmpty)
            #expect(OpenSettingsAction.warnedOfMissingSettings)
            OpenSettingsAction.warnedOfMissingSettings = false
        }

        // MARK: Lifetime

        @Test func theSettingsWindowDoesNotKeepTheAppAlive() async throws {
            let journal = Journal()
            let app = running(WithSettings(), journal)
            let main = try #require(app.openInitialWindow())
            _ = try #require(app.openSettings())
            main.close()
            await pump("the quit") { journal.quits == 1 }
            #expect(app.quitCoordinator.isQuitting)
            await closeAll(app)
        }

        @Test func closingOnlyTheSettingsWindowDoesNotQuit() async throws {
            let journal = Journal()
            let app = running(WithSettings(), journal)
            let main = try #require(app.openInitialWindow())
            let settings = try #require(app.openSettings())
            settings.close()
            await pump("the settings window to close") { app.settingsWindow == nil }
            await idle(0.3)
            #expect(journal.quits == 0)
            #expect(app.windows.count == 1)
            main.close()
            await pump("the quit") { journal.quits == 1 }
        }

        // MARK: onQuit

        @Test func quitHandlersRunTogetherBeforeTheAppEnds() async throws {
            let journal = Journal()
            let app = running(QuitHandlers(journal: journal), journal)
            #expect(app.scenes.quitHandlers.count == 2)
            app.quitCoordinator.requestQuit()
            await pump("the end of the quit") { journal.quits == 1 }
            #expect(
                journal.entries == ["slow start", "fast start", "fast end", "slow end", "quit"],
                "both started before either ended, and the app ended after both")
            await closeAll(app)
        }

        @Test func aHandlerThatOverrunsItsTimeoutIsCancelledAndTheQuitGoesOn() async throws {
            let journal = Journal()
            let app = running(StuckHandler(journal: journal), journal)
            let started = Date()
            app.quitCoordinator.requestQuit()
            await pump("the end of the quit") { journal.quits == 1 }
            #expect(Date().timeIntervalSince(started) < 5, "it didn't wait for 30 seconds")
            await pump("the cancellation") { journal.entries.contains("stuck cancelled") }
            #expect(!journal.entries.contains("stuck finished"))
            await closeAll(app)
        }

        @Test func theLastWindowClosingRunsTheHandlers() async throws {
            let journal = Journal()
            let app = running(QuitHandlers(journal: journal), journal)
            let main = try #require(app.openInitialWindow())
            main.close()
            await pump("the end of the quit") { journal.quits == 1 }
            #expect(journal.entries.contains("slow end"), "the handlers finished before the end")
            #expect(journal.entries.last == "quit")
        }
    }
#endif
