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
///
/// Every headless test runs on the one main actor, so tests that Swift Testing runs in
/// parallel take turns, and a wall-clock deadline in one test counts the others' work too.
/// Group view suites under one parent suite marked `.serialized`, or wait with
/// ``settle(until:timeout:)`` and a generous timeout instead of a tight one.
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
    package private(set) var runtime: Runtime?
    private let scheduler = ManualFrameScheduler()
    private var failure: HeadlessError?
    /// Focus changes frames made, waiting to be reported to Swift.
    private var focusMoves: [(NodeID?, NodeID?)] = []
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
    ///   - location: The page's location fragment at load, as the renderer reports it in
    ///     `hello`: a deep link such as `#/[...]`, or empty.
    ///   - plugins: The plugin modules the app uses; each that can't be registered is a warning.
    public convenience init(
        diagnostics: RuntimeDiagnostics = .forThisBuild, delivery: Delivery = .immediate,
        location: String = "", plugins: [any FrameworkPlugin.Type] = []
    ) {
        self.init(
            diagnostics: diagnostics, delivery: delivery, focusedValues: nil, location: location,
            plugins: plugins)
    }

    /// Creates a host whose views publish `.focusedSceneValue`s to a store, as a desktop
    /// window's do, and which may toggle the layout overlay with the browser page's shortcut.
    package init(
        diagnostics: RuntimeDiagnostics = .forThisBuild, delivery: Delivery = .immediate,
        focusedValues: FocusedValueStore?, location: String = "", overlayShortcut: Bool = false,
        platform: RendererPlatform = .apple,
        plugins: [any FrameworkPlugin.Type] = []
    ) {
        var registry = PluginRegistry()
        var refused: [String] = []
        for plugin in plugins {
            do {
                try registry.register(plugin)
            } catch {
                refused.append(error.description)
            }
        }
        self.delivery = delivery
        // Like the browser, the headless page keeps history entries of its own.
        runtime = Runtime(
            scheduler: scheduler,
            sink: { [weak self] frame in self?.receive(frame) },
            diagnostics: diagnostics,
            focusedValues: focusedValues,
            history: nil, mirrorsHistory: true, layoutOverlay: nil,
            overlayShortcut: overlayShortcut, platform: platform, plugins: registry,
            onRender: { [weak self] record in self?.renders.append(record) },
            onWarning: { [weak self] warning in self?.warnings.append(warning) })
        runtime?.navigationHistory.initialFragment = location
        warnings += refused
        tree.location = location
    }

    /// Whether the page shows the layout overlay.
    package var layoutOverlay: LayoutOverlay? { runtime?.layoutOverlay }

    /// How many steps ordering layout work has taken so far.
    package var layoutOrderSteps: Int { runtime?.layoutOrderSteps ?? 0 }

    /// The navigation history of the page.
    public var navigationHistory: NavigationHistory? { runtime?.navigationHistory }

    /// Goes back one page history entry, as the browser's back button does.
    public func browserBack() throws(HeadlessError) {
        try moveInPageHistory(by: -1)
    }

    /// Goes forward one page history entry, as the browser's forward button does.
    public func browserForward() throws(HeadlessError) {
        try moveInPageHistory(by: 1)
    }

    /// Makes a new page history entry at a URL fragment, as typing in the address bar or
    /// following a link to the same page does: the browser's entry carries no index of Swift's.
    public func browserNavigate(toFragment fragment: String) throws(HeadlessError) {
        guard let handler = tree.root.listeners["popstate"] else { return }
        tree.addForeignPageEntry(fragment: fragment)
        dispatch(handler: handler, event: EventPayload(kind: "popstate", value: fragment))
        try check()
    }

    private func moveInPageHistory(by delta: Int) throws(HeadlessError) {
        guard let index = tree.movePageHistory(by: delta),
            let handler = tree.root.listeners["popstate"]
        else { return }
        dispatch(handler: handler, event: EventPayload(kind: "popstate", value: "\(index)"))
        try check()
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

    /// Settles, then keeps settling until a condition holds, for work that finishes after a
    /// delay, such as a task that sleeps before it changes state.
    ///
    /// The condition is checked after each settle, and between checks the host sleeps for a few
    /// milliseconds so that the main actor stays free for the work being waited on; it takes
    /// the host, so it can use the queries, as in
    /// `host.settle(until: { $0.find(text: "Ready") != nil }, timeout: .seconds(10))`.
    /// Every test shares the main actor, so give the timeout room for other tests' work; see
    /// ``HeadlessHost``.
    ///
    /// - Parameters:
    ///   - condition: Whether the tree is as the test needs.
    ///   - timeout: How long to wait for the condition before giving up.
    /// - Throws: ``HeadlessError/conditionNotMet(timeout:)`` when the timeout passes first, or
    ///   whatever ``settle()`` throws.
    public func settle(
        until condition: @MainActor (HeadlessHost) -> Bool, timeout: Duration
    ) async throws(HeadlessError) {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            try await settle()
            if condition(self) { return }
            guard clock.now < deadline, !Task.isCancelled else {
                throw .conditionNotMet(timeout: timeout)
            }
            do {
                try await Task.sleep(for: .milliseconds(5))
            } catch {
                throw .conditionNotMet(timeout: timeout)
            }
        }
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
            throw node == nil ? .noNode : .unknownNode(node?.id ?? .null, op: -1)
        }
        let seq = tree.recordInput(value, of: node.id)
        try send(EventPayload(kind: "input", value: value, seq: seq), to: node)
    }

    /// Moves keyboard focus to a node, as the user tabbing or clicking would: the old element
    /// gets `blur` and the new one `focus`.
    public func focus(_ node: HeadlessNode?) throws(HeadlessError) {
        guard let node, tree.nodes[node.id] != nil else {
            throw node == nil ? .noNode : .unknownNode(node?.id ?? .null, op: -1)
        }
        let previous = tree.focused
        tree.focused = node.id
        try deliverFocusChange(from: previous, to: node.id)
    }

    /// Presses a key combination, as the renderer handles one: the app hears it only if it's
    /// in the root's shortcut list, and not while a focused text field needs the key itself.
    ///
    /// - Parameters:
    ///   - key: The DOM `key` value, such as `"s"` or `"Enter"`.
    ///   - modifiers: The held modifiers: `"alt"`, `"ctrl"`, `"meta"`, `"shift"`.
    /// - Returns: Whether the app heard it.
    @discardableResult
    public func press(_ key: String, modifiers: [String] = []) throws(HeadlessError) -> Bool {
        let order = ["alt", "ctrl", "meta", "shift"]
        let mods = order.filter { modifiers.contains($0) }
        let listed: [String] =
            if case .string(let names)? = tree.root.attributes["data-spar-shortcuts"] {
                names.split(separator: " ").map(String.init)
            } else {
                []
            }
        guard listed.contains(shortcutName(key: key, mods: mods)) else { return false }
        if let focused = tree.focused, let kind = tree.nodes[focused]?.kind,
            kind == "input" || kind == "textarea"
        {
            let commandish = mods.contains("meta") || mods.contains("ctrl") || mods.contains("alt")
            let editing =
                (mods.contains("meta") || mods.contains("ctrl"))
                && ["a", "c", "v", "x", "z", "y"].contains(key.lowercased())
            if !commandish || editing {
                return false
            }
        }
        guard let handler = tree.root.listeners["keydown"] else { return false }
        dispatch(handler: handler, event: EventPayload(kind: "keydown", key: key, mods: mods))
        try deliverPendingFocus()
        try check()
        return true
    }

    /// The topmost open modal dialog, if any.
    public var topDialog: HeadlessNode? {
        tree.openDialogs.last.flatMap { tree.nodes[$0.dialog] }
    }

    /// Presses Escape as the renderer handles it: the topmost open dialog gets a `cancel` event,
    /// and only Swift decides whether it closes.
    ///
    /// - Returns: Whether a dialog got the event.
    @discardableResult
    public func pressEscape() throws(HeadlessError) -> Bool {
        guard let dialog = topDialog else { return false }
        try send(EventPayload(kind: "cancel"), to: dialog)
        return true
    }

    /// The topmost open popover, if any.
    public var topPopover: HeadlessNode? {
        tree.openPopovers.last.flatMap { tree.nodes[$0.popover] }
    }

    /// Light-dismisses the topmost open popover as the page does, on a click outside it or
    /// Escape: the page closes it, gives the focus back, and sends the popover's `spar-dismiss`.
    ///
    /// - Returns: Whether a popover was open.
    @discardableResult
    public func dismissPopover() throws(HeadlessError) -> Bool {
        guard let popover = topPopover else { return false }
        tree.hidePopover(popover.id)
        try send(EventPayload(kind: "spar-dismiss"), to: popover)
        return true
    }

    /// Sends an event to a node, bubbling up to the nearest ancestor that listens for it, as
    /// DOM events do; clicking a button's label clicks the button.
    public func send(_ event: EventPayload, to node: HeadlessNode?) throws(HeadlessError) {
        guard let node, tree.nodes[node.id] != nil else {
            throw node == nil ? .noNode : .unknownNode(node?.id ?? .null, op: -1)
        }
        var target = tree.nodes[node.id]
        while let current = target, current.listeners[event.kind] == nil {
            target = tree.nodes[current.parent]
        }
        guard let handler = target?.listeners[event.kind] else { return }
        if event.kind == "click" {
            tree.lastClicked = target?.id
        }
        if event.kind == "spar-drop" || event.kind == "spar-dragend" {
            // The page clears its refusals when the drag ends.
            tree.dropRefusals = [:]
        }
        switch delivery {
        case .immediate:
            dispatch(handler: handler, event: event)
            try check()
        case .manual:
            eventsInFlight.append((handler, event))
        }
    }

    /// Reports new content-box sizes for watched elements, as the renderer's `sizes` message
    /// does: all of them in one turn, so Swift applies them in one update pass. Elements that
    /// aren't watched are skipped, as the renderer skips them.
    public func reportSizes(_ sizes: [(node: HeadlessNode?, size: Size)]) throws(HeadlessError) {
        var reported = false
        for (node, size) in sizes {
            guard let node, let handler = tree.nodes[node.id]?.listeners["resize"] else { continue }
            runtime?.dispatch(handler: handler, event: EventPayload(kind: "resize", size: size))
            reported = true
        }
        guard reported else { return }
        scheduler.runPendingFrames()
        try check()
    }

    /// Reports every element that is leaving as having finished its exit transition, as the
    /// renderer's `left` message does, so Swift frees them.
    public func finishLeaving() throws(HeadlessError) {
        let elements = tree.leaving
        guard !elements.isEmpty else { return }
        runtime?.finishLeaving(elements)
        scheduler.runPendingFrames()
        try check()
    }

    /// The elements Swift watches for size changes, in document order.
    public var watchedForSize: [HeadlessNode] {
        findAll { $0.listeners["resize"] != nil }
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

    /// Tells Swift about a focus change: `blur` to the old element and `focus` to the new, for
    /// whichever listens.
    private func deliverFocusChange(from previous: NodeID?, to next: NodeID?) throws(HeadlessError)
    {
        guard previous != next else { return }
        // A browser fires both in the same task, so they share one update pass.
        if let previous, let handler = tree.nodes[previous]?.listeners["blur"] {
            runtime?.dispatch(handler: handler, event: EventPayload(kind: "blur"))
        }
        if let next, let handler = tree.nodes[next]?.listeners["focus"] {
            runtime?.dispatch(handler: handler, event: EventPayload(kind: "focus"))
        }
        scheduler.runPendingFrames()
        try deliverPendingFocus()
        try check()
    }

    /// The focus a frame moved with `call focus` or `call blur`, reported back to Swift as a
    /// browser would, once the frame is applied rather than in the middle of it.
    private func deliverPendingFocus() throws(HeadlessError) {
        while let (previous, next) = focusMoves.first {
            focusMoves.removeFirst()
            try deliverFocusChange(from: previous, to: next)
        }
    }

    private func dispatch(handler: HandlerID, event: EventPayload) {
        runtime?.dispatch(handler: handler, event: event)
        // The event's turn is over; the frame that follows applies what it changed. Events
        // delivered together get no frame between them.
        if !isDeliveringTogether {
            scheduler.runPendingFrames()
        }
    }

    private var isDeliveringTogether = false

    /// Delivers the events `body` sends one after another, with no frame between them, as a
    /// server's session gets them when they arrive in one read; then runs the frames they asked
    /// for.
    public func deliverTogether(_ body: () throws -> Void) throws {
        isDeliveringTogether = true
        defer { isDeliveringTogether = false }
        try body()
        isDeliveringTogether = false
        try flushUpdates()
    }

    // MARK: Frames

    /// The frames a remount sends, while one is under way.
    private var remounted: [PatchFrame]?

    /// Has the runtime write its whole tree again into a page that has forgotten it, as a window
    /// that comes back from a suspension gets it: the host's tree becomes a new one, built from
    /// the frames the remount sends alone, and the runtime's later frames carry on from it.
    /// Returns the tree the host had before.
    package func remount() throws(HeadlessError) -> HeadlessTree {
        let before = tree
        remounted = []
        runtime?.remount()
        let sent = remounted ?? []
        remounted = nil
        tree = HeadlessTree()
        for frame in sent {
            apply(frame)
        }
        try check()
        return before
    }

    private func receive(_ frame: PatchFrame) {
        if remounted != nil {
            remounted?.append(frame)
            frames.append(frame)
            return
        }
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
        let focusedBefore = tree.focused
        do {
            try tree.apply(bytes)
        } catch {
            failure = error
        }
        if tree.focused != focusedBefore {
            focusMoves.append((focusedBefore, tree.focused))
        }
    }

    private func check() throws(HeadlessError) {
        if let failure {
            self.failure = nil
            throw failure
        }
        if !focusMoves.isEmpty {
            try deliverPendingFocus()
        }
    }
}
