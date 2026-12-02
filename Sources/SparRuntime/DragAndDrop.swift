import SparCore
import SparProtocol

/// The drag in progress in one window, as the page reports it, and the drop destinations it
/// has highlighted.
///
/// The page runs the drag and matches it to drop destinations by the payload type's token;
/// only events cross the wire, never the payload. The runtime reads the payload when the drag
/// starts and hands it to the destination's action when the drop arrives, so the source may
/// even be gone by then. See "Drag and drop" in `docs/protocol.md`.
@MainActor
final class DragSession {
    /// A drag the page started.
    private struct Active {
        var token: String
        var payload: Any
    }

    private var active: Active?
    /// The latest `isTargeted` of each destination that was told it is targeted, by its
    /// modifier's node.
    private var targeted: [ViewGraph.NodeRef: @MainActor (Bool) -> Void] = [:]
    private let warn: @MainActor (String) -> Void
    private let diagnostics: RuntimeDiagnostics

    init(diagnostics: RuntimeDiagnostics, warn: @escaping @MainActor (String) -> Void) {
        self.diagnostics = diagnostics
        self.warn = warn
    }

    /// The source's `spar-dragstart`: reads the payload. A drag whose end never arrived, as
    /// when a connection dropped, ends here first.
    func start(token: String, payload: () -> Any) {
        finish()
        active = Active(token: token, payload: payload())
    }

    /// A destination's `spar-dragenter`, for a drag of its type.
    func enter(
        _ destination: ViewGraph.NodeRef, token: String,
        isTargeted: @escaping @MainActor (Bool) -> Void
    ) {
        guard let active, active.token == token, targeted[destination] == nil else { return }
        targeted[destination] = isTargeted
        isTargeted(true)
    }

    /// A destination's `spar-dragleave`.
    func leave(_ destination: ViewGraph.NodeRef) {
        targeted.removeValue(forKey: destination)?(false)
    }

    /// A destination's node is going away: the action to call with `false`, if it was targeted,
    /// since its `spar-dragleave` can never arrive.
    func remove(_ destination: ViewGraph.NodeRef) -> (@MainActor (Bool) -> Void)? {
        targeted.removeValue(forKey: destination)
    }

    /// A destination's `spar-drop`: hands it the payload, then ends the drag, since the source
    /// that would send `spar-dragend` may have gone.
    func drop(
        on modifier: DropDestinationModifier, at point: Point
    ) {
        guard let active else {
            warn("a drop arrived with no drag in progress; ignoring it")
            return
        }
        if modifier.accept([active.payload], point) == nil, diagnostics == .development {
            warn(
                "dropDestination for \(modifier.token) was given a \(type(of: active.payload)); ignoring the drop"
            )
        }
        finish()
    }

    /// The source's `spar-dragend`, or the end of a drop: no drag, and no destination targeted.
    func finish() {
        active = nil
        let ended = targeted
        targeted = [:]
        for (_, isTargeted) in ended {
            isTargeted(false)
        }
    }

    /// Keeps a targeted destination's `isTargeted` current as its view renders again.
    func refresh(_ destination: ViewGraph.NodeRef, isTargeted: @escaping @MainActor (Bool) -> Void)
    {
        if targeted[destination] != nil {
            targeted[destination] = isTargeted
        }
    }
}

/// The effect of `.draggable` or `.dropDestination`: the type token as an attribute for the
/// page, and handlers for the drag's events. `nil` for any other modifier.
@MainActor
func dragEffect(
    for modifier: any ViewModifier, session: DragSession, node: ViewGraph.NodeRef?
) -> ModifierEffect? {
    if let draggable = modifier as? DraggableModifier {
        return ModifierEffect(
            attributes: ["data-spar-drag": .string(draggable.token)],
            actions: [
                "spar-dragstart": { _ in
                    session.start(token: draggable.token, payload: draggable.payload)
                },
                "spar-dragend": { _ in session.finish() },
            ])
    }
    if let destination = modifier as? DropDestinationModifier, let node {
        session.refresh(node, isTargeted: destination.isTargeted)
        return ModifierEffect(
            attributes: ["data-spar-drop": .string(destination.token)],
            actions: [
                "spar-dragenter": { _ in
                    session.enter(
                        node, token: destination.token, isTargeted: destination.isTargeted)
                },
                "spar-dragleave": { _ in session.leave(node) },
                "spar-drop": { event in
                    session.drop(
                        on: destination, at: Point(x: event.x ?? 0, y: event.y ?? 0))
                },
            ])
    }
    return nil
}
