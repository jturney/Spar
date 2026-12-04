import SparCore

/// One item of a menu, read from the views in a ``CommandMenu`` or ``CommandGroup``.
@MainActor
package struct MenuItemDescription {
    package enum Kind {
        /// A command; performing it runs the action.
        case action(@MainActor () -> Void)
        /// A command with a checkmark; performing it flips the binding.
        case toggle(Binding<Bool>)
        /// A choice among several, checked while it is the current one; performing it chooses it.
        case choice(isSelected: Bool, perform: @MainActor () -> Void)
        /// A separator.
        case separator
    }

    package var kind: Kind
    package var title: String
    package var shortcut: KeyboardShortcut?
    package var isEnabled: Bool
    /// Whether the page shows the shortcut without taking its key: for editing commands, whose
    /// keys the page handles itself, better than a command sent for them.
    package var showsShortcutOnly = false
    /// Whether the item discards or deletes, which a menu draws in the destructive color.
    package var isDestructive = false
    /// For one of a session's commands in a menu bar a desktop app merges, the id the session
    /// gave it, which a bar sent back to the session names it by.
    package var remoteID: String?

    package init(kind: Kind, title: String, shortcut: KeyboardShortcut?, isEnabled: Bool) {
        self.kind = kind
        self.title = title
        self.shortcut = shortcut
        self.isEnabled = isEnabled
    }

    /// Whether the item shows a checkmark.
    package var isOn: Bool {
        switch kind {
        case .toggle(let binding): return binding.wrappedValue
        case .choice(let isSelected, _): return isSelected
        case .action, .separator: return false
        }
    }
}

/// Every command in an app's ``Commands``, read into plain descriptions for a host to show.
@MainActor
package struct CommandsDescription {
    package struct Menu {
        package var name: String
        package var items: [MenuItemDescription]
    }

    package struct Group {
        package var placement: CommandGroupPlacement
        package var position: CommandGroup<EmptyView>.Position
        package var items: [MenuItemDescription]
    }

    package var menus: [Menu] = []
    package var groups: [Group] = []

    /// Reads commands and everything inside them.
    package init(_ commands: [any Commands]) {
        for command in commands {
            read(command)
        }
    }

    /// The items placed relative to a standard group.
    package func items(
        _ position: CommandGroup<EmptyView>.Position, _ placement: CommandGroupPlacement
    ) -> [MenuItemDescription]? {
        let matching = groups.filter { $0.placement == placement && $0.position == position }
        return matching.isEmpty ? nil : matching.flatMap(\.items)
    }

    private mutating func read(_ commands: any Commands) {
        if let tuple = commands as? any TupleCommandsProtocol {
            for child in tuple.childCommands {
                read(child)
            }
        } else if let menu = commands as? any CommandMenuProtocol {
            menus.append(Menu(name: menu.menuName, items: menuItems(in: menu.menuContent)))
        } else if let group = commands as? any CommandGroupProtocol {
            groups.append(
                Group(
                    placement: group.groupPlacement, position: group.groupPosition,
                    items: menuItems(in: group.groupContent)))
        } else if !commands.isPrimitiveCommands {
            read(commands.erasedCommandsBody)
        }
    }
}

/// The menu items a view describes: buttons, toggles and dividers, through any structure and
/// composite views. Views that aren't commands are ignored.
@MainActor
package func menuItems(in view: any View) -> [MenuItemDescription] {
    var items: [MenuItemDescription] = []
    collectMenuItems(view, isEnabled: true, shortcut: nil, into: &items)
    return items
}

@MainActor
private func collectMenuItems(
    _ view: any View, isEnabled: Bool, shortcut: KeyboardShortcut?,
    into items: inout [MenuItemDescription]
) {
    if let optional = view as? any OptionalViewProtocol {
        if let wrapped = optional.wrappedView {
            collectMenuItems(wrapped, isEnabled: isEnabled, shortcut: shortcut, into: &items)
        }
    } else if let tuple = view as? any TupleViewProtocol {
        for child in tuple.childViews {
            collectMenuItems(child, isEnabled: isEnabled, shortcut: nil, into: &items)
        }
    } else if let conditional = view as? any ConditionalViewProtocol {
        collectMenuItems(
            conditional.activeBranch.view, isEnabled: isEnabled, shortcut: shortcut, into: &items)
    } else if let forEach = view as? any ForEachProtocol {
        for item in forEach.identifiedViews {
            collectMenuItems(item.view, isEnabled: isEnabled, shortcut: nil, into: &items)
        }
    } else if let modified = view as? any ModifiedContentProtocol {
        var enabled = isEnabled
        var key = shortcut
        var modifier = modified.viewModifier
        var isActive = true
        while let conditional = modifier as? any ConditionalModifierProtocol {
            isActive = isActive && conditional.isActive
            modifier = conditional.wrappedModifier
        }
        if isActive, let disabled = modifier as? DisabledModifier, disabled.isDisabled {
            enabled = false
        }
        if isActive, let keyboard = modifier as? KeyboardShortcutModifier {
            key = keyboard.shortcut
        }
        collectMenuItems(modified.contentView, isEnabled: enabled, shortcut: key, into: &items)
    } else if let button = view as? any ButtonProtocol {
        var item = MenuItemDescription(
            kind: .action(button.buttonAction), title: plainText(of: button.labelView),
            shortcut: shortcut, isEnabled: isEnabled)
        item.isDestructive = button.buttonRole == .destructive
        items.append(item)
    } else if let toggle = view as? Toggle {
        items.append(
            MenuItemDescription(
                kind: .toggle(toggle.isOn), title: toggle.title, shortcut: shortcut,
                isEnabled: isEnabled))
    } else if view is Divider {
        items.append(
            MenuItemDescription(kind: .separator, title: "", shortcut: nil, isEnabled: true))
    } else if !view.isPrimitive {
        collectMenuItems(view.erasedBody, isEnabled: isEnabled, shortcut: shortcut, into: &items)
    }
}

/// The text a label shows, for a menu item's title.
@MainActor
package func plainText(of view: any View) -> String {
    if let text = view as? Text {
        return text.content
    }
    if let modified = view as? any ModifiedContentProtocol {
        return plainText(of: modified.contentView)
    }
    if let tuple = view as? any TupleViewProtocol {
        return tuple.childViews.map(plainText(of:)).filter { !$0.isEmpty }.joined(separator: " ")
    }
    if !view.isPrimitive {
        return plainText(of: view.erasedBody)
    }
    return ""
}
