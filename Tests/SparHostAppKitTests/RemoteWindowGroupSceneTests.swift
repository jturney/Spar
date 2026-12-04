#if os(macOS)
    import AppKit
    import Foundation
    import SparApp
    import SparNative
    import Testing
    import WebKit

    @testable import SparHostAppKit

    /// What happens, in order.
    @MainActor
    private final class Log {
        var entries: [String] = []
    }

    private let localGroupID = "spar-test-remote-local"

    /// A remote window group beside a local group with commands of its own, and settings.
    private struct Beside: Scene {
        let server: URL
        let log: Log

        var body: some Scene {
            RemoteWindowGroup(server: server)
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

    /// A remote window group and settings, and nothing else.
    private struct RemoteAndSettings: Scene {
        let server: URL

        var body: some Scene {
            RemoteWindowGroup(server: server)
            Settings { Text("settings page") }
        }
    }

    /// A local group first, then a remote one.
    private struct LocalFirst: Scene {
        let server: URL

        var body: some Scene {
            WindowGroup("Local", id: localGroupID) { Text("local page") }
            RemoteWindowGroup(server: server)
        }
    }

    private struct TwoRemoteGroups: Scene {
        let first: URL
        let second: URL

        var body: some Scene {
            RemoteWindowGroup("First", server: first)
            RemoteWindowGroup("Second", server: second)
        }
    }

    private struct CantStart: Scene {
        var body: some Scene {
            RemoteWindowGroup { _ in throw RemoteWindowGroupTests.NoServer() }
        }
    }

    private struct CantStartWithSettings: Scene {
        var body: some Scene {
            RemoteWindowGroup { _ in throw RemoteWindowGroupTests.NoServer() }
            Settings { Text("settings page") }
        }
    }

    /// A remote window group beside local windows and settings in one app: menus, key windows,
    /// quitting, the can't-start page's settings button and the app scheme.
    extension RemoteWindowGroupTests {
        private static let settingsFrame = DesktopWindow.autosaveName(for: "settings")

        /// An app with a remote group on the fixture server and its menus arrived.
        private func besideApp(_ log: Log) async throws -> DesktopApplication {
            let port = freePort()
            try await startServer(port: port)
            NSWindow.removeFrame(usingName: Self.settingsFrame)
            let app = app(Beside(server: try address(port), log: log))
            #expect(app.openInitialWindow() == nil, "the remote group is first, so it opens")
            try await waitForText("Signed in as anonymous", in: app)
            try await wait(for: "the session's menus") {
                titles(app.menuBar.menu).contains("Add One")
            }
            return app
        }

        private func appMenuTitles(_ app: DesktopApplication) -> [String] {
            (app.menuBar.menu.items.first?.submenu?.items ?? []).map {
                $0.isSeparatorItem ? "-" : $0.title
            }
        }

        private func becomeKey(_ window: NSWindowDelegate) {
            window.windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification))
        }

        @Test func aRemoteGroupSitsBesideALocalGroupAndSettingsInOneApp() async throws {
            let log = Log()
            let app = try await besideApp(log)
            defer { NSWindow.removeFrame(usingName: Self.settingsFrame) }
            let group = try app.group
            #expect(group.windows.windows.count == 1)
            #expect(app.windows.isEmpty, "only the remote window opened at launch")
            let local = try #require(app.open(id: localGroupID, value: nil))
            try await waitForText("local page", in: local.host.webView)
            _ = try #require(app.openSettings())
            #expect(app.windows.count == 2)
            #expect(group.windows.windows.count == 1)
            // The remote page carries on beside them.
            try await click("Count", in: app.webView)
            try await waitForText("Count 1", in: app)
        }

        @Test func aRemoteGroupAfterALocalOneDoesntOpenAtLaunch() throws {
            let app = app(LocalFirst(server: try address(1)))
            let opened = try #require(app.openInitialWindow())
            #expect(opened.groupID == localGroupID)
            #expect(app.remote?.windows.windows.isEmpty == true)
        }

        @Test func theMergedBarHasTheSessionsMenusAndTheAppsInTheRulesPlaces() async throws {
            let log = Log()
            let app = try await besideApp(log)
            #expect(
                app.menuBar.menu.items.map(\.title) == [
                    "Fixture", "File", "Edit", "Fixture", "Tools", "Window",
                ])
            #expect(
                appMenuTitles(app) == [
                    "About Fixture", "Switch Server…", "-", "Settings…", "-", "Hide Fixture",
                    "Hide Others", "Show All", "-", "Quit Fixture",
                ])
            // The app's commands run here, and the session's in the session.
            #expect(app.choose("Local Tool"))
            #expect(app.choose("Switch Server…"))
            #expect(log.entries == ["tool", "switch"])
            #expect(app.choose("Add One"))
            try await waitForText("Shared 1", in: app)
        }

        @Test func settingsOpensOneWindowFromARemoteWindowsMenuAndCommandComma() async throws {
            let app = try await besideApp(Log())
            defer { NSWindow.removeFrame(usingName: Self.settingsFrame) }
            let menu = try #require(app.menuBar.menu.items.first?.submenu)
            let index = try #require(menu.items.firstIndex { $0.title == "Settings…" })
            #expect(menu.items[index].keyEquivalent == ",")
            #expect(menu.items[index].keyEquivalentModifierMask == .command)
            menu.performActionForItem(at: index)
            menu.performActionForItem(at: index)
            #expect(app.windows.filter(\.isSettings).count == 1, "never two")
            app.settingsWindow?.close()
            #expect(app.settingsWindow == nil)
            // Command-comma, as the menu bar finds it.
            let commandComma = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: 0, context: nil, characters: ",",
                    charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43))
            #expect(app.menuBar.menu.performKeyEquivalent(with: commandComma))
            #expect(app.menuBar.menu.performKeyEquivalent(with: commandComma))
            #expect(app.windows.filter(\.isSettings).count == 1, "never two")
        }

        @Test func aRemoteWindowAndALocalWindowEachOwnTheBarWhenKey() async throws {
            let app = try await besideApp(Log())
            let local = try #require(app.open(id: localGroupID, value: nil))
            becomeKey(local)
            // The app's own bar; a debug build adds its Debug menu for the key window.
            #expect(
                app.menuBar.menu.items.map(\.title).filter { $0 != "Debug" } == [
                    "Fixture", "File", "Edit", "Tools", "Window",
                ], "the app's own bar")
            #expect(!titles(app.menuBar.menu).contains("Add One"))
            becomeKey(try app.group.firstWindow)
            #expect(
                app.menuBar.menu.items.map(\.title) == [
                    "Fixture", "File", "Edit", "Fixture", "Tools", "Window",
                ], "the session's bar, with the app's spliced in")
            #expect(titles(app.menuBar.menu).contains("Add One"))
        }

        @Test func closingTheLastRemoteWindowWithOnlySettingsOpenQuits() async throws {
            let port = freePort()
            try await startServer(port: port)
            NSWindow.removeFrame(usingName: Self.settingsFrame)
            defer { NSWindow.removeFrame(usingName: Self.settingsFrame) }
            let app = app(RemoteAndSettings(server: try address(port)))
            app.openInitialWindow()
            try await waitForText("Signed in as anonymous", in: app)
            _ = try #require(app.openSettings())
            #expect(
                !app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared),
                "the remote window keeps the app alive")
            try app.group.firstWindow.close()
            try await wait(for: "the remote window to close") {
                app.remote?.windows.windows.isEmpty == true
            }
            #expect(app.settingsWindow == nil, "settings closed with the last remote window")
            #expect(app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
        }

        @Test func aLocalWindowKeepsTheAppAliveWhenTheRemoteOnesClose() async throws {
            let app = try await besideApp(Log())
            defer { NSWindow.removeFrame(usingName: Self.settingsFrame) }
            let local = try #require(app.open(id: localGroupID, value: nil))
            _ = try #require(app.openSettings())
            try app.group.firstWindow.close()
            try await wait(for: "the remote window to close") {
                app.remote?.windows.windows.isEmpty == true
            }
            #expect(app.settingsWindow != nil)
            #expect(!app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
            local.close()
            #expect(app.settingsWindow == nil)
            #expect(app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
        }

        @Test func aSecondRemoteWindowGroupWarnsAndIsIgnored() throws {
            var warnings: [String] = []
            let write = DesktopApplication.writeWarning
            DesktopApplication.writeWarning = { warnings.append($0) }
            defer { DesktopApplication.writeWarning = write }
            let first = try address(1)
            let app = app(TwoRemoteGroups(first: first, second: try address(2)))
            #expect(
                warnings == [
                    "[Spar] warning: an app has one RemoteWindowGroup; the others are ignored\n"
                ])
            #expect(app.scenes.ignoredRemoteGroupCount == 1)
            let group = try app.group
            #expect(group.title == "First")
            #expect(group.launch.policy?.server == first)
        }

        @Test func theCantStartPagesOpenSettingsButtonAppearsOnlyWithSettingsAndOpensIt()
            async throws
        {
            NSWindow.removeFrame(usingName: Self.settingsFrame)
            defer { NSWindow.removeFrame(usingName: Self.settingsFrame) }
            let without = app(CantStart())
            without.openInitialWindow()
            try await waitForText("no server address is set", in: without)
            #expect(!(await text(of: try without.webView)).contains("Open Settings"))

            let with = app(CantStartWithSettings())
            with.openInitialWindow()
            try await waitForText("no server address is set", in: with)
            try await waitForText("Open Settings…", in: with)
            try await clickLink("Open Settings", in: try with.webView)
            try await wait(for: "the settings window") { with.settingsWindow != nil }
            #expect(with.windows.filter(\.isSettings).count == 1)
            // The page stays where it is.
            try await waitForText("Can't start Fixture", in: with)
        }

        @Test func aRemotePageCantReachTheAppsOwnScheme() async throws {
            let app = try await besideApp(Log())
            let local = try #require(app.open(id: localGroupID, value: nil))
            try await waitForText("local page", in: local.host.webView)
            // The app's own pages load from `app:`; the remote windows have no handler for it.
            #expect(local.host.webView.configuration.urlSchemeHandler(forURLScheme: "app") != nil)
            let remote = try app.webView
            #expect(remote.configuration.urlSchemeHandler(forURLScheme: "app") == nil)
            let fetched =
                try await remote.callAsyncJavaScriptBounded(
                    """
                    try {
                      const answer = await fetch('app://spar/index.html');
                      return 'answered ' + answer.status;
                    } catch (error) {
                      return 'refused';
                    }
                    """, arguments: [:], in: nil, contentWorld: .page) as? String
            #expect(fetched == "refused")
            // Nor can the page go there.
            _ = try await remote.callAsyncJavaScriptBounded(
                "location.href = 'app://spar/index.html';", arguments: [:], in: nil,
                contentWorld: .page)
            try await Task.sleep(for: .milliseconds(200))
            #expect(remote.url?.host == "127.0.0.1")
            try await waitForText("Signed in as anonymous", in: app)
        }

        @Test func aDefaultSizeSizesTheFirstRemoteWindowWhichSavesItsFrame() throws {
            NSWindow.removeFrame(usingName: "Spar remote Fixture")
            defer { NSWindow.removeFrame(usingName: "Spar remote Fixture") }
            let app = app(
                RemoteWindowGroup(server: try address(1)).defaultSize(width: 900, height: 600))
            app.openInitialWindow()
            let window = try app.window
            #expect(window.frame.size == NSSize(width: 900, height: 600))
            #expect(window.frameAutosaveName == "Spar remote Fixture")
        }
    }
#endif
