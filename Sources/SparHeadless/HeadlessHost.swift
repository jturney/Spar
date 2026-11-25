import SparCore
import SparProtocol
import SparRuntime

/// Runs views against a ``HeadlessTree`` for tests: mount, inspect, send events, and assert on
/// the frames sent.
///
/// ```swift
/// let host = HeadlessHost()
/// try host.mount(Counter())
/// try host.click(host.find(text: "Increment"))
/// #expect(host.markup.contains("Count: 1"))
/// ```
///
/// Every frame is encoded and decoded on its way to the tree, so the wire format is exercised
/// too.
@MainActor
public final class HeadlessHost {
    /// The tree the frames have built.
    public private(set) var tree = HeadlessTree()
    /// Every frame sent, in order.
    public private(set) var frames: [PatchFrame] = []
    /// Warnings the runtime reported.
    public private(set) var warnings: [String] = []
    /// Every `body` that ran in an update, and why, in order.
    public private(set) var renders: [RenderRecord] = []
    private var runtime: Runtime?
    private let scheduler = ManualFrameScheduler()
    private var failure: HeadlessError?
    private let delivery: Delivery
    private var eventsInFlight: [(handler: HandlerID, event: EventPayload)] = []
    private var framesInFlight: [PatchFrame] = []

    /// When events reach Swift and frames reach the tree.
    public enum Delivery: Sendable {
        /// Each event reaches Swift at once, and each frame is applied as soon as it is sent.
        case immediate
        /// Events and frames wait until the test calls ``deliverEvents()`` or
        /// ``deliverFrames()``, to simulate a slow connection between Swift and the page. The
        /// tree still updates at once for what the user does, as the DOM would.
        case manual
    }

    /// Creates a host with an empty tree.
    ///
    /// Frames run only when the host runs them: after each event it sends, and when a test
    /// calls ``flushUpdates()`` or ``settle()``.
    ///
    /// - Parameters:
    ///   - diagnostics: Which development checks the runtime runs. By default, all of them in
    ///     debug builds and none in release builds.
    ///   - delivery: When events reach Swift and frames reach the tree.
    public init(diagnostics: RuntimeDiagnostics = .forThisBuild, delivery: Delivery = .immediate) {
        self.delivery = delivery
        runtime = Runtime(
            scheduler: scheduler,
            sink: { [weak self] frame in self?.receive(frame) },
            diagnostics: diagnostics,
            onRender: { [weak self] record in self?.renders.append(record) },
            onWarning: { [weak self] warning in self?.warnings.append(warning) })
    }

    /// The number of update passes the runtime has run.
    public var passCount: Int { runtime?.passCount ?? 0 }

    /// Whether a change is waiting for an update pass.
    public var hasPendingUpdates: Bool { runtime?.hasPendingUpdates ?? false }

    /// Runs the update pass for any changes made so far, as the next frame would.
    public func flushUpdates() throws(HeadlessError) {
        scheduler.runPendingFrames()
        try check()
    }

    /// Lets main-actor tasks run, including the hop `@Observable` changes take, then runs the
    /// update passes they asked for.
    ///
    /// Other work queued on the main actor can delay the hop, so this keeps yielding until
    /// nothing has been pending for several yields in a row.
    public func settle() async throws(HeadlessError) {
        var idleYields = 0
        for _ in 0..<1_000 where idleYields < 10 {
            await Task.yield()
            if scheduler.hasPendingFrame {
                scheduler.runPendingFrames()
                idleYields = 0
            } else {
                idleYields += 1
            }
        }
        try check()
    }

    /// The last frame sent, if any.
    public var lastFrame: PatchFrame? { frames.last }

    /// The ops of the last frame, described with strings resolved; see
    /// ``HeadlessTree/describe(_:)``.
    public var lastOps: [String] { lastFrame.map { tree.describe($0) } ?? [] }

    /// The tree as markup; see ``HeadlessTree/markup``.
    public var markup: String { tree.markup }

    /// Mounts a view as the root.
    public func mount<Root: View>(_ view: Root) throws(HeadlessError) {
        runtime?.mount(view)
        try check()
    }

    /// Reconciles against a new value of the root view.
    public func update<Root: View>(_ view: Root) throws(HeadlessError) {
        runtime?.update(view)
        try check()
    }

    // MARK: Queries

    /// Every node below the root that matches, in document order.
    public func findAll(where predicate: (HeadlessNode) -> Bool) -> [HeadlessNode] {
        tree.descendants().filter(predicate)
    }

    /// The first element whose text content is exactly `text`, innermost first.
    public func find(text: String) -> HeadlessNode? {
        findAll { !$0.isText && tree.textContent(of: $0.id) == text }.last
    }

    /// The first element of a kind.
    public func find(kind: String) -> HeadlessNode? {
        findAll { $0.kind == kind }.first
    }

    /// The first element with an ARIA role.
    public func find(role: String) -> HeadlessNode? {
        findAll { $0.attributes["role"] == .string(role) }.first
    }

    /// The text content of a node and its descendants.
    public func text(of node: HeadlessNode) -> String {
        tree.textContent(of: node.id)
    }

    // MARK: Events

    /// Sends a `click` to a node, as if the user clicked it.
    public func click(_ node: HeadlessNode?) throws(HeadlessError) {
        try send(EventPayload(kind: "click"), to: node)
    }

    /// Types into a text input: sets its value, then sends an `input` event carrying the
    /// edit's `seq`, as the DOM and the renderer do.
    public func type(_ value: String, into node: HeadlessNode?) throws(HeadlessError) {
        guard let node, tree.nodes[node.id] != nil else {
            throw .unknownNode(node?.id ?? .null, op: -1)
        }
        let seq = tree.recordInput(value, of: node.id)
        try send(EventPayload(kind: "input", value: value, seq: seq), to: node)
    }

    /// Sends an event to a node, bubbling up to the nearest ancestor that listens for it, as
    /// DOM events do; clicking a button's label clicks the button.
    public func send(_ event: EventPayload, to node: HeadlessNode?) throws(HeadlessError) {
        guard let node, tree.nodes[node.id] != nil else {
            throw .unknownNode(node?.id ?? .null, op: -1)
        }
        var target = tree.nodes[node.id]
        while let current = target, current.listeners[event.kind] == nil {
            target = tree.nodes[current.parent]
        }
        guard let handler = target?.listeners[event.kind] else { return }
        switch delivery {
        case .immediate:
            dispatch(handler: handler, event: event)
            try check()
        case .manual:
            eventsInFlight.append((handler, event))
        }
    }

    /// Whether events are waiting to reach Swift, with ``Delivery/manual``.
    public var hasEventsInFlight: Bool { !eventsInFlight.isEmpty }

    /// Whether frames are waiting to reach the tree, with ``Delivery/manual``.
    public var hasFramesInFlight: Bool { !framesInFlight.isEmpty }

    /// Delivers the waiting events to Swift, in order, each in its own turn; the frames they
    /// cause wait in turn for ``deliverFrames()``.
    public func deliverEvents() throws(HeadlessError) {
        let events = eventsInFlight
        eventsInFlight = []
        for (handler, event) in events {
            dispatch(handler: handler, event: event)
        }
        try check()
    }

    /// Applies the waiting frames to the tree, in order.
    public func deliverFrames() throws(HeadlessError) {
        let frames = framesInFlight
        framesInFlight = []
        for frame in frames {
            apply(frame)
        }
        try check()
    }

    private func dispatch(handler: HandlerID, event: EventPayload) {
        runtime?.dispatch(handler: handler, event: event)
        // The event's turn is over; the frame that follows applies what it changed.
        scheduler.runPendingFrames()
    }

    // MARK: Frames

    private func receive(_ frame: PatchFrame) {
        frames.append(frame)
        switch delivery {
        case .immediate: apply(frame)
        case .manual: framesInFlight.append(frame)
        }
    }

    private func apply(_ frame: PatchFrame) {
        guard failure == nil else { return }
        let bytes: [UInt8]
        do {
            bytes = try frame.encoded()
        } catch {
            failure = .unencodable(error)
            return
        }
        do {
            try tree.apply(bytes)
        } catch {
            failure = error
        }
    }

    private func check() throws(HeadlessError) {
        if let failure {
            self.failure = nil
            throw failure
        }
    }
}
