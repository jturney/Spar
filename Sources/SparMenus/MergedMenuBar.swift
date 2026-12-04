// The menu bar of a Windows desktop app whose remote windows' pages draw it: the session's menus
// with the app's own spliced in, as data the session draws (docs/desktop.md, "Remote windows
// beside local ones").

import Observation
import SparCore
import SparRuntime

/// The session's menus merged with the app's own commands, as the bar a session draws in its
/// pages, which the desktop app hands back through `{"desktop":{"bar":…}}`.
///
/// The session's items keep their ids, and the app's get ids in an `app:` namespace the session
/// never issues, `app:<generation>.<index>`, which the session sends back when the user chooses
/// one. The app's commands are read under Observation tracking, as a native host's menu bar is,
/// so the bar is merged and sent again whenever what they read changes, or the session sends
/// menus of its own.
@MainActor
package final class MergedMenuBar {
    /// The prefix of every id the app's own items carry.
    package nonisolated static let idPrefix = "app:"

    /// The bar as last sent; `nil` until the session has sent menus.
    package private(set) var bar: RemoteMenuBar?

    private let commandSources: [@MainActor () -> any Commands]
    private let keyWindow: KeyWindowValues
    private let platform: MenuPlatform
    private let openSettings: (@MainActor () -> Void)?
    private let send: @MainActor (RemoteMenuBar) -> Void
    private var session: RemoteMenuBar?
    private var generation = 0
    /// The latest bar's app commands, in the order their ids number them.
    private var actions: [@MainActor () -> Void] = []
    /// The generation before the latest one and its commands: a command chosen from it as the
    /// latest was on its way still runs, as the user chose it.
    private var previous: (generation: Int, actions: [@MainActor () -> Void])?
    /// The latest bar's menus with the app's commands numbered by index alone, to tell whether a
    /// rebuild changed anything the session draws.
    private var shown: [RemoteMenuBar.Menu]?
    /// Which tracking pass is the current one; an older one's change is ignored.
    private var pass = 0

    /// - Parameters:
    ///   - keyWindow: The focused values the app's commands read; a remote window has none of
    ///     the app's own windows' values.
    ///   - platform: The conventions of the session's menus, `.windows`.
    ///   - openSettings: Opens the app's settings window, when it has one: the bar gets its item.
    ///   - send: Sends each bar the session should draw.
    package init(
        commandSources: [@MainActor () -> any Commands], keyWindow: KeyWindowValues,
        platform: MenuPlatform = .windows, openSettings: (@MainActor () -> Void)? = nil,
        send: @escaping @MainActor (RemoteMenuBar) -> Void
    ) {
        self.commandSources = commandSources
        self.keyWindow = keyWindow
        self.platform = platform
        self.openSettings = openSettings
        self.send = send
    }

    /// The session sent a menu bar: merges it with the app's commands and sends the result, even
    /// when it equals the last, since a session that has started afresh has drawn nothing yet.
    package func update(session: RemoteMenuBar) {
        self.session = session
        rebuild(isForced: true)
    }

    /// Runs the app's command with this id, if it's in the bar last sent or the one before it; an
    /// id from an older bar, or one this never issued, does nothing.
    @discardableResult
    package func perform(_ id: String) -> Bool {
        guard id.hasPrefix(Self.idPrefix) else { return false }
        let parts = id.dropFirst(Self.idPrefix.count).split(
            separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let generation = Int(parts[0]), let index = Int(parts[1]) else {
            return false
        }
        let commands =
            generation == self.generation
            ? actions : generation == previous?.generation ? previous?.actions ?? [] : []
        guard commands.indices.contains(index) else { return false }
        commands[index]()
        return true
    }

    private func rebuild(isForced: Bool) {
        guard let session else { return }
        pass += 1
        let thisPass = pass
        var actions: [@MainActor () -> Void] = []
        let menus = withObservationTracking {
            // Commands' @FocusedValue properties read the key window's values; reading them
            // here, under tracking, merges again when either changes.
            FocusedValueStore.current = keyWindow.store
            defer { FocusedValueStore.current = nil }
            let layout = MenuLayout.merge(
                session: session.layout(choose: { _ in }),
                commands: CommandsDescription(commandSources.map { $0() }), platform: platform,
                openSettings: openSettings)
            return layout.map { menu in
                RemoteMenuBar.Menu(
                    title: menu.title,
                    items: menu.entries.map { Self.item($0, actions: &actions) })
            }
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.pass == thisPass else { return }
                self.rebuild(isForced: false)
            }
        }
        // The commands' closures are new each time, but while the bar shows the same, the ids
        // the session has still name the same commands.
        guard isForced || menus != shown else {
            self.actions = actions
            return
        }
        if bar != nil {
            previous = (generation, self.actions)
        }
        generation += 1
        self.actions = actions
        shown = menus
        let sent = RemoteMenuBar(
            version: session.version,
            menus: menus.map { Self.numbered($0, generation: generation) })
        bar = sent
        send(sent)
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
            if let id = description.remoteID {
                // One of the session's: it keeps its id.
                return .command(
                    id: id, title: description.title,
                    shortcut: description.shortcut.map(RemoteMenuBar.Shortcut.init),
                    isEnabled: description.isEnabled, isOn: description.isOn)
            }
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
                id: "\(idPrefix)\(actions.count - 1)", title: description.title,
                shortcut: description.shortcut.map(RemoteMenuBar.Shortcut.init),
                isEnabled: description.isEnabled, isOn: description.isOn)
        }
    }

    /// A menu whose app commands' ids, which `item` numbered by index alone, are
    /// `app:<generation>.<index>`.
    private static func numbered(
        _ menu: RemoteMenuBar.Menu, generation: Int
    ) -> RemoteMenuBar.Menu {
        RemoteMenuBar.Menu(
            title: menu.title,
            items: menu.items.map { item in
                guard
                    case .command(let id, let title, let shortcut, let isEnabled, let isOn) = item,
                    id.hasPrefix(idPrefix)
                else { return item }
                return .command(
                    id: "\(idPrefix)\(generation).\(id.dropFirst(idPrefix.count))", title: title,
                    shortcut: shortcut, isEnabled: isEnabled, isOn: isOn)
            })
    }
}
