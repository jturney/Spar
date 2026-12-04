#if os(macOS)
    import AppKit
    import Observation
    import SparCore
    import SparNative
    import SparRuntime

    /// The app's menu bar: the standard menus, with the app's commands placed among them.
    ///
    /// The commands are read under Observation tracking, so when a model they read changes the
    /// menu bar is built again, and titles, enabled states and checkmarks follow the app's state.
    @MainActor
    package final class MenuBar {
        /// The menu bar as last built.
        package private(set) var menu = NSMenu()
        /// How many times the menu bar has been built.
        package private(set) var builds = 0

        private let appName: String
        private let commandSources: [@MainActor () -> any Commands]
        private let keyWindow: KeyWindowValues
        /// Opens the app's settings window, when it has one: the menu gets its item.
        private let openSettings: (@MainActor () -> Void)?
        private var actions: [MenuAction] = []
        private weak var application: NSApplication?

        /// The menus a remote window's session sent last, converted once to the layout this
        /// renders; `nil` until a session sends some.
        package var sessionMenus: [MenuLayoutMenu]? {
            didSet { if showsSession { rebuild() } }
        }

        /// Whether a remote window owns the bar, which is then the session's menus with the
        /// app's own spliced in (``MenuLayout/merge(session:commands:platform:openSettings:)``);
        /// otherwise, and until the session sends its menus, the bar is the app's own.
        package var showsSession = false {
            didSet { if showsSession != oldValue { rebuild() } }
        }

        package init(
            appName: String, commandSources: [@MainActor () -> any Commands],
            keyWindow: KeyWindowValues = KeyWindowValues(),
            openSettings: (@MainActor () -> Void)? = nil
        ) {
            self.appName = appName
            self.commandSources = commandSources
            self.keyWindow = keyWindow
            self.openSettings = openSettings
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

        /// Runs the menu item titled `title`, as the user choosing it does; `false` when there's
        /// no such item, or it's disabled.
        package func choose(_ title: String) -> Bool {
            guard let item = Self.find(title, in: menu), item.isEnabled, let action = item.action
            else { return false }
            return NSApplication.shared.sendAction(action, to: item.target, from: item)
        }

        private static func find(_ title: String, in menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.title == title { return item }
                if let submenu = item.submenu, let found = find(title, in: submenu) {
                    return found
                }
            }
            return nil
        }

        // MARK: Building

        private struct Built {
            var menu: NSMenu
            var actions: [MenuAction]
        }

        private func build(_ commands: CommandsDescription) -> Built {
            var actions: [MenuAction] = []
            let bar = NSMenu()
            let layout =
                if showsSession, let sessionMenus {
                    MenuLayout.merge(
                        session: sessionMenus, commands: commands, platform: .macOS,
                        openSettings: openSettings)
                } else {
                    MenuLayout.build(
                        commands, appName: appName, keyWindow: keyWindow, platform: .macOS,
                        openSettings: openSettings)
                }
            for menu in layout {
                bar.addItem(
                    submenu(menu.title, menu.entries.map { entry($0, &actions) }))
            }
            return Built(menu: bar, actions: actions)
        }

        private func entry(_ entry: MenuEntry, _ actions: inout [MenuAction]) -> NSMenuItem {
            switch entry {
            case .separator:
                return .separator()
            case .command(let description):
                return item(description, &actions)
            case .standard(let command, let title, let shortcut):
                let item = NSMenuItem(
                    title: title, action: Self.selector(command), keyEquivalent: "")
                if let shortcut {
                    Self.apply(shortcut, to: item)
                }
                return item
            }
        }

        /// The action a standard command sends along the responder chain, to whatever
        /// handles it.
        package static func selector(_ command: StandardCommand) -> Selector {
            switch command {
            case .about: #selector(NSApplication.orderFrontStandardAboutPanel(_:))
            case .hide: #selector(NSApplication.hide(_:))
            case .hideOthers: #selector(NSApplication.hideOtherApplications(_:))
            case .showAll: #selector(NSApplication.unhideAllApplications(_:))
            case .quit: #selector(NSApplication.terminate(_:))
            case .close: #selector(NSWindow.performClose(_:))
            case .undo: Selector(("undo:"))
            case .redo: Selector(("redo:"))
            case .cut: #selector(NSText.cut(_:))
            case .copy: #selector(NSText.copy(_:))
            case .paste: #selector(NSText.paste(_:))
            case .selectAll: #selector(NSText.selectAll(_:))
            case .minimize: #selector(NSWindow.performMiniaturize(_:))
            case .zoom: #selector(NSWindow.performZoom(_:))
            case .bringAllToFront: #selector(NSApplication.arrangeInFront(_:))
            }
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
            case .choice(_, let choose):
                perform = choose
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
                Self.apply(shortcut, to: item)
            }
            return item
        }

        /// Gives a menu item a shortcut's key equivalent.
        package static func apply(_ shortcut: KeyboardShortcut, to item: NSMenuItem) {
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
