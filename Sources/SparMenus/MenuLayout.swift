// The menu bar every host shows, as a description it renders: which menus there are, where the
// app's commands go among the standard ones, and each platform's conventions. A native host
// renders it with its toolkit; the browser and Windows draw it in the page.

import Observation
import SparCore
import SparRuntime

#if DEBUG
    import SparDevTools
#endif

/// Which window is key, as far as menus care: its focused values, history and tools.
@MainActor
@Observable
package final class KeyWindowValues {
    /// The key window's store, or `nil` when no window of the app is key.
    package var store: FocusedValueStore?
    /// The key window's navigation history.
    package var history: NavigationHistory?
    /// The key window's layout overlay.
    package var layoutOverlay: LayoutOverlay?
    #if DEBUG
        /// The key window's graph inspector, looked up when the menu needs it, since the
        /// window's app starts after the window does.
        package var graphInspector: (@MainActor () -> GraphInspector?)?
    #endif

    package init() {}

    /// Follows a window's runtime: its focused values, history and tools; or no window, for
    /// `nil`.
    package func follow(_ runtime: Runtime?) {
        store = runtime?.focusedValues
        history = runtime?.navigationHistory
        layoutOverlay = runtime?.layoutOverlay
        #if DEBUG
            if let runtime {
                graphInspector = { GraphInspector.of(runtime) }
            } else {
                graphInspector = nil
            }
        #endif
    }
}

/// The desktop platform a menu bar follows the conventions of.
package enum MenuPlatform: Sendable {
    /// An app menu with About, Hide and Quit; a Window menu; ⌘ shortcuts.
    case macOS
    /// No app menu: Quit in File and About in Help; Ctrl shortcuts; Alt-arrows to go back.
    case linux
    /// As on Linux, but File ends with Exit, with no shortcut: Alt+F4 is the system's.
    case windows
    /// The browser, which has its own Close, editing and history: only the app's own commands.
    case web
}

/// A command every app's menus have, which the host carries out itself: on macOS along the
/// responder chain, on Linux through the application and the focused page.
package enum StandardCommand: String, Hashable, Sendable {
    case about, hide, hideOthers, showAll, quit
    case close
    case undo, redo, cut, copy, paste, selectAll
    case minimize, zoom, bringAllToFront
}

/// One entry of a menu.
package enum MenuEntry {
    /// One of the app's commands, or the host's own, such as Back.
    case command(MenuItemDescription)
    /// A standard command, with its title and shortcut.
    case standard(StandardCommand, title: String, shortcut: KeyboardShortcut?)
    case separator
}

/// One menu of the bar.
package struct MenuLayoutMenu {
    package var title: String
    package var entries: [MenuEntry]

    package init(title: String, entries: [MenuEntry]) {
        self.title = title
        self.entries = entries
    }
}

/// The menu bar for a set of commands, the key window and a platform.
@MainActor
package enum MenuLayout {
    /// The title of the settings window's menu item, by platform: "Settings…" on macOS,
    /// "Preferences" on Linux and "Settings" on Windows. The browser has none.
    package static func settingsTitle(for platform: MenuPlatform) -> String? {
        switch platform {
        case .macOS: "Settings…"
        case .linux: "Preferences"
        case .windows: "Settings"
        case .web: nil
        }
    }

    /// - Parameter openSettings: Opens the app's settings window, when the app has a `Settings`
    ///   scene: the layout gets its item (Command-comma, shown as Ctrl-comma elsewhere), after
    ///   About in the app menu on macOS and above Quit or Exit in File on Linux and Windows. A
    ///   command entry, not a standard command: the host has nothing of its own to do for it.
    package static func build(
        _ commands: CommandsDescription, appName: String, keyWindow: KeyWindowValues,
        platform: MenuPlatform, openSettings: (@MainActor () -> Void)? = nil
    ) -> [MenuLayoutMenu] {
        let settingsEntry: MenuEntry? = settingsTitle(for: platform).flatMap { title in
            openSettings.map { open in
                .command(
                    MenuItemDescription(
                        kind: .action(open), title: title, shortcut: KeyboardShortcut(","),
                        isEnabled: true))
            }
        }
        func around(_ placement: CommandGroupPlacement, standard: [MenuEntry]) -> [MenuEntry] {
            let entries = { (items: [MenuItemDescription]) in items.map(MenuEntry.command) }
            let replaced = commands.items(.replacing, placement).map(entries)
            return (commands.items(.before, placement).map(entries) ?? [])
                + (replaced ?? standard)
                + (commands.items(.after, placement).map(entries) ?? [])
        }
        func standard(
            _ command: StandardCommand, _ title: String, _ key: KeyEquivalent? = nil,
            _ modifiers: EventModifiers = .command
        ) -> MenuEntry {
            .standard(
                command, title: title,
                shortcut: key.map { KeyboardShortcut($0, modifiers: modifiers) })
        }

        var bar: [MenuLayoutMenu] = []
        let about = standard(.about, "About \(appName)")
        if platform == .macOS {
            // Settings follows About, in a group of its own.
            let settings: [MenuEntry] = settingsEntry.map { [.separator, $0] } ?? []
            bar.append(
                MenuLayoutMenu(
                    title: appName,
                    entries: around(.appInfo, standard: [about]) + settings + [
                        .separator,
                        standard(.hide, "Hide \(appName)", "h"),
                        standard(.hideOthers, "Hide Others", "h", [.command, .option]),
                        standard(.showAll, "Show All"),
                        .separator,
                        standard(.quit, "Quit \(appName)", "q"),
                    ]))
        }

        let newItems = around(.newItem, standard: [])
        let saveItems = around(.saveItem, standard: [])
        if platform == .web {
            // The browser closes the page; File holds only the app's own commands.
            let file =
                newItems + (newItems.isEmpty || saveItems.isEmpty ? [] : [.separator]) + saveItems
            if !file.isEmpty {
                bar.append(MenuLayoutMenu(title: "File", entries: file))
            }
        } else {
            var file =
                newItems + (newItems.isEmpty ? [] : [.separator]) + [standard(.close, "Close", "w")]
                + (saveItems.isEmpty ? [] : [.separator] + saveItems)
            switch platform {
            case .macOS, .web: break
            case .linux:
                file += [.separator] + (settingsEntry.map { [$0, .separator] } ?? [])
                file.append(standard(.quit, "Quit", "q"))
            case .windows:
                file += [.separator] + (settingsEntry.map { [$0, .separator] } ?? [])
                file.append(standard(.quit, "Exit"))
            }
            bar.append(MenuLayoutMenu(title: "File", entries: file))
        }
        // The browser edits text itself, with its own menu and keys.
        if platform != .web {
            bar.append(
                MenuLayoutMenu(
                    title: "Edit",
                    entries: [
                        standard(.undo, "Undo", "z"),
                        standard(.redo, "Redo", "z", [.command, .shift]),
                        .separator,
                        standard(.cut, "Cut", "x"),
                        standard(.copy, "Copy", "c"),
                        standard(.paste, "Paste", "v"),
                        standard(.selectAll, "Select All", "a"),
                    ]))
        }
        for menu in commands.menus {
            bar.append(
                MenuLayoutMenu(title: menu.name, entries: menu.items.map(MenuEntry.command)))
        }
        // The browser has its own back and forward.
        if platform != .web, let history = keyWindow.history, history.hasStack {
            // Back and forward: ⌘[ and ⌘] on macOS, Alt-arrows elsewhere.
            let (back, forward): (KeyboardShortcut, KeyboardShortcut) =
                platform == .macOS
                ? (KeyboardShortcut("["), KeyboardShortcut("]"))
                : (
                    KeyboardShortcut(.leftArrow, modifiers: .option),
                    KeyboardShortcut(.rightArrow, modifiers: .option)
                )
            bar.append(
                MenuLayoutMenu(
                    title: "Go",
                    entries: [
                        .command(
                            MenuItemDescription(
                                kind: .action { history.back() }, title: "Back",
                                shortcut: back, isEnabled: history.canGoBack)),
                        .command(
                            MenuItemDescription(
                                kind: .action { history.forward() }, title: "Forward",
                                shortcut: forward, isEnabled: history.canGoForward)),
                    ]))
        }
        #if DEBUG
            if let overlay = keyWindow.layoutOverlay {
                let inspector = keyWindow.graphInspector
                bar.append(
                    MenuLayoutMenu(
                        title: "Debug",
                        entries: [
                            .command(
                                MenuItemDescription(
                                    kind: .toggle(
                                        Binding(
                                            get: { overlay.isShown },
                                            set: { overlay.isShown = $0 })),
                                    title: "Show Layout", shortcut: Runtime.overlayShortcut,
                                    isEnabled: true)),
                            .command(
                                MenuItemDescription(
                                    kind: .toggle(
                                        Binding(
                                            get: { inspector?()?.isShown ?? false },
                                            set: { inspector?()?.isShown = $0 })),
                                    title: "Show Graph Inspector",
                                    shortcut: GraphInspector.shortcut, isEnabled: true)),
                        ]))
            }
        #endif
        if platform == .macOS {
            bar.append(
                MenuLayoutMenu(
                    title: "Window",
                    entries: [
                        standard(.minimize, "Minimize", "m"),
                        standard(.zoom, "Zoom"),
                        .separator,
                        standard(.bringAllToFront, "Bring All to Front"),
                    ]))
        }
        let help = around(.help, standard: [])
        switch platform {
        case .macOS, .web:
            if !help.isEmpty {
                bar.append(MenuLayoutMenu(title: "Help", entries: help))
            }
        case .linux, .windows:
            bar.append(
                MenuLayoutMenu(
                    title: "Help",
                    entries: help + (help.isEmpty ? [] : [.separator])
                        + around(.appInfo, standard: [about])))
        }
        return bar
    }
}
