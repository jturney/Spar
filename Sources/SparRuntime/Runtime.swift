import Observation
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
    /// Where views publish `.focusedSceneValue`s and titles.
    private let focusedValues: FocusedValueStore
    /// The title last written to the root.
    private var publishedTitle: String?

    /// The navigation history of this runtime's window or page.
    public let navigationHistory: NavigationHistory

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
            history: nil, mirrorsHistory: false, layoutOverlay: nil, overlayShortcut: false,
            onRender: onRender, onWarning: onWarning)
    }

    /// Creates a runtime for a host.
    ///
    /// - Parameters:
    ///   - focusedValues: Where views publish `.focusedSceneValue`s; a store of its own if `nil`.
    ///   - history: The window's or page's navigation history; one of its own if `nil`.
    ///   - mirrorsHistory: Whether history steps become the page's history entries, with
    ///     `pushHistory` and `replaceHistory`, and the page's back and forward buttons move
    ///     through them, as in the browser.
    ///   - layoutOverlay: Whether the page shows the layout overlay; one of its own if `nil`.
    ///   - overlayShortcut: Whether the page toggles the overlay with Control-Option-Command-L,
    ///     in debug builds; for a browser page, which has no Debug menu.
    package init(
        scheduler: any FrameScheduler, sink: @escaping @MainActor (PatchFrame) -> Void,
        diagnostics: RuntimeDiagnostics, focusedValues: FocusedValueStore?,
        history: NavigationHistory?, mirrorsHistory: Bool, layoutOverlay: LayoutOverlay?,
        overlayShortcut: Bool, plugins: PluginRegistry = PluginRegistry(),
        onRender: (@MainActor (RenderRecord) -> Void)?,
        onWarning: @escaping @MainActor (String) -> Void
    ) {
        self.sink = sink
        self.scheduler = scheduler
        let focusedValues = focusedValues ?? FocusedValueStore()
        self.focusedValues = focusedValues
        navigationHistory = history ?? NavigationHistory()
        navigationHistory.coding = JSONPathCoding()
        graph = ViewGraph(diagnostics: diagnostics, focusedValues: focusedValues, warn: onWarning)
        let overlay = layoutOverlay ?? LayoutOverlay()
        self.layoutOverlay = overlay
        graph.onRender = onRender
        graph.plugins = plugins
        graph.requestPass = { [weak self] in self?.requestFrame() }
        if mirrorsHistory {
            mirrorHistory()
        }
        overlay.onChange = { [weak self] in self?.requestFrame() }
        if overlayShortcut, diagnostics == .development {
            graph.builtinShortcuts["alt+ctrl+meta+l"] = { overlay.isShown.toggle() }
        }
    }

    /// Whether the page shows the layout overlay.
    package let layoutOverlay: LayoutOverlay
    private var publishedOverlay = false

    /// Writes the overlay's state to the root's `data-spar-overlay` when it has changed.
    private func publishOverlay() {
        guard layoutOverlay.isShown != publishedOverlay else { return }
        publishedOverlay = layoutOverlay.isShown
        graph.builder.setProp(
            .root, key: "data-spar-overlay", value: publishedOverlay ? .string("layout") : .null)
    }

    /// Mirrors history steps into the page and listens for its back and forward buttons.
    private func mirrorHistory() {
        let history = navigationHistory
        history.onPush = { [weak self] fragment, index in
            self?.callRoot("pushHistory", fragment, index)
        }
        history.onReplace = { [weak self] fragment, index in
            self?.callRoot("replaceHistory", fragment, index)
        }
        graph.listenOnRoot("popstate") { event in
            if let index = event.value.flatMap({ Int($0) }) {
                history.go(to: index)
            }
        }
    }

    /// Sends the app an event from the extension instance this runtime renders, as the JSON
    /// text of its value.
    package func emitEvent(_ json: String) {
        graph.builder.call(.root, method: "emitEvent", args: [.string(json)])
        requestFrame()
    }

    private func callRoot(_ method: String, _ fragment: String, _ index: Int) {
        graph.builder.call(.root, method: method, args: [.string(fragment), .int(Int64(index))])
        requestFrame()
    }

    /// Writes the top title to the root's `data-spar-title` when it has changed. Titles change
    /// only as views mount and unmount, so checking once per frame is enough.
    private func publishTitle() {
        let title = focusedValues.values.navigationTitle
        guard title != publishedTitle else { return }
        publishedTitle = title
        graph.builder.setProp(
            .root, key: "data-spar-title", value: title.map { .string($0) } ?? .null)
    }

    /// The root with the runtime's history in its environment.
    private func withHistory<Root: View>(_ view: Root) -> some View {
        view.environment(\.navigationHistory, navigationHistory)
    }

    /// Mounts a view as the root of the tree, replacing any previous root.
    public func mount<Root: View>(_ view: Root) {
        graph.setRoot(withHistory(view))
        finishTopDownUpdate()
    }

    /// Reconciles the tree against a new value of the root view.
    ///
    /// Views keep their identity, and so their state, wherever their position and type are
    /// unchanged. Only the ops for what changed are sent.
    public func update<Root: View>(_ view: Root) {
        graph.setRoot(withHistory(view))
        finishTopDownUpdate()
    }

    /// Runs the handler for an event the renderer forwarded. Any state it changes is applied in
    /// the next update pass.
    public func dispatch(handler: HandlerID, event: EventPayload) {
        graph.dispatch(handler: handler, event: event)
        flush()
    }

    /// Frees the elements the page reports have finished their exit transitions.
    package func finishLeaving(_ elements: [NodeID]) {
        graph.finishLeaving(elements)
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
        if graph.hasPendingUpdates {
            passCount += 1
            graph.runPass()
        }
        // A frame can carry ops for the root, such as history calls, with no update at all.
        flush()
    }

    private func flush() {
        publishTitle()
        publishOverlay()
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
