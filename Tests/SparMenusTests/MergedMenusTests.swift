import Foundation
import SparCore
import SparRuntime
import Testing

@testable import SparMenus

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

/// What the desktop app adds of its own.
private struct LocalCommands: Commands {
    let log: Log

    var body: some Commands {
        CommandMenu("Tools") {
            Button("Local Tool") { log.entries.append("tool") }
        }
        CommandGroup(after: .appInfo) {
            Button("Switch Server…") { log.entries.append("switch") }
        }
        CommandGroup(after: .newItem) {
            Button("New Local Thing") {}
        }
    }
}

@MainActor
private final class Log {
    var entries: [String] = []
}

@MainActor
@Suite struct MergedMenusTests {
    /// The session's bar for `platform`, as it sends it.
    private func sessionBar(_ platform: MenuPlatform) throws -> RemoteMenuBar {
        var bars: [RemoteMenuBar] = []
        let menus = RemoteMenus(
            appName: "Stations", commandSources: [{ SessionCommands() }],
            keyWindow: KeyWindowValues(), platform: platform, send: { bars.append($0) })
        _ = menus
        return try #require(bars.last)
    }

    private func titles(_ menu: MenuLayoutMenu) -> [String] {
        menu.entries.map { entry in
            switch entry {
            case .separator: "-"
            case .standard(_, let title, _): title
            case .command(let item): item.title
            }
        }
    }

    private func item(_ title: String, in bar: [MenuLayoutMenu]) -> MenuItemDescription? {
        for menu in bar {
            for case .command(let item) in menu.entries where item.title == title {
                return item
            }
        }
        return nil
    }

    private func perform(_ item: MenuItemDescription?) {
        switch item?.kind {
        case .action(let action): action()
        case .toggle(let binding): binding.wrappedValue.toggle()
        case .choice(_, let choose): choose()
        case .separator, nil: break
        }
    }

    @Test func theSessionsBarBecomesALayoutWhoseCommandsGoBackByID() throws {
        let bar = try sessionBar(.macOS)
        var chosen: [String] = []
        let layout = bar.layout { chosen.append($0) }
        #expect(layout.map(\.title) == bar.menus.map(\.title))
        let station = try #require(layout.first { $0.title == "Station" })
        #expect(titles(station) == ["New Station", "Pinned"])
        perform(item("Pinned", in: layout))
        let id = try #require(
            bar.menus.first { $0.title == "Station" }?.items.compactMap { item -> String? in
                if case .command(let id, "Pinned", _, _, _) = item { return id }
                return nil
            }.first)
        #expect(chosen == [id])
        // Standard commands stay standard, with their shortcuts.
        let file = try #require(layout.first { $0.title == "File" })
        guard case .standard(.close, "Close", let shortcut) = file.entries.last else {
            Issue.record("File doesn't end with Close: \(titles(file))")
            return
        }
        #expect(shortcut == KeyboardShortcut("w"))
    }

    @Test func aCheckedSessionCommandKeepsItsCheckmark() {
        let bar = RemoteMenuBar(
            version: 1,
            menus: [
                RemoteMenuBar.Menu(
                    title: "View",
                    items: [
                        .command(
                            id: "1.0", title: "Grid", shortcut: nil, isEnabled: true, isOn: true),
                        .command(
                            id: "1.1", title: "List", shortcut: nil, isEnabled: false,
                            isOn: false),
                    ])
            ])
        var chosen: [String] = []
        let layout = bar.layout { chosen.append($0) }
        let grid = item("Grid", in: layout)
        let list = item("List", in: layout)
        #expect(grid?.isOn == true)
        #expect(list?.isOn == false)
        #expect(list?.isEnabled == false)
        perform(grid)
        perform(list)
        #expect(chosen == ["1.0", "1.1"])
    }

    @Test func onMacOSTheAppsMenusGoBeforeWindowAndItsAppInfoAndSettingsFollowAbout() throws {
        let log = Log()
        let session = try sessionBar(.macOS).layout { _ in }
        let merged = MenuLayout.merge(
            session: session, commands: CommandsDescription([LocalCommands(log: log)]),
            platform: .macOS, openSettings: { log.entries.append("settings") })
        #expect(
            merged.map(\.title) == [
                "Stations", "File", "Edit", "Station", "Tools", "Window", "Help",
            ])
        #expect(
            titles(merged[0]) == [
                "About Stations", "Switch Server…", "-", "Settings…", "-", "Hide Stations",
                "Hide Others", "Show All", "-", "Quit Stations",
            ])
        let settings = try #require(item("Settings…", in: merged))
        #expect(settings.shortcut == KeyboardShortcut(","))
        // The app's other groups keep to its own windows' bar: the session's File is its own.
        #expect(item("New Local Thing", in: merged) == nil)
        perform(item("Local Tool", in: merged))
        perform(item("Switch Server…", in: merged))
        perform(settings)
        #expect(log.entries == ["tool", "switch", "settings"])
    }

    @Test func withoutSettingsOrLocalCommandsTheSessionsBarIsUnchanged() throws {
        let session = try sessionBar(.macOS).layout { _ in }
        let merged = MenuLayout.merge(
            session: session, commands: CommandsDescription([]), platform: .macOS)
        #expect(merged.map(\.title) == session.map(\.title))
        #expect(merged.map(titles) == session.map(titles))
    }

    @Test func onLinuxTheAppsMenusGoBeforeHelpAndPreferencesGoesAboveQuit() throws {
        let log = Log()
        let session = try sessionBar(.linux).layout { _ in }
        let merged = MenuLayout.merge(
            session: session, commands: CommandsDescription([LocalCommands(log: log)]),
            platform: .linux, openSettings: {})
        #expect(merged.map(\.title) == ["File", "Edit", "Station", "Tools", "Help"])
        let file = try #require(merged.first { $0.title == "File" })
        #expect(Array(titles(file).suffix(3)) == ["Preferences", "-", "Quit"])
        let help = try #require(merged.last)
        #expect(Array(titles(help).suffix(2)) == ["About Stations", "Switch Server…"])
    }
}
