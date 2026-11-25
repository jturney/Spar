import SparCore
import SparProtocol

/// Turns a view tree into patch frames and keeps the renderer's tree up to date.
///
/// State changes, environment changes and changes to `@Observable` models mark the views that
/// read them dirty. The runtime then asks its ``FrameScheduler`` for a frame and re-renders only
/// the dirty views, parents first, in one pass that sends one frame:
///
/// ```swift
/// let runtime = Runtime { frame in renderer.send(try frame.encoded()) }
/// runtime.mount(ContentView())
/// ```
@MainActor
public final class Runtime {
    private let graph: ViewGraph
    private let sink: @MainActor (PatchFrame) -> Void
    private let scheduler: any FrameScheduler
    private var frameRequested = false

    /// The number of update passes run so far, for tests and diagnostics.
    public private(set) var passCount = 0

    /// Creates a runtime.
    ///
    /// - Parameters:
    ///   - scheduler: Decides when update passes run. By default, a main-actor task after the
    ///     current turn.
    ///   - sink: Receives each frame, in order.
    ///   - diagnostics: Which development checks to run. By default, all of them in debug
    ///     builds and none in release builds.
    ///   - onRender: Receives a record of each `body` that runs in an update, and why: the
    ///     state, environment value or `@Observable` property that changed, or the parent's
    ///     re-render. `nil`, the default, collects nothing.
    ///   - onWarning: Receives warnings about the view tree, such as duplicate `ForEach` ids.
    ///     By default they are printed.
    public convenience init(
        scheduler: any FrameScheduler = TaskFrameScheduler(),
        sink: @escaping @MainActor (PatchFrame) -> Void,
        diagnostics: RuntimeDiagnostics = .forThisBuild,
        onRender: (@MainActor (RenderRecord) -> Void)? = nil,
        onWarning: @escaping @MainActor (String) -> Void = { print("[Spar] \($0)") }
    ) {
        self.init(
            scheduler: scheduler, sink: sink, diagnostics: diagnostics, focusedValues: nil,
            onRender: onRender, onWarning: onWarning)
    }

    /// Creates a runtime that publishes `.focusedSceneValue`s to a host's store.
    package init(
        scheduler: any FrameScheduler, sink: @escaping @MainActor (PatchFrame) -> Void,
        diagnostics: RuntimeDiagnostics, focusedValues: FocusedValueStore?,
        onRender: (@MainActor (RenderRecord) -> Void)?,
        onWarning: @escaping @MainActor (String) -> Void
    ) {
        self.sink = sink
        self.scheduler = scheduler
        graph = ViewGraph(diagnostics: diagnostics, focusedValues: focusedValues, warn: onWarning)
        graph.onRender = onRender
        graph.requestPass = { [weak self] in self?.requestFrame() }
    }

    /// Mounts a view as the root of the tree, replacing any previous root.
    public func mount<Root: View>(_ view: Root) {
        graph.setRoot(view)
        finishTopDownUpdate()
    }

    /// Reconciles the tree against a new value of the root view.
    ///
    /// Views keep their identity, and so their state, wherever their position and type are
    /// unchanged. Only the ops for what changed are sent.
    public func update<Root: View>(_ view: Root) {
        graph.setRoot(view)
        finishTopDownUpdate()
    }

    /// Runs the handler for an event the renderer forwarded. Any state it changes is applied in
    /// the next update pass.
    public func dispatch(handler: HandlerID, event: EventPayload) {
        graph.dispatch(handler: handler, event: event)
        flush()
    }

    /// Whether a change is waiting for an update pass.
    public var hasPendingUpdates: Bool { graph.hasPendingUpdates }

    private func finishTopDownUpdate() {
        // An environment change can leave readers dirty inside a subtree the top-down pass
        // skipped; render them now, in the same frame.
        if graph.hasPendingUpdates {
            graph.runPass()
        }
        flush()
    }

    private func requestFrame() {
        guard !frameRequested else { return }
        frameRequested = true
        scheduler.requestFrame { [weak self] in self?.runFrame() }
    }

    private func runFrame() {
        frameRequested = false
        guard graph.hasPendingUpdates else { return }
        passCount += 1
        graph.runPass()
        flush()
    }

    private func flush() {
        graph.resolveShortcuts()
        graph.resolveLayout()
        graph.flushFocusCalls()
        let frame = graph.builder.takeFrame()
        if !frame.ops.isEmpty {
            sink(frame)
        }
        graph.runLifecycleWork()
    }
}
