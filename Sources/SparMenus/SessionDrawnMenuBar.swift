// The menu bar a desktop app on Windows merged for a session to draw in its pages: the session's
// menus and the app's own (docs/desktop.md, "Remote windows beside local ones").

import Observation
import SparCore
import SparRuntime

/// The merged bar a session's pages draw, as the desktop app last sent it.
///
/// Every window of a session shares one, so a window that joins draws the bar the others have.
@MainActor
@Observable
package final class DrawnMenuModel {
    /// The bar to draw; `nil` until the desktop app has sent one.
    package private(set) var bar: RemoteMenuBar?

    @ObservationIgnored private let report: @MainActor (String) -> Void
    @ObservationIgnored private var reported: Set<String> = []

    /// - Parameter report: Told, once for each shortcut, that an app item's was taken away.
    package init(report: @escaping @MainActor (String) -> Void = { _ in }) {
        self.report = report
    }

    /// Takes the bar the desktop app sent, unless it was merged from a session bar older than
    /// `session`'s, the session's latest, or than the bar already drawn, which the desktop app
    /// will send a newer one to replace. An app item whose shortcut a session item has keeps its
    /// place without the shortcut, so the session's wins, and that's reported once.
    ///
    /// - Returns: Whether the bar was taken.
    @discardableResult
    package func draw(_ bar: RemoteMenuBar, session: Int) -> Bool {
        guard bar.version >= session, bar.version >= self.bar?.version ?? 0 else { return false }
        var taken: Set<String> = []
        for menu in bar.menus {
            for item in menu.items {
                switch item {
                case .command(let id, _, let shortcut?, _, _) where !Self.isApp(id):
                    taken.insert(shortcut.normalized)
                case .standard(_, _, let shortcut?):
                    taken.insert(shortcut.normalized)
                default:
                    break
                }
            }
        }
        var clashes: [String] = []
        let menus = bar.menus.map { menu in
            RemoteMenuBar.Menu(
                title: menu.title,
                items: menu.items.map { item in
                    guard
                        case .command(let id, let title, let shortcut?, let isEnabled, let isOn) =
                            item, Self.isApp(id), taken.contains(shortcut.normalized)
                    else { return item }
                    clashes.append("\(menu.title) > \(title)")
                    return .command(
                        id: id, title: title, shortcut: nil, isEnabled: isEnabled, isOn: isOn)
                })
        }
        self.bar = RemoteMenuBar(version: bar.version, menus: menus)
        for clash in clashes where reported.insert(clash).inserted {
            report("\(clash) has the shortcut of one of the session's own; the session's wins")
        }
        return true
    }

    /// Whether an id is one of the desktop app's own items'.
    package static func isApp(_ id: String) -> Bool { id.hasPrefix(MergedMenuBar.idPrefix) }
}

extension RemoteMenuBar.Shortcut {
    /// The shortcut as a key that ignores a letter's case and the modifiers' order.
    fileprivate var normalized: String {
        key.lowercased() + "|" + modifiers.sorted().joined(separator: ",")
    }
}

/// The menu bar across the top of a session's page on Windows, drawn from the bar its desktop
/// app merged: the session's menus with the app's own, in the same bar the app's own windows
/// draw. Until the desktop app sends one, it draws `fallback`, the session's own.
///
/// Choosing a session's item, an app's item or a standard command goes to `choose`, which sends
/// each where it runs.
@MainActor
package struct SessionDrawnMenuBar: View {
    let model: DrawnMenuModel
    let fallback: CommandsMenuBar
    let choose: @MainActor (String) -> Void
    let performStandard: @MainActor (StandardCommand) -> Void

    /// - Parameters:
    ///   - model: The merged bar, which the view follows.
    ///   - fallback: The session's own bar, drawn until the model has one.
    ///   - choose: Runs a command by the id it has in the bar: the session's here, the desktop
    ///     app's by asking it.
    ///   - performStandard: Carries out a standard command, which the desktop app owns.
    package init(
        model: DrawnMenuModel, fallback: CommandsMenuBar,
        choose: @escaping @MainActor (String) -> Void,
        performStandard: @escaping @MainActor (StandardCommand) -> Void
    ) {
        self.model = model
        self.fallback = fallback
        self.choose = choose
        self.performStandard = performStandard
    }

    package var body: some View {
        if let bar = model.bar {
            MenuBarStrip(menus: menus(of: bar), takesAccessKeys: true)
        } else {
            fallback
        }
    }

    private func menus(of bar: RemoteMenuBar) -> [MenuBarStrip.Menu] {
        let choose = choose
        let perform = performStandard
        return bar.menus.map { menu in
            MenuBarStrip.Menu(
                title: menu.title,
                items: menu.items.map { item in
                    switch item {
                    case .separator:
                        return MenuItemDescription(
                            kind: .separator, title: "", shortcut: nil, isEnabled: true)
                    case .standard(let command, let title, let shortcut):
                        var item = MenuItemDescription(
                            kind: .action { perform(command) }, title: title,
                            shortcut: shortcut?.keyboardShortcut, isEnabled: true)
                        item.showsShortcutOnly = command.isEditing
                        return item
                    case .command(let id, let title, let shortcut, let isEnabled, let isOn):
                        let action: @MainActor () -> Void = { choose(id) }
                        // A checked command keeps its checkmark: a toggle that's on, whose
                        // flip is choosing it.
                        let kind: MenuItemDescription.Kind =
                            isOn
                            ? .toggle(Binding(get: { true }, set: { _ in action() }))
                            : .action(action)
                        return MenuItemDescription(
                            kind: kind, title: title, shortcut: shortcut?.keyboardShortcut,
                            isEnabled: isEnabled)
                    }
                })
        }
    }
}
