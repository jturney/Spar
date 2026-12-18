import Observation
import SparCore
import SparProtocol

// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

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
    package let focusedValues: FocusedValueStore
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
    ///   - platform: The platform the page runs on, from its `hello`, which decides what a
    ///     shortcut's `.command` means.
    package init(
        scheduler: any FrameScheduler, sink: @escaping @MainActor (PatchFrame) -> Void,
        diagnostics: RuntimeDiagnostics, focusedValues: FocusedValueStore?,
        history: NavigationHistory?, mirrorsHistory: Bool, layoutOverlay: LayoutOverlay?,
        overlayShortcut: Bool, platform: RendererPlatform = .apple,
        plugins: PluginRegistry = PluginRegistry(),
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
        graph.platform = platform
        let overlay = layoutOverlay ?? LayoutOverlay()
        self.layoutOverlay = overlay
        self.onRender = onRender
        graph.onRender = onRender
        graph.plugins = plugins
        graph.requestPass = { [weak self] in self?.requestFrame() }
        if mirrorsHistory {
            mirrorHistory()
        }
        overlay.onChange = { [weak self] in self?.requestFrame() }
        if overlayShortcut, diagnostics == .development {
            graph.builtinShortcuts[shortcutName(Self.overlayShortcut, on: platform)] = {
                overlay.isShown.toggle()
            }
        }
        if diagnostics == .development, let install = DevToolsHook.install {
            install(self, overlayShortcut)
        }
    }

    /// The time zone the page reported, which views read as `@Environment(\.timeZone)`; `nil`
    /// until the page has said.
    package var viewerTimeZone: TimeZone? { graph.viewerTimeZone }

    /// Takes the time zone the page reports, and re-renders the views that read it if it changed.
    package func setViewerTimeZone(_ zone: TimeZone) {
        graph.setViewerTimeZone(zone)
    }

    // MARK: Development tools

    private let onRender: (@MainActor (RenderRecord) -> Void)?
    private var renderObservers: [@MainActor (RenderRecord) -> Void] = []
    private var frameObservers: [@MainActor () -> Void] = []
    /// What the development tools installed in this runtime keep, such as the graph inspector.
    package var tools: [AnyObject] = []

    /// Receives every render record from now on, besides the host's own receiver, and starts
    /// counting each node's renders.
    package func observeRenders(_ observer: @escaping @MainActor (RenderRecord) -> Void) {
        renderObservers.append(observer)
        graph.tracksRenders = true
        let onRender = onRender
        let observers = renderObservers
        graph.onRender = { record in
            onRender?(record)
            for observer in observers {
                observer(record)
            }
        }
    }

    /// Runs `observer` just before each frame is sent, so it can add ops of its own.
    package func beforeEachFrame(_ observer: @escaping @MainActor () -> Void) {
        frameObservers.append(observer)
    }

    /// The view graph's tree, for the graph inspector.
    package func inspectGraph() -> [InspectedNode] { graph.inspect() }

    /// The current update pass's number.
    package var currentPass: Int { graph.pass }

    /// Starts each node's render count over.
    package func resetRenderCounts() { graph.resetRenderCounts() }

    /// Handles a shortcut on the page, whatever has the focus, named as in `data-spar-shortcuts`.
    package func addShortcut(
        _ shortcut: KeyboardShortcut, action: @escaping @MainActor () -> Void
    ) {
        graph.builtinShortcuts[shortcutName(shortcut, on: graph.platform)] = action
        requestFrame()
    }

    /// The layout overlay's shortcut: Control-Option-Command-L, which is Ctrl+Alt+Shift+L off
    /// Apple's platforms.
    package static let overlayShortcut = KeyboardShortcut(
        "l", modifiers: [.control, .option, .command])

    /// Asks for a frame, for a tool whose own state changed.
    package func requestToolFrame() { requestFrame() }

    /// Creates an element outside the view tree, appended to the root.
    package func createToolElement(kind: String) -> NodeID {
        graph.createOwnedElement(kind: kind)
    }

    /// Sets a property of a tool's element.
    package func setToolProperty(_ host: NodeID, key: String, value: PatchBatchBuilder.Value) {
        graph.setOwnedProperty(host, key: key, value: value)
    }

    /// Forwards an event on a tool's element.
    package func listenToTool(
        _ host: NodeID, _ event: String, action: @escaping @MainActor (EventPayload) -> Void
    ) {
        graph.listen(toOwned: host, event, action: action)
    }

    /// Removes a tool's element.
    package func removeToolElement(_ host: NodeID) {
        graph.removeOwned(host)
    }

    /// Whether the page shows the layout overlay.
    package let layoutOverlay: LayoutOverlay

    /// How many steps the graph took ordering layout work; see `ViewGraph.layoutOrderSteps`.
    package var layoutOrderSteps: Int { graph.layoutOrderSteps }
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
        history.onWarning = { [weak self] in self?.graph.warn($0) }
        history.onPush = { [weak self] fragment, index in
            self?.callRoot("pushHistory", fragment, index)
        }
        history.onReplace = { [weak self] fragment, index in
            self?.callRoot("replaceHistory", fragment, index)
        }
        graph.listenOnRoot("popstate") { event in
            guard let value = event.value else { return }
            if let index = Int(value) {
                history.go(to: index)
            } else if value.hasPrefix("#/") {
                history.navigate(toFragment: value)
            }
        }
    }

    /// Sends the app an event from the extension instance this runtime renders, as the JSON
    /// text of its value.
    package func emitEvent(_ json: String) {
        graph.builder.call(.root, method: "emitEvent", args: [.string(json)])
        requestFrame()
    }

    /// The files the app opens and saves through this runtime's page, in the browser and on a
    /// server: made on first use, when the runtime starts listening for the page's answers.
    package private(set) lazy var files: PageFiles = {
        let files = PageFiles { [weak self] method, arguments in
            guard let self else { return }
            graph.builder.call(.root, method: method, args: arguments)
            requestFrame()
        }
        graph.listenOnRoot("sparfile") { [weak files] event in
            if let text = event.value {
                files?.receive(text)
            }
        }
        return files
    }()

    /// The URLs the app opens through this runtime's page, in the browser and on a server: made
    /// on first use, when the runtime starts listening for the page's answers.
    package private(set) lazy var urls: PageURLs = {
        let urls = PageURLs { [weak self] method, arguments in
            guard let self else { return }
            graph.builder.call(.root, method: method, args: arguments)
            requestFrame()
        }
        graph.listenOnRoot("sparopen") { [weak urls] event in
            if let text = event.value {
                urls?.receive(text)
            }
        }
        madeURLs = urls
        return urls
    }()
    private var madeURLs: PageURLs?

    /// The page or session this runtime serves is gone: URL requests still waiting for it are
    /// answered as not opened.
    package func pageEnded() {
        madeURLs?.finish()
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
    ///
    /// Escape on a dialog and a key press are decided by what the last pass rendered: whether
    /// the sheet may close, and which shortcuts are on. So changes still waiting for a pass,
    /// from events that came with them, are applied first, with their `onChange` work: events
    /// usually come a frame apart, but a server's session can get several at once, such as
    /// typing then Escape, and Escape must see what the typing changed.
    public func dispatch(handler: HandlerID, event: EventPayload) {
        if Self.decidedByWhatWasRendered.contains(event.kind), graph.hasPendingUpdates {
            passCount += 1
            graph.runPass()
            flush()
        }
        graph.dispatch(handler: handler, event: event)
        flush()
    }

    /// The events whose handling reads what the last pass rendered, rather than state alone.
    private static let decidedByWhatWasRendered: Set<String> = ["cancel", "keydown", "spar-submit"]

    /// Frees the elements the page reports have finished their exit transitions.
    package func finishLeaving(_ elements: [NodeID]) {
        graph.finishLeaving(elements)
        flush()
    }

    /// Writes the whole tree again in one frame, for a page that has forgotten it, as a first mount
    /// into an empty root would, with the same ids and the text inputs hold. The string table
    /// starts again, and the frames after it carry on from this one. `@State` is unchanged, and
    /// what the user typed, which the page was never sent back, is in the frame.
    ///
    /// The page's own state that isn't in the tree is lost: focus, scroll positions, text typed
    /// into a secure field, and what an extension instance shows.
    package func remount() {
        if graph.hasPendingUpdates {
            passCount += 1
            graph.runPass()
        }
        // The root's title and overlay are written again.
        publishedTitle = nil
        publishedOverlay = false
        graph.remount()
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
        for observer in frameObservers {
            observer()
        }
        publishTitle()
        publishOverlay()
        graph.resolveShortcuts()
        graph.resolveLayout()
        graph.flushFocusCalls()
        graph.flushDropRefusals()
        let frame = graph.builder.takeFrame()
        if !frame.ops.isEmpty {
            sink(frame)
        }
        graph.runLifecycleWork()
        graph.flushPDFFailures()
    }
}

/// Where the development tools install themselves: set, in debug builds, by the hosts before
/// any runtime starts, and run for each runtime with development diagnostics.
@MainActor
package enum DevToolsHook {
    /// Installs the tools in a runtime; the flag says whether the page handles the tools'
    /// shortcuts itself, as a browser page with no Debug menu does.
    package static var install: (@MainActor (Runtime, Bool) -> Void)?
}
