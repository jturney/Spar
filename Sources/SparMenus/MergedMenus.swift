// The menu bar of a desktop app with a server's windows beside its own: the session's menus,
// converted once to the layout every native host renders, with the app's own commands spliced
// in (docs/desktop.md, "Remote windows beside local ones").

import SparCore
import SparRuntime

extension RemoteMenuBar {
    /// The session's menu bar as a layout a native host renders; choosing one of the session's
    /// commands calls `choose` with its id.
    @MainActor
    package func layout(choose: @escaping @MainActor (String) -> Void) -> [MenuLayoutMenu] {
        menus.map { menu in
            MenuLayoutMenu(
                title: menu.title,
                entries: menu.items.map { item in
                    switch item {
                    case .separator:
                        return .separator
                    case .standard(let command, let title, let shortcut):
                        return .standard(
                            command, title: title, shortcut: shortcut?.keyboardShortcut)
                    case .command(let id, let title, let shortcut, let isEnabled, let isOn):
                        let action: @MainActor () -> Void = { choose(id) }
                        // A checked command keeps its checkmark: a toggle that's on, whose
                        // flip is choosing it.
                        let kind: MenuItemDescription.Kind =
                            isOn
                            ? .toggle(Binding(get: { true }, set: { _ in action() }))
                            : .action(action)
                        var item = MenuItemDescription(
                            kind: kind, title: title, shortcut: shortcut?.keyboardShortcut,
                            isEnabled: isEnabled)
                        item.remoteID = id
                        return .command(item)
                    }
                })
        }
    }
}

extension MenuLayout {
    /// The session's menus with the app's own spliced in: the app's ``CommandMenu``s before the
    /// session's trailing Window and Help menus, its `CommandGroup(after: .appInfo)` items after
    /// the session's About, and, when `openSettings` is given, the settings item where the
    /// platform puts it: after About in a group of its own on macOS, above Quit or Exit in File
    /// elsewhere. The app's other command groups stay in its own windows' menu bar, since the
    /// session's menus have places of their own for them.
    package static func merge(
        session: [MenuLayoutMenu], commands: CommandsDescription, platform: MenuPlatform,
        openSettings: (@MainActor () -> Void)? = nil
    ) -> [MenuLayoutMenu] {
        var bar = session
        // The app's menus go before the trailing run of Window and Help.
        var insertion = bar.count
        while insertion > 0, ["Window", "Help"].contains(bar[insertion - 1].title) {
            insertion -= 1
        }
        bar.insert(
            contentsOf: commands.menus.map {
                MenuLayoutMenu(title: $0.name, entries: $0.items.map(MenuEntry.command))
            }, at: insertion)

        let afterAbout = (commands.items(.after, .appInfo) ?? []).map(MenuEntry.command)
        let about = bar.indices.lazy.compactMap { menu in
            bar[menu].entries.firstIndex { entry in
                if case .standard(.about, _, _) = entry { return true }
                return false
            }.map { (menu: menu, entry: $0) }
        }.first
        if let about {
            bar[about.menu].entries.insert(contentsOf: afterAbout, at: about.entry + 1)
        }

        guard let title = settingsTitle(for: platform), let openSettings else { return bar }
        let settings = MenuEntry.command(
            MenuItemDescription(
                kind: .action(openSettings), title: title, shortcut: KeyboardShortcut(","),
                isEnabled: true))
        switch platform {
        case .macOS:
            // After About and what follows it, before the next separator, in a group of its own.
            guard let about else { return bar }
            var entries = bar[about.menu].entries
            let start = about.entry + 1 + afterAbout.count
            let end =
                entries[start...].firstIndex {
                    if case .separator = $0 { return true }
                    return false
                } ?? entries.endIndex
            entries.insert(contentsOf: [.separator, settings], at: end)
            bar[about.menu].entries = entries
        case .linux, .windows:
            guard let file = bar.firstIndex(where: { $0.title == "File" }),
                let quit = bar[file].entries.firstIndex(where: {
                    if case .standard(.quit, _, _) = $0 { return true }
                    return false
                })
            else { return bar }
            bar[file].entries.insert(contentsOf: [settings, .separator], at: quit)
        case .web:
            break
        }
        return bar
    }
}
