// The menu bar as data, for a desktop app that shows a server's app: the server's session builds
// it from the same layout the native hosts show, and the desktop app draws it with its toolkit
// (docs/server.md, "Desktop apps on a server").

import Observation
import SparCore
import SparRuntime

/// A menu bar a desktop app draws for a server's app, as the session sends it.
///
/// Its JSON is what `{"desktop":{"menus":…}}` carries (`docs/protocol.md`, "Transports"):
///
/// ```json
/// {"version": 3, "menus": [{"title": "Station", "items": [
///   {"command": "3.0", "title": "New Station", "shortcut": {"key": "n", "modifiers": ["command", "option"]},
///    "enabled": true, "checked": false},
///   {"separator": true},
///   {"standard": "close", "title": "Close", "shortcut": {"key": "w", "modifiers": ["command"]}}]}]}
/// ```
package struct RemoteMenuBar: Codable, Equatable, Sendable {
    /// Counts the session's menu bars; a command's id is good only for the bar it came in.
    package var version: Int
    package var menus: [Menu]

    package init(version: Int, menus: [Menu]) {
        self.version = version
        self.menus = menus
    }

    package struct Menu: Codable, Equatable, Sendable {
        package var title: String
        package var items: [Item]

        package init(title: String, items: [Item]) {
            self.title = title
            self.items = items
        }
    }

    /// One entry of a menu.
    package enum Item: Equatable, Sendable {
        /// One of the app's commands, which the desktop app sends back by its id when chosen.
        case command(id: String, title: String, shortcut: Shortcut?, isEnabled: Bool, isOn: Bool)
        /// A command the desktop app carries out itself, such as Copy or Quit.
        case standard(StandardCommand, title: String, shortcut: Shortcut?)
        case separator
    }

    /// A key and its modifiers: `command`, `shift`, `option` and `control`.
    package struct Shortcut: Codable, Equatable, Sendable {
        /// The character the key types, as a string of one character.
        package var key: String
        package var modifiers: [String]

        package init(_ shortcut: KeyboardShortcut) {
            key = String(shortcut.key.character)
            modifiers = Self.names.compactMap { shortcut.modifiers.contains($0.1) ? $0.0 : nil }
        }

        /// The shortcut, or `nil` if the key isn't one character or a modifier is unknown.
        package var keyboardShortcut: KeyboardShortcut? {
            guard key.count == 1, let character = key.first else { return nil }
            var set: EventModifiers = []
            for name in modifiers {
                guard let modifier = Self.names.first(where: { $0.0 == name })?.1 else {
                    return nil
                }
                set.insert(modifier)
            }
            return KeyboardShortcut(KeyEquivalent(character), modifiers: set)
        }

        private static let names: [(String, EventModifiers)] = [
            ("command", .command), ("shift", .shift), ("option", .option), ("control", .control),
        ]
    }
}

extension RemoteMenuBar.Item: Codable {
    private enum Keys: String, CodingKey {
        case command, standard, separator, title, shortcut, enabled, checked
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        if let id = try container.decodeIfPresent(String.self, forKey: .command) {
            self = .command(
                id: id, title: try container.decode(String.self, forKey: .title),
                shortcut: try container.decodeIfPresent(
                    RemoteMenuBar.Shortcut.self, forKey: .shortcut),
                isEnabled: try container.decode(Bool.self, forKey: .enabled),
                isOn: try container.decode(Bool.self, forKey: .checked))
        } else if let name = try container.decodeIfPresent(String.self, forKey: .standard) {
            guard let command = StandardCommand(rawValue: name) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .standard, in: container,
                    debugDescription: "\(name) isn't a standard command")
            }
            self = .standard(
                command, title: try container.decode(String.self, forKey: .title),
                shortcut: try container.decodeIfPresent(
                    RemoteMenuBar.Shortcut.self, forKey: .shortcut))
        } else if try container.decodeIfPresent(Bool.self, forKey: .separator) == true {
            self = .separator
        } else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "a menu item is a command, a standard command or a separator"
                ))
        }
    }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .command(let id, let title, let shortcut, let isEnabled, let isOn):
            try container.encode(id, forKey: .command)
            try container.encode(title, forKey: .title)
            try container.encodeIfPresent(shortcut, forKey: .shortcut)
            try container.encode(isEnabled, forKey: .enabled)
            try container.encode(isOn, forKey: .checked)
        case .standard(let command, let title, let shortcut):
            try container.encode(command.rawValue, forKey: .standard)
            try container.encode(title, forKey: .title)
            try container.encodeIfPresent(shortcut, forKey: .shortcut)
        case .separator:
            try container.encode(true, forKey: .separator)
        }
    }
}

/// A session's menu bar for a desktop app: built from the app's commands under Observation
/// tracking, as a native host's is, so it's built and sent again whenever what the commands read
/// changes, or the key window does; and the commands it sent, by id, to run when chosen.
@MainActor
package final class RemoteMenus {
    /// The menu bar as last sent.
    package private(set) var bar = RemoteMenuBar(version: 0, menus: [])

    private let appName: String
    private let commandSources: [@MainActor () -> any Commands]
    private let keyWindow: KeyWindowValues
    private let platform: MenuPlatform
    private let send: @MainActor (RemoteMenuBar) -> Void
    /// The latest bar's commands, in the order their ids number them.
    private var actions: [@MainActor () -> Void] = []
    /// The bar before the latest one, by version, and its commands: a command chosen from it as
    /// the latest was on its way still runs, as the user chose it.
    private var previous: (version: Int, actions: [@MainActor () -> Void])?
    /// The latest bar with its commands numbered but not versioned, to tell whether a rebuild
    /// changed anything the desktop app shows.
    private var shown: [RemoteMenuBar.Menu]?

    /// - Parameters:
    ///   - platform: The desktop app's platform, `.macOS` or `.linux`.
    ///   - send: Sends each menu bar that differs from the last, the first before this returns.
    package init(
        appName: String, commandSources: [@MainActor () -> any Commands],
        keyWindow: KeyWindowValues, platform: MenuPlatform,
        send: @escaping @MainActor (RemoteMenuBar) -> Void
    ) {
        self.appName = appName
        self.commandSources = commandSources
        self.keyWindow = keyWindow
        self.platform = platform
        self.send = send
        rebuild()
    }

    /// Runs the command with this id, if it's in the menu bar last sent, or the one before it,
    /// which the desktop app may still have shown when the user chose; an id from an older bar,
    /// or one the session never sent, does nothing.
    @discardableResult
    package func perform(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let version = Int(parts[0]), let index = Int(parts[1]) else {
            return false
        }
        let commands =
            version == bar.version
            ? actions : version == previous?.version ? previous?.actions ?? [] : []
        guard commands.indices.contains(index) else { return false }
        commands[index]()
        return true
    }

    private func rebuild() {
        var actions: [@MainActor () -> Void] = []
        let menus = withObservationTracking {
            // Commands' @FocusedValue properties read the key window's values; reading them here,
            // under tracking, builds the bar again when either changes.
            FocusedValueStore.current = keyWindow.store
            defer { FocusedValueStore.current = nil }
            let layout = MenuLayout.build(
                CommandsDescription(commandSources.map { $0() }), appName: appName,
                keyWindow: keyWindow, platform: platform)
            return layout.map { menu in
                RemoteMenuBar.Menu(
                    title: menu.title,
                    items: menu.entries.map { Self.item($0, actions: &actions) })
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.rebuild() }
        }
        // The commands' closures are new each time, but while the bar shows the same, the ids
        // the desktop app has still name the same commands.
        guard menus != shown else {
            self.actions = actions
            return
        }
        if bar.version > 0 {
            previous = (bar.version, self.actions)
        }
        self.actions = actions
        shown = menus
        let version = bar.version + 1
        bar = RemoteMenuBar(
            version: version, menus: menus.map { Self.versioned($0, version: version) })
        send(bar)
    }

    private static func item(
        _ entry: MenuEntry, actions: inout [@MainActor () -> Void]
    ) -> RemoteMenuBar.Item {
        switch entry {
        case .separator:
            return .separator
        case .standard(let command, let title, let shortcut):
            return .standard(
                command, title: title, shortcut: shortcut.map(RemoteMenuBar.Shortcut.init))
        case .command(let description):
            switch description.kind {
            case .separator:
                return .separator
            case .action(let action):
                actions.append(action)
            case .toggle(let binding):
                actions.append { binding.wrappedValue.toggle() }
            case .choice(_, let perform):
                actions.append(perform)
            }
            return .command(
                id: String(actions.count - 1), title: description.title,
                shortcut: description.shortcut.map(RemoteMenuBar.Shortcut.init),
                isEnabled: description.isEnabled, isOn: description.isOn)
        }
    }

    /// A menu whose commands' ids are `<version>.<index>`.
    private static func versioned(_ menu: RemoteMenuBar.Menu, version: Int) -> RemoteMenuBar.Menu {
        RemoteMenuBar.Menu(
            title: menu.title,
            items: menu.items.map { item in
                guard
                    case .command(let index, let title, let shortcut, let isEnabled, let isOn) =
                        item
                else { return item }
                return .command(
                    id: "\(version).\(index)", title: title, shortcut: shortcut,
                    isEnabled: isEnabled, isOn: isOn)
            })
    }
}
