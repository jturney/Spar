// The elements a menu is made of, in the structure the renderer opens and moves through itself
// ("Menus" in docs/protocol.md): a button with `aria-haspopup="menu"`, and right after it a
// `role="menu"` popover of items.

import SparCore
import SparProtocol

/// How a menu's button looks: a control among others, or one of a menu bar's titles.
package enum MenuButtonStyle: Equatable, Sendable {
    case button
    case menuBar
    /// A picker's field-like button, named for its title and value. A wide picker has too many
    /// options to size the button by each of them.
    case picker(accessibleName: String, isWide: Bool)
}

/// A menu's button and its list of items, side by side, as the renderer expects them.
@MainActor
package struct MenuParts: View {
    package let label: any View
    package let items: [MenuItemDescription]
    package let style: MenuButtonStyle
    /// The letter Alt opens the menu with, for a menu bar's menus on Windows.
    package let accessKey: Character?

    package init(
        label: any View, items: [MenuItemDescription], style: MenuButtonStyle,
        accessKey: Character? = nil
    ) {
        self.label = label
        self.items = items
        self.style = style
        self.accessKey = accessKey
    }

    package var body: some View {
        MenuTrigger(label: label, style: style, accessKey: accessKey)
        MenuList(items: items)
    }
}

/// A menu's button.
package struct MenuTrigger: View {
    let label: any View
    let style: MenuButtonStyle
    let accessKey: Character?

    package var body: Never { primitiveBody(of: Self.self) }
}

/// A view and its context menu: the view's content, then the menu's items, which the renderer
/// opens at the pointer ("Menus" in docs/protocol.md).
@MainActor
struct ContextMenuParts<Content: View>: View {
    let content: Content
    let items: [MenuItemDescription]

    var body: some View {
        content
        MenuList(items: items)
    }
}

/// A menu's list of items.
@MainActor
package struct MenuList: View {
    let items: [MenuItemDescription]

    package var body: Never { primitiveBody(of: Self.self) }

    /// The items, each identified by its place in the list.
    var itemViews: some View {
        ForEach(Array(items.indices), id: \.self) { index in
            MenuItemView(item: items[index])
        }
    }
}

/// One item of a menu: a command, a command with a checkmark, or a separator.
@MainActor
package struct MenuItemView: View {
    let item: MenuItemDescription

    package var body: Never { primitiveBody(of: Self.self) }
}

/// A command's shortcut, as the item shows it after its title.
package struct MenuShortcutLabel: View, Equatable {
    let text: String

    package var body: Never { primitiveBody(of: Self.self) }
}

/// A menu bar: a row of menus across the top of the page, which the keyboard reaches with F10
/// and Alt when `takesAccessKeys` is set, as on Windows.
@MainActor
package struct MenuBarStrip: View {
    package struct Menu {
        package var title: String
        package var items: [MenuItemDescription]

        package init(title: String, items: [MenuItemDescription]) {
            self.title = title
            self.items = items
        }
    }

    let menus: [Menu]
    let takesAccessKeys: Bool
    /// Whether the bar shows; a hidden bar's commands keep their keyboard shortcuts.
    let isShown: Bool
    /// Whether the bar is in a browser, which keeps some shortcuts for itself.
    let isInBrowser: Bool

    package init(
        menus: [Menu], takesAccessKeys: Bool, isShown: Bool = true, isInBrowser: Bool = false
    ) {
        self.menus = menus
        self.takesAccessKeys = takesAccessKeys
        self.isShown = isShown
        self.isInBrowser = isInBrowser
    }

    /// A warning for each command whose shortcut the browser keeps: opening a window or a tab,
    /// and closing one, never reach the page.
    func browserKeptShortcuts(on platform: RendererPlatform) -> [String] {
        guard isInBrowser else { return [] }
        return menus.flatMap { menu in
            menu.items.compactMap { item -> String? in
                guard let shortcut = item.shortcut, !item.showsShortcutOnly else { return nil }
                let modifiers = resolvedModifiers(shortcut.modifiers, on: platform)
                let primary: EventModifiers = platform == .apple ? .command : .control
                let key = String(shortcut.key.character).lowercased()
                guard modifiers.contains(primary), !modifiers.contains(.option),
                    ["n", "t", "w"].contains(key)
                else { return nil }
                return
                    "the browser keeps \(shortcutLabel(shortcut, on: platform)) for itself, so "
                    + "\(menu.title) > \(item.title) can't be chosen with it in the page"
            }
        }
    }

    package var body: Never { primitiveBody(of: Self.self) }

    /// Each menu, with its access key: the first letter of its title that no menu before it took.
    var menuViews: some View {
        var taken: Set<Character> = []
        let keys: [Character?] = menus.map { menu in
            guard takesAccessKeys else { return nil }
            let key = menu.title.lowercased().first { $0.isLetter && !taken.contains($0) }
            if let key { taken.insert(key) }
            return key
        }
        return ForEach(Array(menus.indices), id: \.self) { index in
            MenuParts(
                label: Text(menus[index].title), items: menus[index].items, style: .menuBar,
                accessKey: keys[index])
        }
    }
}

/// The elements for a menu's parts, or `nil` for any other view.
@MainActor
func menuRendering(
    for view: any View, extraClasses: [String], isDisabled: Bool, platform: RendererPlatform,
    buttonStyle: ButtonStyle = .automatic
) -> ElementRendering? {
    if let strip = view as? MenuBarStrip {
        var attributes: [String: PatchBatchBuilder.Value] = ["role": .string("menubar")]
        if strip.takesAccessKeys {
            attributes["aria-keyshortcuts"] = .string("F10 Alt")
        }
        if !strip.isShown {
            attributes["hidden"] = .bool(true)
        }
        var rendering = ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-menubar"] + extraClasses, attributes: attributes),
            content: strip.menuViews,
            layout: .fixed([]))
        rendering.warnings = strip.browserKeptShortcuts(on: platform)
        return rendering
    }
    if let menu = view as? any MenuProtocol {
        let items = menuItems(in: menu.menuContent).map { item in
            var item = item
            item.isEnabled = item.isEnabled && !isDisabled
            return item
        }
        // `display: contents`, so the button takes the menu's place in its stack.
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-menu-anchor"] + extraClasses),
            content: MenuParts(label: menu.menuLabel, items: items, style: .button),
            layout: .wrapper(forces: [], blocks: .compressesHorizontally))
    }
    if let anchor = view as? any ContextMenuProtocol {
        // A context menu's shortcuts are shown and not registered: a menu per row would put
        // hundreds of competing registrations on the page.
        let items = menuItems(in: anchor.contextItems).map { item in
            var item = item
            item.isEnabled = item.isEnabled && !isDisabled
            item.showsShortcutOnly = true
            return item
        }
        // `display: contents`, so the content takes the view's place in its stack.
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-contextmenu-anchor"] + extraClasses,
                attributes: ["data-spar-contextmenu": .string("")]),
            content: contextMenuParts(anchor.contextContent, items: items),
            layout: .wrapper(forces: [], blocks: []))
    }
    if let trigger = view as? MenuTrigger {
        var attributes: [String: PatchBatchBuilder.Value] = [
            "type": .string("button"),
            "aria-haspopup": .string("menu"),
            "aria-expanded": .string("false"),
        ]
        if let key = trigger.accessKey {
            attributes["aria-keyshortcuts"] = .string("Alt+\(String(key).uppercased())")
        }
        var classes = ["spar-button", "spar-menu-button"]
        switch trigger.style {
        case .button:
            if buttonStyle == .plain {
                classes.append("spar-button-plain")
            }
        case .menuBar:
            classes = ["spar-menubar-item"]
        case .picker(let name, let isWide):
            classes = ["spar-picker-button"] + (isWide ? ["spar-picker-wide"] : [])
            attributes["aria-label"] = .string(name)
            if isDisabled {
                attributes["disabled"] = .bool(true)
            }
        }
        return ElementRendering(
            description: ElementDescription(
                kind: "button", classes: classes + extraClasses, attributes: attributes),
            content: trigger.label,
            layout: .wrapper(forces: [], blocks: .compressesHorizontally))
    }
    if let list = view as? MenuList {
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-menu"] + extraClasses,
                attributes: ["role": .string("menu"), "popover": .string("auto")]),
            content: list.itemViews,
            layout: .fixed([]))
    }
    if let itemView = view as? MenuItemView {
        let item = itemView.item
        switch item.kind {
        case .separator:
            return ElementRendering(
                description: ElementDescription(
                    kind: "div", classes: ["spar-menu-separator"] + extraClasses,
                    attributes: ["role": .string("separator")]),
                layout: .fixed([]))
        case .action, .toggle, .choice:
            var attributes: [String: PatchBatchBuilder.Value] = ["type": .string("button")]
            var classes = ["spar-menu-item"]
            if item.isDestructive {
                classes.append("spar-menu-item-destructive")
            }
            let perform: @MainActor () -> Void
            switch item.kind {
            case .choice(let isSelected, let choose):
                attributes["role"] = .string("menuitemradio")
                attributes["aria-checked"] = .string(isSelected ? "true" : "false")
                perform = choose
            case .toggle(let binding):
                attributes["role"] = .string("menuitemcheckbox")
                attributes["aria-checked"] = .string(binding.wrappedValue ? "true" : "false")
                perform = { binding.wrappedValue.toggle() }
            case .action(let action):
                attributes["role"] = .string("menuitem")
                perform = action
            case .separator:
                return nil
            }
            if !item.isEnabled {
                attributes["aria-disabled"] = .string("true")
            }
            let label = item.shortcut.map { shortcutLabel($0, on: platform) }
            var rendering = ElementRendering(
                description: ElementDescription(
                    kind: "button", classes: classes + extraClasses,
                    attributes: attributes),
                actions: item.isEnabled ? ["click": { _ in perform() }] : [:],
                content: MenuItemLabel(title: item.title, shortcut: label),
                layout: .fixed([]))
            // An available command's shortcut works while its menu is on screen.
            if item.isEnabled, !item.showsShortcutOnly {
                rendering.shortcut = item.shortcut
            }
            return rendering
        }
    }
    if let shortcut = view as? MenuShortcutLabel {
        return ElementRendering(
            description: ElementDescription(
                kind: "span", classes: ["spar-menu-shortcut"] + extraClasses, text: shortcut.text))
    }
    return nil
}

/// A context menu's content and items, opened from the content's type.
@MainActor
private func contextMenuParts<Content: View>(
    _ content: Content, items: [MenuItemDescription]
) -> any View {
    ContextMenuParts(content: content, items: items)
}

/// An item's title, then its shortcut.
private struct MenuItemLabel: View {
    let title: String
    let shortcut: String?

    var body: some View {
        Text(title)
        if let shortcut {
            MenuShortcutLabel(text: shortcut)
        }
    }
}

/// A shortcut as a menu shows it: "⇧⌘D" on Apple's platforms, "Ctrl+Shift+D" elsewhere.
package func shortcutLabel(_ shortcut: KeyboardShortcut, on platform: RendererPlatform) -> String {
    let modifiers = resolvedModifiers(shortcut.modifiers, on: platform)
    if platform == .apple {
        var symbols = ""
        if modifiers.contains(.control) { symbols += "⌃" }
        if modifiers.contains(.option) { symbols += "⌥" }
        if modifiers.contains(.shift) { symbols += "⇧" }
        if modifiers.contains(.command) { symbols += "⌘" }
        let key: String =
            switch shortcut.key.character {
            case "\r": "↩"
            case "\u{1B}": "⎋"
            case "\u{08}": "⌫"
            case " ": "Space"
            case "\u{F700}": "↑"
            case "\u{F701}": "↓"
            case "\u{F702}": "←"
            case "\u{F703}": "→"
            case let character: String(character).uppercased()
            }
        return symbols + key
    }
    var parts: [String] = []
    if modifiers.contains(.control) { parts.append("Ctrl") }
    if modifiers.contains(.shift) { parts.append("Shift") }
    if modifiers.contains(.option) { parts.append("Alt") }
    let key: String =
        switch shortcut.key.character {
        case "\r": "Enter"
        case "\u{1B}": "Esc"
        case "\u{08}": "Backspace"
        case " ": "Space"
        case "\u{F700}": "Up"
        case "\u{F701}": "Down"
        case "\u{F702}": "Left"
        case "\u{F703}": "Right"
        case let character: String(character).uppercased()
        }
    parts.append(key)
    return parts.joined(separator: "+")
}
