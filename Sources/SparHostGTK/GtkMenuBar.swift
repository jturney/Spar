// The app's menu bar on Linux: the shared layout, with Linux's conventions, as a GMenu whose
// items are actions on the GtkApplication.

#if os(Linux)
    import CGtk
    import Foundation
    import Observation
    import SparCore
    import SparMenus
    import SparNative
    import SparProtocol
    import SparRuntime

    /// The app's menu bar: the standard menus, with the app's commands placed among them, as
    /// `MenuLayout` describes them for Linux.
    ///
    /// The commands are read under Observation tracking, so when a model they read changes the
    /// menu bar is built again, and titles, enabled states and checkmarks follow the app's state.
    /// Each item is an action on the application, `app.command-<n>` for the app's commands and
    /// `app.<standard>` for the standard ones, with the shortcut as its accelerator.
    @MainActor
    package final class GtkMenuBar {
        private let application: UnsafeMutableRawPointer
        private let appName: String
        private let commandSources: [@MainActor () -> any Commands]
        package let keyWindow: KeyWindowValues
        /// Opens the app's settings window, when it has one: the menu gets its item.
        private let openSettings: (@MainActor () -> Void)?
        /// The page of the window that's active, for the Edit menu's commands.
        package var activePage: @MainActor () -> GtkPage? = { nil }
        /// Carries out a standard command before the menu bar does, returning whether it did, as
        /// a remote app does with Quit, Close and editing in its own web views.
        package var performStandard: (@MainActor (StandardCommand) -> Bool)?
        /// Whether it shows a server session's menu bar, which replaces its own.
        private var showsRemote = false
        /// How many times the menu bar has been built.
        package private(set) var builds = 0
        /// The actions the last build added, removed by the next.
        private var actionNames: [String] = []
        /// The application's menu bar, made once and refilled by each build. A window shows the
        /// bar it found when GTK built the window's own, so replacing the application's bar
        /// wouldn't reach it, but a change to this one does.
        private var bar: UnsafeMutableRawPointer?

        /// What each action does, by its handler number, for the C callback.
        private static var handlers: [Int: @MainActor () -> Void] = [:]
        private static var nextHandler = 1

        package init(
            application: UnsafeMutableRawPointer, appName: String,
            commandSources: [@MainActor () -> any Commands],
            keyWindow: KeyWindowValues = KeyWindowValues(),
            openSettings: (@MainActor () -> Void)? = nil
        ) {
            self.application = application
            self.appName = appName
            self.commandSources = commandSources
            self.keyWindow = keyWindow
            self.openSettings = openSettings
            rebuild()
        }

        private func rebuild() {
            guard !showsRemote else { return }
            // Everything the menus show is read under tracking, the GMenu included: a toggle's
            // checkmark reads its binding only when its action is made.
            withObservationTracking {
                // Commands' @FocusedValue properties read the key window's values; reading
                // them here, under tracking, rebuilds the menus when either changes.
                FocusedValueStore.current = keyWindow.store
                defer { FocusedValueStore.current = nil }
                show(
                    MenuLayout.build(
                        CommandsDescription(commandSources.map { $0() }), appName: appName,
                        keyWindow: keyWindow, platform: .linux,
                        openSettings: openSettings))
            } onChange: { [weak self] in
                Task { @MainActor in self?.rebuild() }
            }
        }

        /// Shows a server session's menu bar in place of its own: its commands are sent back to
        /// the session by id with `choose`, and a command with a checkmark shows it.
        package func show(_ remote: RemoteMenuBar, choose: @escaping @MainActor (String) -> Void) {
            showsRemote = true
            show(
                remote.menus.map { menu in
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
                                return .command(
                                    MenuItemDescription(
                                        kind: isOn
                                            ? .toggle(
                                                Binding(get: { true }, set: { _ in choose(id) }))
                                            : .action { choose(id) },
                                        title: title, shortcut: shortcut?.keyboardShortcut,
                                        isEnabled: isEnabled))
                            }
                        })
                })
        }

        /// Makes the menus' model and actions for a layout, in place of the last build's.
        private func show(_ layout: [MenuLayoutMenu]) {
            for name in actionNames {
                spar_application_remove_action(application, name)
            }
            actionNames = []
            Self.handlers = [:]
            guard let bar = bar ?? spar_menu_new() else { return }
            let isNew = self.bar == nil
            self.bar = bar
            var submenus: [(title: String, menu: UnsafeMutableRawPointer)] = []
            var commandCount = 0
            for menu in layout {
                guard let submenu = spar_menu_new(), var section = spar_menu_new() else { continue }
                var sectionIsEmpty = true
                for entry in menu.entries {
                    switch entry {
                    case .separator:
                        if !sectionIsEmpty, let next = spar_menu_new() {
                            spar_menu_append_section(submenu, section)
                            spar_object_unref(section)
                            section = next
                            sectionIsEmpty = true
                        }
                    case .command(let item):
                        commandCount += 1
                        add(item, named: "command-\(commandCount)", to: section)
                        sectionIsEmpty = false
                    case .standard(let command, let title, let shortcut):
                        add(command, title: title, shortcut: shortcut, to: section)
                        sectionIsEmpty = false
                    }
                }
                if !sectionIsEmpty {
                    spar_menu_append_section(submenu, section)
                }
                spar_object_unref(section)
                submenus.append((menu.title, submenu))
            }
            // Refilled in one go, so a window's bar never shows half a build.
            spar_menu_remove_all(bar)
            for submenu in submenus {
                spar_menu_append_submenu(bar, submenu.title, submenu.menu)
                spar_object_unref(submenu.menu)
            }
            if isNew {
                // The application's menu bar, which each application window shows.
                spar_application_set_menubar(application, bar)
            }
            builds += 1
            PageServer.trace("menu bar built, #\(builds)")
        }

        /// Adds one of the app's commands, or the host's own, as an action and a menu item.
        private func add(
            _ item: MenuItemDescription, named name: String, to section: UnsafeMutableRawPointer
        ) {
            let perform: @MainActor () -> Void
            var stateful: gboolean = 0
            switch item.kind {
            case .separator:
                return
            case .action(let action):
                perform = action
            case .toggle(let binding):
                perform = { binding.wrappedValue.toggle() }
                stateful = 1
            case .choice(_, let choose):
                perform = choose
                stateful = 1
            }
            guard let action = spar_action_new(name, stateful, item.isOn ? 1 : 0) else { return }
            spar_action_set_enabled(action, item.isEnabled ? 1 : 0)
            register(action, named: name, perform: perform, shortcut: item.shortcut)
            spar_menu_append(section, item.title, "app.\(name)")
        }

        /// Adds a standard command, which the host carries out itself.
        private func add(
            _ command: StandardCommand, title: String, shortcut: KeyboardShortcut?,
            to section: UnsafeMutableRawPointer
        ) {
            let name = Self.actionName(command)
            guard let action = spar_action_new(name, 0, 0) else { return }
            register(
                action, named: name, perform: { [weak self] in self?.perform(command) },
                shortcut: shortcut)
            spar_menu_append(section, title, "app.\(name)")
        }

        private func register(
            _ action: UnsafeMutableRawPointer, named name: String,
            perform: @escaping @MainActor () -> Void, shortcut: KeyboardShortcut?
        ) {
            let handler = Self.nextHandler
            Self.nextHandler += 1
            Self.handlers[handler] = perform
            spar_signal_connect(
                action, "activate", unsafeBitCast(Self.activated, to: GCallback.self),
                UnsafeMutableRawPointer(bitPattern: handler))
            spar_application_add_action(application, action)
            spar_object_unref(action)
            spar_application_set_accelerator(
                application, "app.\(name)", shortcut.flatMap(Self.accelerator))
            actionNames.append(name)
        }

        private static let activated:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> Void = { _, _, data in
                let handler = Int(bitPattern: data)
                MainActor.assumeIsolated { handlers[handler]?() }
            }

        // MARK: Standard commands

        private static func actionName(_ command: StandardCommand) -> String {
            switch command {
            case .about: "about"
            case .hide: "hide"
            case .hideOthers: "hide-others"
            case .showAll: "show-all"
            case .quit: "quit"
            case .close: "close"
            case .undo: "undo"
            case .redo: "redo"
            case .cut: "cut"
            case .copy: "copy"
            case .paste: "paste"
            case .selectAll: "select-all"
            case .minimize: "minimize"
            case .zoom: "zoom"
            case .bringAllToFront: "bring-all-to-front"
            }
        }

        /// Carries out a standard command: the application's own, or an editing command in the
        /// active window's page, since GTK's accelerators take those keys before the page does.
        private func perform(_ command: StandardCommand) {
            if performStandard?(command) == true { return }
            switch command {
            case .quit:
                spar_application_quit(application)
            case .close:
                if let window = spar_application_active_window(application) {
                    spar_window_close(window)
                }
            case .about:
                spar_show_about(spar_application_active_window(application), appName)
            case .undo: activePage()?.edit("Undo")
            case .redo: activePage()?.edit("Redo")
            case .cut: activePage()?.edit("Cut")
            case .copy: activePage()?.edit("Copy")
            case .paste: activePage()?.edit("Paste")
            case .selectAll: activePage()?.edit("SelectAll")
            case .hide, .hideOthers, .showAll, .minimize, .zoom, .bringAllToFront:
                // macOS's alone; Linux's layout has none of them.
                break
            }
        }

        // MARK: Accelerators

        /// A shortcut as a GTK accelerator, with `.command` as Ctrl: `<Control><Shift>d`.
        package static func accelerator(_ shortcut: KeyboardShortcut) -> String? {
            let modifiers = resolvedModifiers(shortcut.modifiers, on: .other)
            var text = ""
            if modifiers.contains(.control) { text += "<Control>" }
            if modifiers.contains(.shift) { text += "<Shift>" }
            if modifiers.contains(.option) { text += "<Alt>" }
            let key: String
            switch shortcut.key.character {
            case "\r": key = "Return"
            case "\u{1B}": key = "Escape"
            case "\u{08}": key = "BackSpace"
            case " ": key = "space"
            case "\u{F700}": key = "Up"
            case "\u{F701}": key = "Down"
            case "\u{F702}": key = "Left"
            case "\u{F703}": key = "Right"
            case let character:
                guard let scalar = String(character).lowercased().unicodeScalars.first,
                    let name = spar_key_name(scalar.value)
                else { return nil }
                key = String(cString: name)
            }
            return text + key
        }
    }
#endif
