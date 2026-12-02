import SparCore
import SparProtocol

/// The views a pointer is over in one window, as the page reports it.
///
/// The page sends `pointerenter` and `pointerleave` for mouse and pen only, and none during a
/// drag. This remembers which views are hovered so that one removed under the pointer, whose
/// `pointerleave` can never arrive, is told the pointer left. See "Hover" in
/// `docs/protocol.md`.
@MainActor
final class HoverSession {
    /// The latest action of each hovered view, by its modifier's node.
    private var hovered: [ViewGraph.NodeRef: @MainActor (Bool) -> Void] = [:]

    /// The page's `pointerenter`.
    func enter(_ view: ViewGraph.NodeRef, action: @escaping @MainActor (Bool) -> Void) {
        guard hovered[view] == nil else { return }
        hovered[view] = action
        action(true)
    }

    /// The page's `pointerleave`.
    func leave(_ view: ViewGraph.NodeRef) {
        hovered.removeValue(forKey: view)?(false)
    }

    /// Keeps a hovered view's action current as the view renders again.
    func refresh(_ view: ViewGraph.NodeRef, action: @escaping @MainActor (Bool) -> Void) {
        if hovered[view] != nil {
            hovered[view] = action
        }
    }

    /// A view's node is going away: the action to call with `false`, if it was hovered.
    func remove(_ view: ViewGraph.NodeRef) -> (@MainActor (Bool) -> Void)? {
        hovered.removeValue(forKey: view)
    }
}

/// The effect of `.onHover`: handlers for the pointer entering and leaving. `nil` for any other
/// modifier.
@MainActor
func hoverEffect(
    for modifier: any ViewModifier, session: HoverSession, node: ViewGraph.NodeRef?
) -> ModifierEffect? {
    guard let hover = modifier as? HoverModifier, let node else { return nil }
    session.refresh(node, action: hover.action)
    return ModifierEffect(
        actions: [
            "pointerenter": { _ in session.enter(node, action: hover.action) },
            "pointerleave": { _ in session.leave(node) },
        ])
}
