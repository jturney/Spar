// The app's menu bar on Windows: the shared layout, with Windows' conventions, as a Win32 menu
// bar in each window.

#if os(Windows)
    import CWebView2
    import Foundation
    import Observation
    import SparCore
    import SparNative
    import SparRuntime

    /// The app's menu bar: the standard menus, with the app's commands placed among them, as
    /// `MenuLayout` describes them for Windows.
    ///
    /// Everything the menus show is read under Observation tracking, so when a model they read
    /// changes, the menu bar is built again and titles, enabled states and checkmarks follow the
    /// app's state. Each window has a menu bar of its own, made from the same build. A command
    /// runs when it's chosen, which sends its window WM_COMMAND, or when its shortcut is pressed
    /// in the page, which WebView2 offers the app before handling the key itself.
    @MainActor
    package final class Win32MenuBar {
        /// One menu as the last build made it.
        private struct Menu {
            var title: String
            var items: [Item]
        }

        /// One item, with everything it shows read when it was built.
        private struct Item {
            var identifier: UInt32
            var title: String
            var shortcut: KeyboardShortcut?
            var isEnabled: Bool
            var isOn: Bool
            var isSeparator: Bool { identifier == 0 }
        }

        private let appName: String
        private let commandSources: [@MainActor () -> any Commands]
        package let keyWindow: KeyWindowValues
        /// The windows to show the menu bar in.
        package var windows: @MainActor () -> [UnsafeMutableRawPointer] = { [] }
        /// The page of the window that's active, for the Edit menu's commands.
        package var activePage: @MainActor () -> Win32Page? = { nil }
        /// Carries out the standard commands the app owns: Exit, Close and About.
        package var performStandard: @MainActor (StandardCommand) -> Void = { _ in }
        /// How many times the menu bar has been built.
        package private(set) var builds = 0

        private var menus: [Menu] = []
        private var actions: [UInt32: @MainActor () -> Void] = [:]
        /// Each command's identifier and shortcut, for the keys WebView2 offers.
        private var shortcuts: [(shortcut: KeyboardShortcut, identifier: UInt32)] = []

        package init(
            appName: String, commandSources: [@MainActor () -> any Commands],
            keyWindow: KeyWindowValues = KeyWindowValues()
        ) {
            self.appName = appName
            self.commandSources = commandSources
            self.keyWindow = keyWindow
            rebuild()
        }

        private func rebuild() {
            withObservationTracking {
                // Commands' @FocusedValue properties read the key window's values; reading
                // them here, under tracking, rebuilds the menus when either changes.
                FocusedValueStore.current = keyWindow.store
                defer { FocusedValueStore.current = nil }
                build(
                    MenuLayout.build(
                        CommandsDescription(commandSources.map { $0() }), appName: appName,
                        keyWindow: keyWindow, platform: .windows))
            } onChange: { [weak self] in
                Task { @MainActor in self?.rebuild() }
            }
            for window in windows() {
                install(in: window)
            }
        }

        /// Reads a layout into menus and actions; a toggle's checkmark reads its binding here,
        /// under the build's tracking.
        private func build(_ layout: [MenuLayoutMenu]) {
            var next: UInt32 = 1000
            var actions: [UInt32: @MainActor () -> Void] = [:]
            var shortcuts: [(KeyboardShortcut, UInt32)] = []
            menus = layout.map { menu in
                var items: [Item] = []
                for entry in menu.entries {
                    switch entry {
                    case .separator:
                        if let last = items.last, !last.isSeparator {
                            items.append(
                                Item(
                                    identifier: 0, title: "", shortcut: nil, isEnabled: false,
                                    isOn: false))
                        }
                    case .command(let description):
                        let perform: @MainActor () -> Void
                        switch description.kind {
                        case .separator: continue
                        case .action(let action): perform = action
                        case .toggle(let binding): perform = { binding.wrappedValue.toggle() }
                        }
                        next += 1
                        actions[next] = perform
                        items.append(
                            Item(
                                identifier: next, title: description.title,
                                shortcut: description.shortcut, isEnabled: description.isEnabled,
                                isOn: description.isOn))
                        if let shortcut = description.shortcut, description.isEnabled {
                            shortcuts.append((shortcut, next))
                        }
                    case .standard(let command, let title, let shortcut):
                        next += 1
                        actions[next] = { [weak self] in self?.perform(command) }
                        items.append(
                            Item(
                                identifier: next, title: title, shortcut: shortcut,
                                isEnabled: true, isOn: false))
                        // The page's own handling of the editing keys is better than a command
                        // sent for them, so only the app's standard commands take their keys.
                        if let shortcut, !Self.isEditing(command) {
                            shortcuts.append((shortcut, next))
                        }
                    }
                }
                if items.last?.isSeparator == true {
                    items.removeLast()
                }
                return Menu(title: menu.title, items: items)
            }
            self.actions = actions
            self.shortcuts = shortcuts
            builds += 1
            PageServer.trace("menu bar built, #\(builds)")
        }

        /// Gives a window a menu bar of the last build.
        package func install(in window: UnsafeMutableRawPointer) {
            guard let bar = spar_menu_new(1) else { return }
            for menu in menus {
                guard let submenu = spar_menu_new(0) else { continue }
                for item in menu.items {
                    if item.isSeparator {
                        spar_menu_append_separator(submenu)
                    } else {
                        spar_menu_append(
                            submenu, item.identifier, item.title,
                            item.shortcut.map(Self.label), item.isEnabled ? 1 : 0,
                            item.isOn ? 1 : 0)
                    }
                }
                spar_menu_append_submenu(bar, menu.title, submenu)
            }
            spar_win_set_menu(window, bar)
        }

        /// Runs the command a menu item sent with WM_COMMAND; returns whether there was one.
        @discardableResult
        package func perform(identifier: UInt32) -> Bool {
            guard let action = actions[identifier] else { return false }
            action()
            return true
        }

        /// Runs the command whose shortcut a key is, held with `modifiers` (`SPAR_KEY_*`);
        /// returns whether there was one.
        package func perform(key: UInt32, modifiers: UInt32) -> Bool {
            for (shortcut, identifier) in shortcuts
            where Self.matches(shortcut, key: key, modifiers: modifiers) {
                return perform(identifier: identifier)
            }
            return false
        }

        // MARK: Standard commands

        private static func isEditing(_ command: StandardCommand) -> Bool {
            switch command {
            case .undo, .redo, .cut, .copy, .paste, .selectAll: true
            default: false
            }
        }

        /// Carries out a standard command: an editing command in the active page, or the app's.
        private func perform(_ command: StandardCommand) {
            switch command {
            case .undo: activePage()?.edit("undo")
            case .redo: activePage()?.edit("redo")
            case .cut: activePage()?.edit("cut")
            case .copy: activePage()?.edit("copy")
            case .paste: activePage()?.edit("paste")
            case .selectAll: activePage()?.edit("selectAll")
            case .quit, .close, .about: performStandard(command)
            case .hide, .hideOthers, .showAll, .minimize, .zoom, .bringAllToFront:
                // macOS's alone; Windows' layout has none of them.
                break
            }
        }

        // MARK: Shortcuts

        /// The modifiers a shortcut means on Windows, as `SPAR_KEY_*`: `.command` is Ctrl.
        private static func modifierBits(_ shortcut: KeyboardShortcut) -> UInt32 {
            let modifiers = resolvedModifiers(shortcut.modifiers, on: .other)
            var bits: UInt32 = 0
            if modifiers.contains(.control) { bits |= UInt32(SPAR_KEY_CONTROL) }
            if modifiers.contains(.shift) { bits |= UInt32(SPAR_KEY_SHIFT) }
            if modifiers.contains(.option) { bits |= UInt32(SPAR_KEY_ALT) }
            return bits
        }

        /// The virtual key a shortcut's key is, on the current keyboard layout.
        package static func virtualKey(_ key: KeyEquivalent) -> UInt32 {
            switch key.character {
            case "\r": 0x0D
            case "\u{1B}": 0x1B
            case "\u{08}": 0x08
            case "\u{F700}": 0x26
            case "\u{F701}": 0x28
            case "\u{F702}": 0x25
            case "\u{F703}": 0x27
            case let character:
                String(character).lowercased().unicodeScalars.first.map {
                    spar_virtual_key($0.value)
                } ?? 0
            }
        }

        private static func matches(_ shortcut: KeyboardShortcut, key: UInt32, modifiers: UInt32)
            -> Bool
        {
            let wanted = virtualKey(shortcut.key)
            return wanted != 0 && wanted == key && modifierBits(shortcut) == modifiers
        }

        /// A shortcut as Windows menus show it: "Ctrl+Shift+D".
        package static func label(_ shortcut: KeyboardShortcut) -> String {
            let modifiers = resolvedModifiers(shortcut.modifiers, on: .other)
            var parts: [String] = []
            if modifiers.contains(.control) { parts.append("Ctrl") }
            if modifiers.contains(.shift) { parts.append("Shift") }
            if modifiers.contains(.option) { parts.append("Alt") }
            let key: String
            switch shortcut.key.character {
            case "\r": key = "Enter"
            case "\u{1B}": key = "Esc"
            case "\u{08}": key = "Backspace"
            case " ": key = "Space"
            case "\u{F700}": key = "Up"
            case "\u{F701}": key = "Down"
            case "\u{F702}": key = "Left"
            case "\u{F703}": key = "Right"
            case let character: key = String(character).uppercased()
            }
            parts.append(key)
            return parts.joined(separator: "+")
        }
    }
#endif
