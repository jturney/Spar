// The app's menu bar drawn in the page, for where the platform gives the app none: the browser,
// and Windows, whose classic menu bar can't follow dark mode.

import Observation
import SparCore
import SparRuntime

/// The app's menus as a menu bar across the top of the page, from the same layout the native
/// hosts show.
///
/// Its body reads the app's commands, so the view graph tracks what they read: titles, enabled
/// states and checkmarks follow the app's models, and the key window's focused values.
@MainActor
package struct CommandsMenuBar: View {
    let appName: String
    let commandSources: [@MainActor () -> any Commands]
    let platform: MenuPlatform
    let keyWindow: KeyWindowValues
    let performStandard: @MainActor (StandardCommand) -> Void
    let isShown: Bool
    let openSettings: (@MainActor () -> Void)?

    /// - Parameters:
    ///   - platform: `.web` in the browser; `.windows` in the Windows host.
    ///   - keyWindow: The page's focused values, history and tools.
    ///   - performStandard: Carries out a standard command the host owns, such as Copy or Exit.
    ///   - isShown: Whether the bar shows; a hidden bar's commands keep their shortcuts.
    ///   - openSettings: Opens the app's settings window, when it has one: the menu gets its item.
    package init(
        appName: String, commandSources: [@MainActor () -> any Commands], platform: MenuPlatform,
        keyWindow: KeyWindowValues,
        performStandard: @escaping @MainActor (StandardCommand) -> Void = { _ in },
        isShown: Bool = true, openSettings: (@MainActor () -> Void)? = nil
    ) {
        self.isShown = isShown
        self.openSettings = openSettings
        self.appName = appName
        self.commandSources = commandSources
        self.platform = platform
        self.keyWindow = keyWindow
        self.performStandard = performStandard
    }

    package var body: some View {
        MenuBarStrip(
            menus: menus, takesAccessKeys: platform == .windows, isShown: isShown,
            isInBrowser: platform == .web)
    }

    /// The layout's menus, as items the bar shows.
    private var menus: [MenuBarStrip.Menu] {
        // Commands' @FocusedValue properties read the key window's values.
        FocusedValueStore.current = keyWindow.store
        defer { FocusedValueStore.current = nil }
        let layout = MenuLayout.build(
            CommandsDescription(commandSources.map { $0() }), appName: appName,
            keyWindow: keyWindow, platform: platform, openSettings: openSettings)
        let perform = performStandard
        return layout.map { menu in
            MenuBarStrip.Menu(
                title: menu.title,
                items: menu.entries.map { entry in
                    switch entry {
                    case .command(let item):
                        return item
                    case .separator:
                        return MenuItemDescription(
                            kind: .separator, title: "", shortcut: nil, isEnabled: true)
                    case .standard(let command, let title, let shortcut):
                        var item = MenuItemDescription(
                            kind: .action { perform(command) }, title: title, shortcut: shortcut,
                            isEnabled: true)
                        item.showsShortcutOnly = command.isEditing
                        return item
                    }
                })
        }
    }
}

extension StandardCommand {
    /// Whether it's an editing command, whose keys the page handles itself.
    package var isEditing: Bool {
        switch self {
        case .undo, .redo, .cut, .copy, .paste, .selectAll: true
        default: false
        }
    }
}

/// The app's content with its menu bar drawn in the page.
@MainActor
package struct MenuBarRoot<Content: View>: View {
    let menuBar: CommandsMenuBar
    let content: Content

    package init(menuBar: CommandsMenuBar, content: Content) {
        self.menuBar = menuBar
        self.content = content
    }

    package var body: some View {
        // The bar comes first, where the keyboard reaches it first too; it's fixed to the top of
        // the page, and the root keeps its height free above the content.
        menuBar
        content
    }
}

/// `content` with the app's menu bar drawn above it in the page.
@MainActor
package func withMenuBar(_ menuBar: CommandsMenuBar, _ content: any View) -> any View {
    func wrap<Content: View>(_ content: Content) -> any View {
        MenuBarRoot(menuBar: menuBar, content: content)
    }
    return wrap(content)
}
