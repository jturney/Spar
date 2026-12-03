#if os(macOS)
    import AppKit
    import Observation
    import SparCore
    import Testing
    import WebKit

    @testable import SparHostAppKit
    @testable import SparNative

    /// Records what happens, in order.
    @MainActor
    private final class Log {
        var entries: [String] = []
    }

    private struct OpensSettings: View {
        @Environment(\.openSettings) private var openSettings

        var body: some View {
            Button("Open preferences") { openSettings() }
        }
    }

    private struct WithSettings: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { OpensSettings() }
            Settings { Text("settings page") }
        }
    }

    private struct WithoutSettings: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { OpensSettings() }
        }
    }

    private struct SizedSettings: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
            Settings { Text("settings page") }
                .defaultSize(width: 640, height: 300)
        }
    }

    private struct TwoSettings: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
            Settings { Text("first settings") }
            Settings { Text("second settings") }
        }
    }

    private struct SettingsAndTray: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
            Settings { Text("settings page") }
            MenuBarExtra("Tray", image: "tray.png") { Text("tray page") }
        }
    }

    @MainActor
    @Observable private final class TrayModel {
        var isInserted = true
    }

    private struct SettingsAndToggledTray: Scene {
        let model: TrayModel

        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
            Settings { Text("settings page") }
            MenuBarExtra("Tray", image: "tray.png", isInserted: Bindable(model).isInserted) {
                Text("tray page")
            }
        }
    }

    private struct QuitHandlers: Scene {
        let log: Log

        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
                .onQuit {
                    self.log.entries.append("slow start")
                    try? await Task.sleep(for: .milliseconds(300))
                    self.log.entries.append("slow end")
                }
                .onQuit {
                    self.log.entries.append("fast start")
                    try? await Task.sleep(for: .milliseconds(30))
                    self.log.entries.append("fast end")
                }
        }
    }

    private struct StuckHandler: Scene {
        let log: Log

        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
                .onQuit(timeout: .milliseconds(100)) {
                    self.log.entries.append("stuck start")
                    do {
                        try await Task.sleep(for: .seconds(30))
                        self.log.entries.append("stuck finished")
                    } catch {
                        self.log.entries.append("stuck cancelled")
                    }
                }
        }
    }

    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)))
    struct SettingsSceneTests {
        private static let frameName = DesktopWindow.autosaveName(for: "settings")

        private func app(_ scene: any Scene) -> DesktopApplication {
            NSWindow.removeFrame(usingName: Self.frameName)
            return DesktopApplication(name: "Test", showsWindows: false, scene: scene)
        }

        private func wait(
            for what: String, sourceLocation: SourceLocation = #_sourceLocation,
            _ condition: () -> Bool
        ) async throws {
            for _ in 0..<500 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        /// The app menu's items, as `(title, key, modifiers)`; separators have an empty title.
        private func appMenu(_ app: DesktopApplication) throws -> NSMenu {
            try #require(app.menuBar.menu.item(withTitle: "Test")?.submenu)
        }

        // MARK: Opening

        @Test func openSettingsOpensOneWindowTitledSettingsAndASecondCallBringsItForward()
            throws
        {
            let app = app(WithSettings())
            defer { NSWindow.removeFrame(usingName: Self.frameName) }
            let first = try #require(app.openSettings())
            #expect(first.window.title == "Settings")
            #expect(first.isSettings)
            #expect(app.windows.count == 1)
            let second = try #require(app.openSettings())
            #expect(second === first, "the window already open is the one brought forward")
            #expect(app.windows.count == 1, "never two")
            #expect(app.windows.filter(\.isSettings).count == 1)
        }

        @Test func theWindowOpensAt520By420AndSavesItsFrameAsSparSettings() throws {
            let app = app(WithSettings())
            defer { NSWindow.removeFrame(usingName: Self.frameName) }
            let window = try #require(app.openSettings())
            #expect(window.window.contentView?.frame.size == NSSize(width: 520, height: 420))
            #expect(window.window.frameAutosaveName == "Spar settings")
        }

        @Test func aDefaultSizeOnTheSceneSizesTheWindow() throws {
            let app = app(SizedSettings())
            defer { NSWindow.removeFrame(usingName: Self.frameName) }
            let window = try #require(app.openSettings())
            #expect(window.window.contentView?.frame.size == NSSize(width: 640, height: 300))
        }

        @Test func theMenuItemOpensItAndItsViewsOpenSettingsOpensItToo() async throws {
            let app = app(WithSettings())
            defer { NSWindow.removeFrame(usingName: Self.frameName) }
            let main = try #require(app.openInitialWindow())
            // The item in the app menu, the way Command-comma finds it.
            let menu = try appMenu(app)
            let index = try #require(menu.items.firstIndex { $0.title == "Settings…" })
            menu.performActionForItem(at: index)
            #expect(app.windows.filter(\.isSettings).count == 1)
            menu.performActionForItem(at: index)
            #expect(app.windows.filter(\.isSettings).count == 1, "a second Command-comma adds none")
            // A view's `openSettings` reaches the same window.
            app.settingsWindow?.close()
            #expect(app.settingsWindow == nil)
            for _ in 0..<400 {
                let found =
                    try await main.host.webView.callAsyncJavaScript(
                        "return [...document.querySelectorAll('button')].some((b) => b.textContent.trim() === 'Open preferences');",
                        arguments: [:], in: nil, contentWorld: .page) as? Bool
                if found == true { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            _ = try await main.host.webView.callAsyncJavaScript(
                "[...document.querySelectorAll('button')].find((b) => b.textContent.trim() === 'Open preferences').click();",
                arguments: [:], in: nil, contentWorld: .page)
            try await wait(for: "the settings window") { app.settingsWindow != nil }
            #expect(app.windows.filter(\.isSettings).count == 1)
        }

        @Test func anAppWithoutSettingsHasNoMenuItemAndOpenSettingsDoesNothing() throws {
            let app = app(WithoutSettings())
            let menu = try appMenu(app)
            #expect(!menu.items.contains { $0.keyEquivalent == "," })
            #expect(!menu.items.contains { $0.title.hasPrefix("Settings") })
            OpenSettingsAction.warnedOfMissingSettings = false
            #expect(app.openSettings() == nil)
            #expect(app.windows.isEmpty)
            #expect(OpenSettingsAction.warnedOfMissingSettings, "it says why, once")
            var said: [String] = []
            OpenSettingsAction.warnOfMissingSettings { said.append($0) }
            #expect(said.isEmpty, "not a second time")
            OpenSettingsAction.warnedOfMissingSettings = false
        }

        @Test func aSecondSettingsSceneIsIgnored() throws {
            let app = app(TwoSettings())
            defer { NSWindow.removeFrame(usingName: Self.frameName) }
            #expect(app.scenes.ignoredSettingsCount == 1)
            let window = try #require(app.openSettings())
            #expect(window.window.title == "Settings")
        }

        // MARK: The menu

        @Test func theItemFollowsAboutInTheAppMenuWithCommandComma() throws {
            let app = app(WithSettings())
            let menu = try appMenu(app)
            let titles = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
            #expect(
                titles == [
                    "About Test", "-", "Settings…", "-", "Hide Test", "Hide Others", "Show All",
                    "-", "Quit Test",
                ])
            let item = try #require(menu.items.first { $0.title == "Settings…" })
            #expect(item.keyEquivalent == ",")
            #expect(item.keyEquivalentModifierMask == .command)
            #expect(item.isEnabled)
        }

        // MARK: Lifetime

        @Test func theSettingsWindowDoesNotKeepTheAppAlive() throws {
            let app = app(WithSettings())
            defer { NSWindow.removeFrame(usingName: Self.frameName) }
            let main = try #require(app.openInitialWindow())
            _ = try #require(app.openSettings())
            #expect(app.windows.count == 2)
            #expect(
                !app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared),
                "another window is still open")
            main.close()
            #expect(app.windows.isEmpty, "the settings window closed with the last other one")
            #expect(app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
        }

        @Test func closingOnlyTheSettingsWindowLeavesTheOthersAndTheApp() throws {
            let app = app(WithSettings())
            defer { NSWindow.removeFrame(usingName: Self.frameName) }
            let main = try #require(app.openInitialWindow())
            let settings = try #require(app.openSettings())
            settings.close()
            #expect(app.windows.count == 1)
            #expect(app.windows.first === main)
            #expect(
                !app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared),
                "a window is still open")
        }

        @Test func aMenuBarItemKeepsTheAppAndItsSettingsWindowRunning() throws {
            let app = app(SettingsAndTray())
            defer { NSWindow.removeFrame(usingName: Self.frameName) }
            let main = try #require(app.openInitialWindow())
            app.syncMenuBarExtras()
            _ = try #require(app.openSettings())
            main.close()
            #expect(app.settingsWindow != nil, "the item keeps the app running, and its settings")
            #expect(!app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
        }

        @Test func removingTheLastMenuBarItemWithOnlySettingsOpenQuitsTheApp() async throws {
            let model = TrayModel()
            let log = Log()
            let app = app(SettingsAndToggledTray(model: model))
            defer { NSWindow.removeFrame(usingName: Self.frameName) }
            app.terminate = { log.entries.append("terminate") }
            let main = try #require(app.openInitialWindow())
            app.syncMenuBarExtras()
            _ = try #require(app.openSettings())
            main.close()
            #expect(log.entries.isEmpty, "the item keeps the app running")
            model.isInserted = false
            try await wait(for: "the quit") { !log.entries.isEmpty }
            #expect(log.entries == ["terminate"], "settings alone doesn't keep it")
        }

        // MARK: onQuit

        @Test func quitHandlersRunTogetherAndTheAppEndsWhenTheyAllHave() async throws {
            let log = Log()
            let app = app(QuitHandlers(log: log))
            app.replyToTerminate = { log.entries.append("reply \($0)") }
            #expect(app.scenes.quitHandlers.count == 2)
            let reply = app.delegate.applicationShouldTerminate(.shared)
            #expect(reply == .terminateLater)
            try await wait(for: "the reply") { log.entries.contains("reply true") }
            #expect(
                log.entries == [
                    "slow start", "fast start", "fast end", "slow end", "reply true",
                ], "both started before either ended, and the app ended after both")
            #expect(app.quitCoordinator.hasFinished)
        }

        @Test func aHandlerThatOverrunsItsTimeoutIsCancelledAndTheQuitGoesOn() async throws {
            let log = Log()
            let app = app(StuckHandler(log: log))
            app.replyToTerminate = { log.entries.append("reply \($0)") }
            let started = ContinuousClock.now
            _ = app.delegate.applicationShouldTerminate(.shared)
            try await wait(for: "the reply") { log.entries.contains("reply true") }
            #expect(ContinuousClock.now - started < .seconds(5), "it didn't wait for 30 seconds")
            try await wait(for: "the cancellation") { log.entries.contains("stuck cancelled") }
            #expect(log.entries.first == "stuck start")
            #expect(!log.entries.contains("stuck finished"))
        }

        @Test func sigtermRunsTheHandlersAsQuitDoes() async throws {
            let log = Log()
            let app = app(QuitHandlers(log: log))
            app.replyToTerminate = { log.entries.append("reply \($0)") }
            app.terminate = {
                log.entries.append("terminate")
                _ = app.delegate.applicationShouldTerminate(.shared)
            }
            app.handleSignals()
            defer { app.stopHandlingSignals() }
            kill(getpid(), SIGTERM)
            try await wait(for: "the reply") { log.entries.contains("reply true") }
            #expect(log.entries.first == "terminate")
            #expect(log.entries.contains("slow end"), "the handlers finished before the reply")
            #expect(log.entries.last == "reply true")
        }
    }
#endif
