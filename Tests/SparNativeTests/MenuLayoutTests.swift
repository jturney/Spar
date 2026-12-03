import SparCore
import SparRuntime
import Testing

@testable import SparNative

@MainActor
@Suite struct MenuLayoutTests {
    private struct Mail: Commands {
        var body: some Commands {
            CommandMenu("Mail") {
                Button("Send") {}.keyboardShortcut("d", modifiers: [.command, .shift])
            }
            CommandGroup(after: .newItem) {
                Button("New Message") {}.keyboardShortcut("n")
            }
            CommandGroup(replacing: .help) {
                Button("Mail Help") {}
            }
        }
    }

    private func layout(_ platform: MenuPlatform, history: Bool = false) -> [MenuLayoutMenu] {
        let keyWindow = KeyWindowValues()
        if history {
            let navigation = NavigationHistory()
            navigation.attach(owner: "stack", current: "", apply: { _ in true })
            keyWindow.history = navigation
        }
        return MenuLayout.build(
            CommandsDescription([Mail()]), appName: "Post", keyWindow: keyWindow,
            platform: platform)
    }

    private func titles(_ menu: MenuLayoutMenu) -> [String] {
        menu.entries.map { entry in
            switch entry {
            case .separator: "-"
            case .command(let item): item.title
            case .standard(_, let title, _): title
            }
        }
    }

    private func shortcut(_ menu: MenuLayoutMenu, _ title: String) -> KeyboardShortcut? {
        for entry in menu.entries {
            switch entry {
            case .command(let item) where item.title == title: return item.shortcut
            case .standard(_, let name, let shortcut) where name == title: return shortcut
            default: continue
            }
        }
        return nil
    }

    @Test func macOSHasAnAppMenuAndAWindowMenu() {
        let bar = layout(.macOS)
        #expect(bar.map(\.title) == ["Post", "File", "Edit", "Mail", "Window", "Help"])
        #expect(titles(bar[0]).first == "About Post")
        #expect(titles(bar[0]).last == "Quit Post")
        #expect(titles(bar[1]) == ["New Message", "-", "Close"])
        #expect(titles(bar[5]) == ["Mail Help"])
    }

    @Test func linuxPutsQuitInFileAndAboutInHelp() {
        let bar = layout(.linux)
        #expect(bar.map(\.title) == ["File", "Edit", "Mail", "Help"])
        #expect(titles(bar[0]) == ["New Message", "-", "Close", "-", "Quit"])
        #expect(titles(bar[3]) == ["Mail Help", "-", "About Post"])
        #expect(shortcut(bar[0], "Quit") == KeyboardShortcut("q"))
    }

    @Test func windowsEndsFileWithExitAndPutsAboutInHelp() {
        let bar = layout(.windows)
        #expect(bar.map(\.title) == ["File", "Edit", "Mail", "Help"])
        #expect(titles(bar[0]) == ["New Message", "-", "Close", "-", "Exit"])
        #expect(shortcut(bar[0], "Exit") == nil, "Alt+F4 is the system's")
        #expect(titles(bar[3]) == ["Mail Help", "-", "About Post"])
        let go = layout(.windows, history: true).first { $0.title == "Go" }
        #expect(
            go.flatMap { shortcut($0, "Back") }
                == KeyboardShortcut(.leftArrow, modifiers: .option))
    }

    @Test func theWebHasOnlyTheAppsOwnCommands() {
        let bar = layout(.web, history: true)
        // No Close, Quit, Edit, Go or Window: the browser has its own; and no About.
        #expect(bar.map(\.title) == ["File", "Mail", "Help"])
        #expect(titles(bar[0]) == ["New Message"])
        #expect(titles(bar[2]) == ["Mail Help"])
    }

    @Test func goingBackIsCommandBracketOnMacOSAndAltLeftOnLinux() {
        let mac = layout(.macOS, history: true)
        let linux = layout(.linux, history: true)
        let macGo = mac.first { $0.title == "Go" }
        let linuxGo = linux.first { $0.title == "Go" }
        #expect(macGo != nil && linuxGo != nil, "a window with a stack has a Go menu")
        #expect(macGo.flatMap { shortcut($0, "Back") } == KeyboardShortcut("["))
        #expect(
            linuxGo.flatMap { shortcut($0, "Back") }
                == KeyboardShortcut(.leftArrow, modifiers: .option))
        #expect(
            linuxGo.flatMap { shortcut($0, "Forward") }
                == KeyboardShortcut(.rightArrow, modifiers: .option))
    }
    // MARK: Settings

    private func layout(_ platform: MenuPlatform, opening: @escaping @MainActor () -> Void)
        -> [MenuLayoutMenu]
    {
        MenuLayout.build(
            CommandsDescription([Mail()]), appName: "Post", keyWindow: KeyWindowValues(),
            platform: platform, openSettings: opening)
    }

    private func settingsCommand(_ menu: MenuLayoutMenu) -> MenuItemDescription? {
        for entry in menu.entries {
            if case .command(let item) = entry, item.shortcut == KeyboardShortcut(",") {
                return item
            }
        }
        return nil
    }

    @Test func macOSPutsSettingsAfterAboutInTheAppMenu() throws {
        var opened = 0
        let bar = layout(.macOS) { opened += 1 }
        #expect(
            titles(bar[0]) == [
                "About Post", "-", "Settings…", "-", "Hide Post", "Hide Others", "Show All", "-",
                "Quit Post",
            ])
        let item = try #require(settingsCommand(bar[0]))
        #expect(item.shortcut == KeyboardShortcut(",", modifiers: .command))
        guard case .action(let action) = item.kind else {
            Issue.record("it is a command that runs an action, not a standard command")
            return
        }
        action()
        #expect(opened == 1)
    }

    @Test func linuxPutsPreferencesInFileAboveQuit() throws {
        let bar = layout(.linux) {}
        #expect(
            titles(bar[0]) == ["New Message", "-", "Close", "-", "Preferences", "-", "Quit"])
        let item = try #require(settingsCommand(bar[0]))
        #expect(item.shortcut == KeyboardShortcut(",", modifiers: .command), "Ctrl on Linux")
    }

    @Test func windowsPutsSettingsInFileAboveExit() throws {
        let bar = layout(.windows) {}
        #expect(titles(bar[0]) == ["New Message", "-", "Close", "-", "Settings", "-", "Exit"])
        #expect(try #require(settingsCommand(bar[0])).isEnabled)
    }

    @Test func anAppWithoutSettingsGetsNoItemOnAnyPlatform() {
        for platform in [MenuPlatform.macOS, .linux, .windows, .web] {
            let bar = layout(platform)
            for menu in bar {
                #expect(settingsCommand(menu) == nil)
                #expect(!titles(menu).contains { $0.hasPrefix("Settings") || $0 == "Preferences" })
            }
        }
    }

    @Test func theWebNeverGetsASettingsItem() {
        let bar = layout(.web) {}
        #expect(bar.allSatisfy { settingsCommand($0) == nil })
    }
}
