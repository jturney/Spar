import SparCore
import SparProtocol

/// The drag in progress in one window, as the page reports it, and the drop destinations that
/// take part in it.
///
/// The page runs the drag and matches it to drop destinations by the payload type's token;
/// only events cross the wire, never the payload. The runtime reads the payload when the drag
/// starts and hands it to the destination's action when the drop arrives, so the source may
/// even be gone by then. Each destination of the drag's type judges the payload with its
/// `validate`, and the page hears which ones refuse it, and why, in a `refuseDrops` op. See
/// "Drag and drop" in `docs/protocol.md`.
@MainActor
final class DragSession {
    /// A drag the page started.
    private struct Active {
        var token: String
        var payload: Any
    }

    /// A mounted drop destination, by its modifier's node.
    private struct Destination {
        /// The modifier as last rendered.
        var modifier: DropDestinationModifier
        /// The verdict on the drag in progress, once judged; `nil` when it must be judged
        /// (again), or no drag of its type runs.
        var verdict: DropVerdict?
        /// Whether the drag is over it, as `isTargeted` was last told.
        var isTargeted = false
        /// The state `onDropState` was last told.
        var reported: DropState = .idle
        /// The element the page was told refuses the drag, and the reason it was given.
        var sent: (host: NodeID, reason: String)?
    }

    private var active: Active?
    private var destinations: [ViewGraph.NodeRef: Destination] = [:]
    /// Elements that stopped being destinations while the page still shows them refusing.
    private var withdrawn: [NodeID] = []
    /// What to tell destinations that stopped being destinations during a render, which waits
    /// for the frame.
    private var goodbyes: [@MainActor () -> Void] = []
    private let warn: @MainActor (String) -> Void
    private let diagnostics: RuntimeDiagnostics

    init(diagnostics: RuntimeDiagnostics, warn: @escaping @MainActor (String) -> Void) {
        self.diagnostics = diagnostics
        self.warn = warn
    }

    /// The source's `spar-dragstart`: reads the payload. Every destination of its type is
    /// judged by ``reconcile(host:exists:)``, before the frame that answers the event. A drag
    /// whose end never arrived, as when a connection dropped, ends here first.
    func start(token: String, payload: () -> Any) {
        finish()
        active = Active(token: token, payload: payload())
    }

    /// Records a destination's modifier as it renders, or with `nil`, that the view is no longer
    /// a destination. A destination that renders during a drag is judged again before the
    /// frame.
    func register(_ node: ViewGraph.NodeRef, _ modifier: DropDestinationModifier?) {
        guard let modifier else {
            if let gone = destinations.removeValue(forKey: node) {
                if let sent = gone.sent {
                    withdrawn.append(sent.host)
                }
                if let goodbye = Self.goodbye(to: gone) {
                    goodbyes.append(goodbye)
                }
            }
            return
        }
        var destination = destinations[node] ?? Destination(modifier: modifier)
        destination.modifier = modifier
        destination.verdict = nil
        destinations[node] = destination
    }

    /// A destination's `spar-dragenter`, for a drag of its type.
    func enter(_ node: ViewGraph.NodeRef, token: String) {
        guard let active, active.token == token, var destination = destinations[node],
            !destination.isTargeted
        else { return }
        destination.isTargeted = true
        destinations[node] = destination
        destination.modifier.isTargeted(true)
        report(node)
    }

    /// A destination's `spar-dragleave`.
    func leave(_ node: ViewGraph.NodeRef) {
        guard var destination = destinations[node], destination.isTargeted else { return }
        destination.isTargeted = false
        destinations[node] = destination
        destination.modifier.isTargeted(false)
        report(node)
    }

    /// A destination's node is going away: what to tell it, if anything, since its
    /// `spar-dragleave` can never arrive and the drag's end won't reach it. The caller runs it
    /// after the frame.
    func remove(_ node: ViewGraph.NodeRef) -> (@MainActor () -> Void)? {
        destinations.removeValue(forKey: node).flatMap(Self.goodbye(to:))
    }

    private static func goodbye(to gone: Destination) -> (@MainActor () -> Void)? {
        guard gone.isTargeted || gone.reported != .idle else { return nil }
        return {
            if gone.isTargeted {
                gone.modifier.isTargeted(false)
            }
            if gone.reported != .idle {
                gone.modifier.onDropState(.idle)
            }
        }
    }

    /// A destination's `spar-drop`: hands it the payload, unless it refuses it, then ends the
    /// drag, since the source that would send `spar-dragend` may have gone. The verdict is
    /// asked again here, so a drop that reached Swift before the page heard the refusal still
    /// doesn't reach the action.
    func drop(on modifier: DropDestinationModifier, at point: Point) {
        guard let active else {
            warn("a drop arrived with no drag in progress; ignoring it")
            return
        }
        if case .refuse = modifier.validate(active.payload) {
            finish()
            return
        }
        if modifier.accept([active.payload], point) == nil, diagnostics == .development {
            warn(
                "dropDestination for \(modifier.token) was given a \(type(of: active.payload)); ignoring the drop"
            )
        }
        finish()
    }

    /// The source's `spar-dragend`, or the end of a drop: no drag, no destination targeted,
    /// and every destination idle. The page has taken its refusals off by now.
    func finish() {
        active = nil
        withdrawn = []
        for node in Array(destinations.keys) {
            guard var destination = destinations[node] else { continue }
            let wasTargeted = destination.isTargeted
            destination.isTargeted = false
            destination.verdict = nil
            destination.sent = nil
            destinations[node] = destination
            if wasTargeted {
                destination.modifier.isTargeted(false)
            }
            report(node)
        }
    }

    /// Before a frame is sent: judges each destination of the drag's type that needs it, tells
    /// each whose state changed, and returns what the page must hear: each element that refuses
    /// the drag with its reason, or with `nil` when it no longer does. `host` gives the element
    /// a destination's modifier marks, or `nil` when there isn't exactly one; `exists` says
    /// whether an element is still on the page.
    func reconcile(
        host: (ViewGraph.NodeRef) -> NodeID?, exists: (NodeID) -> Bool
    ) -> [(node: NodeID, reason: String?)] {
        let said = goodbyes
        goodbyes = []
        for goodbye in said {
            goodbye()
        }
        let changes = withdrawn.filter(exists).map { (node: $0, reason: String?.none) }
        withdrawn = []
        guard let active else { return changes }
        var verdicts: [(node: NodeID, reason: String?)] = []
        for node in Array(destinations.keys) {
            guard destinations[node]?.modifier.token == active.token else { continue }
            let verdict = judge(node)
            guard var destination = destinations[node] else { continue }
            let element = host(node)
            var reason: String?
            if case .refuse(let text) = verdict {
                reason = text
            }
            if let sent = destination.sent, sent.host != element || reason == nil {
                if exists(sent.host) {
                    verdicts.append((sent.host, nil))
                }
                destination.sent = nil
            }
            if let element, let reason, destination.sent?.reason != reason {
                verdicts.append((element, reason))
                destination.sent = (element, reason)
            }
            destinations[node] = destination
            report(node)
        }
        // Element ids grow as elements are made, so the op lists them in a stable order.
        return changes + verdicts.sorted { $0.node < $1.node }
    }

    /// A destination's verdict on the drag in progress, judging it if it hasn't been since it
    /// last rendered; `nil` when no drag of its type runs.
    private func judge(_ node: ViewGraph.NodeRef) -> DropVerdict? {
        guard let active, var destination = destinations[node],
            destination.modifier.token == active.token
        else { return nil }
        if let verdict = destination.verdict {
            return verdict
        }
        // The tokens match, so the payload is of the type `validate` takes.
        let verdict = destination.modifier.validate(active.payload) ?? .accept
        destination.verdict = verdict
        destinations[node] = destination
        return verdict
    }

    /// Tells a destination its state, if it changed since it was last told.
    private func report(_ node: ViewGraph.NodeRef) {
        let verdict = judge(node)
        guard var destination = destinations[node] else { return }
        let state: DropState =
            switch verdict {
            case nil: .idle
            case .accept: .accepting(isTargeted: destination.isTargeted)
            case .refuse(let reason): .refusing(reason: reason, isTargeted: destination.isTargeted)
            }
        guard state != destination.reported else { return }
        destination.reported = state
        destinations[node] = destination
        destination.modifier.onDropState(state)
    }
}

/// The effect of `.draggable` or `.dropDestination`: the type token as an attribute for the
/// page, and handlers for the drag's events. `nil` for any other modifier.
///
/// A drop destination's modifier is recorded with the session as it renders, while `isActive`;
/// an inactive one is forgotten.
@MainActor
func dragEffect(
    for modifier: any ViewModifier, session: DragSession, node: ViewGraph.NodeRef?,
    isActive: Bool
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
        session.register(node, isActive ? destination : nil)
        return ModifierEffect(
            attributes: ["data-spar-drop": .string(destination.token)],
            actions: [
                "spar-dragenter": { _ in session.enter(node, token: destination.token) },
                "spar-dragleave": { _ in session.leave(node) },
                "spar-drop": { event in
                    session.drop(on: destination, at: Point(x: event.x ?? 0, y: event.y ?? 0))
                },
            ])
    }
    return nil
}
