#if os(macOS)
    import AppKit
    import Observation
    import SparCore
    import SparRuntime

    #if DEBUG
        import SparDevTools
    #endif

    /// The app's menu bar: the standard menus, with the app's commands placed among them.
    ///
    /// The commands are read under Observation tracking, so when a model they read changes the
    /// menu bar is built again, and titles, enabled states and checkmarks follow the app's state.
    /// Which window is key, as far as menus care: its focused values.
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
    }

    @MainActor
    package final class MenuBar {
        /// The menu bar as last built.
        package private(set) var menu = NSMenu()
        /// How many times the menu bar has been built.
        package private(set) var builds = 0

        private let appName: String
        private let commandSources: [@MainActor () -> any Commands]
        private let keyWindow: KeyWindowValues
        private var actions: [MenuAction] = []
        private weak var application: NSApplication?

        package init(
            appName: String, commandSources: [@MainActor () -> any Commands],
            keyWindow: KeyWindowValues = KeyWindowValues()
        ) {
            self.appName = appName
            self.commandSources = commandSources
            self.keyWindow = keyWindow
            rebuild()
        }

        /// Makes this the application's main menu, now and after every rebuild.
        package func install(in application: NSApplication) {
            self.application = application
            apply()
        }

        private func rebuild() {
            let built = withObservationTracking {
                // Commands' @FocusedValue properties read the key window's values; reading
                // them here, under tracking, rebuilds the menus when either changes.
                FocusedValueStore.current = keyWindow.store
                defer { FocusedValueStore.current = nil }
                return build(CommandsDescription(commandSources.map { $0() }))
            } onChange: { [weak self] in
                Task { @MainActor in self?.rebuild() }
            }
            menu = built.menu
            actions = built.actions
            builds += 1
            apply()
        }

        private func apply() {
            guard let application else { return }
            application.mainMenu = menu
            application.windowsMenu = menu.item(withTitle: "Window")?.submenu
            application.helpMenu = menu.item(withTitle: "Help")?.submenu
        }

        // MARK: Building

        private struct Built {
            var menu: NSMenu
            var actions: [MenuAction]
        }

        private func build(_ commands: CommandsDescription) -> Built {
            var actions: [MenuAction] = []
            func items(_ descriptions: [MenuItemDescription]) -> [NSMenuItem] {
                descriptions.map { item($0, &actions) }
            }
            func around(
                _ placement: CommandGroupPlacement, standard: [NSMenuItem]
            ) -> [NSMenuItem] {
                let replaced = commands.items(.replacing, placement).map(items)
                return (commands.items(.before, placement).map(items) ?? [])
                    + (replaced ?? standard)
                    + (commands.items(.after, placement).map(items) ?? [])
            }

            let bar = NSMenu()
            bar.addItem(
                submenu(
                    appName,
                    around(
                        .appInfo,
                        standard: [
                            standard(
                                "About \(appName)",
                                #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
                        ])
                        + [
                            .separator(),
                            standard("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"),
                            standard(
                                "Hide Others",
                                #selector(NSApplication.hideOtherApplications(_:)), "h",
                                [.command, .option]),
                            standard(
                                "Show All", #selector(NSApplication.unhideAllApplications(_:))),
                            .separator(),
                            standard(
                                "Quit \(appName)", #selector(NSApplication.terminate(_:)), "q"),
                        ]))
            let newItems = around(.newItem, standard: [])
            let saveItems = around(.saveItem, standard: [])
            bar.addItem(
                submenu(
                    "File",
                    newItems + (newItems.isEmpty ? [] : [.separator()])
                        + [standard("Close", #selector(NSWindow.performClose(_:)), "w")]
                        + (saveItems.isEmpty ? [] : [.separator()] + saveItems)))
            bar.addItem(
                submenu(
                    "Edit",
                    [
                        standard("Undo", Selector(("undo:")), "z"),
                        standard("Redo", Selector(("redo:")), "z", [.command, .shift]),
                        .separator(),
                        standard("Cut", #selector(NSText.cut(_:)), "x"),
                        standard("Copy", #selector(NSText.copy(_:)), "c"),
                        standard("Paste", #selector(NSText.paste(_:)), "v"),
                        standard("Select All", #selector(NSText.selectAll(_:)), "a"),
                    ]))
            for menu in commands.menus {
                bar.addItem(submenu(menu.name, items(menu.items)))
            }
            if let history = keyWindow.history, history.hasStack {
                bar.addItem(
                    submenu(
                        "Go",
                        [
                            command("Back", "[", enabled: history.canGoBack, &actions) {
                                history.back()
                            },
                            command("Forward", "]", enabled: history.canGoForward, &actions) {
                                history.forward()
                            },
                        ]))
            }
            #if DEBUG
                if let overlay = keyWindow.layoutOverlay {
                    let inspector = keyWindow.graphInspector
                    bar.addItem(
                        submenu(
                            "Debug",
                            [
                                item(
                                    MenuItemDescription(
                                        kind: .toggle(
                                            Binding(
                                                get: { overlay.isShown },
                                                set: { overlay.isShown = $0 })),
                                        title: "Show Layout",
                                        shortcut: KeyboardShortcut(
                                            "l", modifiers: [.control, .option, .command]),
                                        isEnabled: true),
                                    &actions),
                                item(
                                    MenuItemDescription(
                                        kind: .toggle(
                                            Binding(
                                                get: { inspector?()?.isShown ?? false },
                                                set: { inspector?()?.isShown = $0 })),
                                        title: "Show Graph Inspector",
                                        shortcut: KeyboardShortcut(
                                            "i", modifiers: [.control, .option, .command]),
                                        isEnabled: true),
                                    &actions),
                            ]))
                }
            #endif
            bar.addItem(
                submenu(
                    "Window",
                    [
                        standard("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
                        standard("Zoom", #selector(NSWindow.performZoom(_:))),
                        .separator(),
                        standard(
                            "Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
                    ]))
            let help = around(.help, standard: [])
            if !help.isEmpty {
                bar.addItem(submenu("Help", help))
            }
            return Built(menu: bar, actions: actions)
        }

        private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let menu = NSMenu(title: title)
            menu.autoenablesItems = false
            for item in items {
                menu.addItem(item)
            }
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            return holder
        }

        /// A standard command, sent along the responder chain to whatever handles it.
        private func standard(
            _ title: String, _ action: Selector, _ key: Character? = nil,
            _ modifiers: EventModifiers = .command
        ) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            if let key {
                apply(KeyboardShortcut(KeyEquivalent(key), modifiers: modifiers), to: item)
            }
            return item
        }

        /// A command of the host's own, such as Back.
        private func command(
            _ title: String, _ key: Character, enabled: Bool, _ actions: inout [MenuAction],
            _ perform: @escaping @MainActor () -> Void
        ) -> NSMenuItem {
            item(
                MenuItemDescription(
                    kind: .action(perform), title: title,
                    shortcut: KeyboardShortcut(KeyEquivalent(key)), isEnabled: enabled),
                &actions)
        }

        private func item(
            _ description: MenuItemDescription, _ actions: inout [MenuAction]
        ) -> NSMenuItem {
            let perform: @MainActor () -> Void
            switch description.kind {
            case .separator:
                return .separator()
            case .action(let action):
                perform = action
            case .toggle(let binding):
                perform = { binding.wrappedValue.toggle() }
            }
            let action = MenuAction(perform)
            actions.append(action)
            let item = NSMenuItem(
                title: description.title, action: #selector(MenuAction.runCommand(_:)),
                keyEquivalent: "")
            item.target = action
            item.isEnabled = description.isEnabled
            item.state = description.isOn ? .on : .off
            if let shortcut = description.shortcut {
                apply(shortcut, to: item)
            }
            return item
        }

        private func apply(_ shortcut: KeyboardShortcut, to item: NSMenuItem) {
            item.keyEquivalent = String(shortcut.key.character).lowercased()
            var mask: NSEvent.ModifierFlags = []
            if shortcut.modifiers.contains(.command) { mask.insert(.command) }
            if shortcut.modifiers.contains(.shift) { mask.insert(.shift) }
            if shortcut.modifiers.contains(.option) { mask.insert(.option) }
            if shortcut.modifiers.contains(.control) { mask.insert(.control) }
            item.keyEquivalentModifierMask = mask
        }
    }

    /// The target of a command's menu item.
    @MainActor
    private final class MenuAction: NSObject {
        private let action: @MainActor () -> Void

        init(_ action: @escaping @MainActor () -> Void) {
            self.action = action
        }

        /// Not `perform(_:)`: NSObject's method of that name takes a selector, and the menu
        /// would hand it the menu item instead.
        @objc func runCommand(_ sender: Any?) {
            action()
        }
    }
#endif
