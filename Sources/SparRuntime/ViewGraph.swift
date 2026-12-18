import Observation
import SparCore
import SparProtocol

// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// The persistent graph of mounted views, and the reconciler that keeps it and the renderer's
/// tree in step with new view values.
///
/// Nodes live in an arena and refer to each other by index. Every view value in the tree has a
/// node; only primitives own an element. The others are fragments: their elements are the
/// elements of their descendants, inserted into the nearest element above them.
///
/// While a node is evaluated, the graph records what it reads: state, environment values and
/// observable properties. A change marks the readers dirty, and the next update pass re-renders
/// only those, parents first.
@MainActor
final class ViewGraph: DependencyReader {
    struct NodeIndex: Hashable {
        let raw: Int
    }

    /// A reference to a node that outlives it safely: a slot reused for another node has a new
    /// generation, so the reference no longer matches.
    struct NodeRef: Hashable, Sendable {
        let index: Int
        let generation: UInt32
    }

    struct Element {
        var host: NodeID
        var description: ElementDescription
        var textNode: NodeID?
        var handlers: [String: HandlerID] = [:]
        var actions: [String: EventAction] = [:]
        /// The handlers built-in modifiers above the element add, by event, closest first.
        var modifierActions: [String: [EventAction]] = [:]
        /// The last `seq` the renderer reported for this input.
        var inputSeq: UInt64 = 0
        /// Whether the page last said this element has focus.
        var isFocused = false
        var shortcut: KeyboardShortcut?
        var layout: LayoutRule
        /// The axes along which the element is flexible, as last sent.
        var fill: Fill = []
        /// The classes a grid gives a cell by the column it is in, as last sent.
        var placement: [String] = []
        /// The track styles of a grid, as last sent.
        var tracks: [String: PatchBatchBuilder.Value] = [:]

        /// The classes as sent: the description's, then the flexibility and placement classes.
        var wireClasses: String {
            (description.classes + fill.classes + placement).joined(separator: " ")
        }
    }

    enum Kind {
        case element(Element)
        case composite
        case tuple
        case conditional(isTrue: Bool)
        case optional
        case forEach(ids: [AnyHashable])
        case modifier
        /// An environment override; `nil` while a conditional override is off.
        case environment((any EnvironmentWriting)?)
        /// A conditional custom modifier. Its child is the modifier's body while active and the
        /// content while not; `content` is the content's node, wherever it is.
        case conditionalModifier(isActive: Bool, content: NodeRef?)
        case modifierContent
        /// `.id(_:)`, with the identity as last rendered.
        case identified(AnyHashable)
        /// A `ScrollViewReader`, which has no element of its own.
        case scrollReader
        /// `.onAppear`, `.onDisappear` or `.task`; the node keeps the modifier and its task.
        case lifecycle
        /// `.focusedSceneValue`: publishes to the window's focused values while mounted.
        case focusedValue
        /// `.animation(_:value:)`, with the value as last rendered.
        case animation(value: Any)
        case empty
    }

    /// The content of a custom modifier, for the placeholder in its body.
    struct ModifierContent {
        var view: any View
        /// The conditional modifier the content belongs to, whose existing content node the
        /// placeholder takes over when the modifier turns on.
        var owner: NodeRef?
    }

    /// What a subtree is rendered into.
    struct Context {
        /// The element the subtree's top-level elements belong to.
        var hostParent: NodeID
        /// Classes from built-in modifiers, for the next elements down.
        var classes: [String] = []
        /// Styles from built-in modifiers, for the next elements down.
        var styles: [String: PatchBatchBuilder.Value] = [:]
        /// Attributes from built-in modifiers, for the next elements down.
        var attributes: [String: PatchBatchBuilder.Value] = [:]
        /// Event handlers from built-in modifiers, for the next element down, by event, the
        /// closest modifier first. They go where the attributes go.
        var actions: [String: [EventAction]] = [:]
        /// Whether a ``DisabledModifier`` above turned controls off.
        var isDisabled = false
        /// The toggle and progress styles that change an element's structure.
        var controlStyles = ControlStyles()
        /// The submit actions of the modifiers above, the nearest first, for every text field
        /// below.
        var submit: [SubmitAction] = []
        /// The focus binding for the first focusable control down.
        var focus: Binding<Bool>?
        /// The keyboard shortcut for the first button down.
        var shortcut: KeyboardShortcut?
        /// The content of each custom modifier being rendered, innermost last.
        var modifierContents: [ModifierContent] = []
        /// The `data-spar-transition` for the next element down, from `.transition`.
        var transition: String?
        /// The axes along which the subtree is offered no bound, inside a scroll view's content,
        /// so a view there is not flexible along them.
        var unbounded: Fill = []
        /// The `scrollPosition(id:anchor:)` of the scroll view the subtree is inside, whose
        /// targets it holds.
        var scrollPosition: ScrollPositionScope?
        /// A `scrollPosition(id:anchor:)` waiting for the scroll view it modifies, which makes it
        /// the `scrollPosition` of the content.
        var pendingScrollPosition: ScrollPositionScope?

        /// The context for a view with this id, which is a target of the scroll view's
        /// `scrollPosition(id:anchor:)` when the id is of its type. Where two ids reach one
        /// element, the one further out marks it.
        @MainActor func markingScrollTarget(_ identity: AnyHashable) -> Context {
            guard let scope = scrollPosition, let key = scope.key(for: identity),
                attributes[scrollTargetAttribute] == nil
            else { return self }
            var marked = self
            marked.attributes[scrollTargetAttribute] = .string(key)
            return marked
        }

        /// Passes a built-in modifier's effect down. Where two modifiers set the same style or
        /// attribute, the one further out wins; for a tint, the one closer to the content.
        mutating func add(_ effect: ModifierEffect, includingAttributes: Bool = true) {
            // A tint closer to the content wins over one further out, whatever the order of the
            // two classes in the stylesheet.
            if effect.classes.contains(where: { $0.hasPrefix("spar-tint-") }) {
                classes.removeAll { $0.hasPrefix("spar-tint-") }
            }
            // A size closer to the content wins, as a tint does.
            if effect.classes.contains(where: { $0.hasPrefix("spar-control-size-") }) {
                classes.removeAll { $0.hasPrefix("spar-control-size-") }
            }
            classes += effect.classes
            controlStyles.apply(effect.controlStyles)
            styles.merge(effect.styles) { outer, _ in outer }
            if includingAttributes {
                // Every tap's count is listed, so each hears its own.
                if case .string(let inner)? = effect.attributes[tapAttribute],
                    case .string(let outer)? = attributes[tapAttribute],
                    !outer.split(separator: " ").contains(Substring(inner))
                {
                    attributes[tapAttribute] = .string("\(outer) \(inner)")
                }
                attributes.merge(effect.attributes) { outer, _ in outer }
                // Every modifier's handler runs, so none replaces another; a modifier further
                // in is added later and goes first.
                for (event, action) in effect.actions {
                    actions[event, default: []].insert(action, at: 0)
                }
            }
        }
    }

    struct Node {
        var view: any View
        var kind: Kind
        var children: [NodeIndex] = []
        var parent: NodeIndex?
        var depth: Int
        /// The context of the last render, for re-rendering this node on its own.
        var context: Context
        /// The long-lived boxes of the view's (or custom modifier's) `@State` properties.
        var stateBoxes: [AnyObject] = []
        /// What the last render read, so it can be forgotten before the next.
        var readStates: Set<ObjectIdentifier> = []
        var readKeys: Set<AnyKeyPath> = []
        /// Consecutive updates in which a `ForEach` replaced every item.
        var churnStreak = 0
        /// Whether this node was already reported for unstable identity.
        var warnedUnstableIdentity = false
        /// For a lifecycle node: the modifier as last rendered, and its running task.
        var lifecycle: LifecycleModifier?
        var runningTask: Task<Void, Never>?
        /// For a lifecycle node: whether it is on a screen of a navigation stack that isn't the
        /// top one, so it hasn't appeared, or has disappeared after a screen covered it.
        var isSuspended = false
        /// For a lifecycle node: whether it has appeared at least once.
        var hasAppeared = false
        /// For a built-in modifier that sets attributes: whether its content renders more than
        /// one element, so the attributes are left off.
        var attributesRejected = false
        /// For a `scrollPosition(id:anchor:)` modifier: what the page and the binding agree on.
        var scrollScope: ScrollPositionScope?
    }

    /// How the runtime classifies one view value.
    private enum Shape {
        case element(ElementRendering)
        case composite
        case tuple([any View])
        case conditional(isTrue: Bool, any View)
        case optional((any View)?)
        case forEach([(id: AnyHashable, view: any View)])
        case builtinModifier(
            content: any View, effect: ModifierEffect, disables: Bool = false,
            focus: Binding<Bool>? = nil, shortcut: KeyboardShortcut? = nil,
            submit: SubmitAction? = nil)
        case environmentModifier(content: any View, writer: (any EnvironmentWriting)?)
        case lifecycle(content: any View, modifier: LifecycleModifier)
        case focusedValue(content: any View, modifier: FocusedSceneValueModifier)
        case customModifier(content: any View, modifier: any ViewModifier)
        case conditionalModifier(content: any View, modifier: any ViewModifier, isActive: Bool)
        case modifierContent
        case identified(content: any View, identity: AnyHashable)
        case scrollReader(content: any View)
        /// A `scrollPosition(id:anchor:)`, with the id its binding holds, read while tracking.
        case scrollPosition(
            content: any View, modifier: any ScrollPositionProtocol, current: AnyHashable?)
        case animationModifier(content: any View, animation: Animation?, value: Any)
        case transitionModifier(content: any View, transition: String)
        case empty
    }

    /// An animated segment of the frame: the element whose subtree animates, and how.
    private struct Segment: Equatable {
        var scope: NodeID
        var animation: Animation
    }

    /// Where a removed node stood, so it can come back there: its parent, and its branch, its
    /// `ForEach` id, or its place as an only child.
    private struct Slot: Hashable {
        var parent: NodeRef
        var key: AnyHashable
    }

    /// A node playing its exit transition: out of the tree, but not yet freed.
    private struct Leaving {
        var node: NodeIndex
        var slot: Slot?
        /// Its elements the page hasn't yet reported left.
        var waiting: Set<NodeID>
    }

    /// The animated segment the ops being emitted belong to, or `nil` outside one.
    private var segment: Segment?
    /// The animation each node was invalidated with by ``withAnimation(_:_:)``.
    private var animatedInvalidations: [NodeRef: Animation] = [:]
    /// The nodes playing exit transitions, by their element ids.
    private var leaving: [NodeID: NodeRef] = [:]
    /// Each leaving node's record, by node.
    private var leavingNodes: [NodeRef: Leaving] = [:]

    private(set) var nodes: [Node?] = []
    private var generations: [UInt32] = []
    private var freeSlots: [Int] = []
    private(set) var root: NodeIndex?
    private var nextNodeID: UInt64 = 2
    private var nextHandlerID: UInt64 = 1
    private var handlers: [HandlerID: (node: NodeIndex, event: String)] = [:]
    /// The node of each element.
    private var hostIndex: [NodeID: NodeIndex] = [:]
    /// Elements whose flexibility may have changed since the last frame.
    private var layoutDirty: Set<NodeID> = []

    private var stateReaders: [ObjectIdentifier: Set<NodeRef>] = [:]
    private var keyReaders: [AnyKeyPath: Set<NodeRef>] = [:]
    /// Nodes to re-render in the current or next pass.
    private var dirty: Set<NodeRef> = []
    /// Nodes invalidated while a body was running, for the pass after this one.
    private var deferred: Set<NodeRef> = []
    /// The node being evaluated, which reads are recorded against.
    private var current: NodeIndex?
    private var isRunningPass = false
    /// Content nodes taken out of the tree while their conditional modifier turns on, waiting
    /// for the placeholder in its body.
    private var detached: [NodeRef: NodeIndex] = [:]
    /// Content nodes a placeholder took over, to update once the body is in place.
    private var adoptions: [NodeRef: (node: NodeIndex, view: any View, context: Context)] = [:]

    /// Lifecycle work for after the next frame is sent, in order.
    private enum LifecycleWork {
        /// A lifecycle node was mounted: run its appear action or start its task.
        case appear(NodeRef)
        /// A task's id changed: start it again.
        case restart(NodeRef)
        /// An `.onChange` value changed: run its action.
        case changed(NodeRef)
        /// A lifecycle node was removed: its disappear action.
        case disappear(@MainActor () -> Void)
    }

    private var lifecycleWork: [LifecycleWork] = []

    /// Whether a button's shortcut was added, removed or changed since the last frame.
    private var shortcutsChanged = false
    /// The shortcuts last written to the root's `data-spar-shortcuts`.
    private var publishedShortcuts = ""
    /// The handler of the root's `keydown` listener, while any shortcut exists.
    private var rootKeyHandler: HandlerID?
    /// The handlers of each runtime-owned element's listeners.
    private var ownedHandlers: [NodeID: [HandlerID]] = [:]
    /// The runtime-owned elements, in the order they were made, with their properties and the
    /// events they listen for, so a page given the tree again gets them back.
    private var ownedElements: [(host: NodeID, kind: String)] = []
    private var ownedProperties: [NodeID: [String: PatchBatchBuilder.Value]] = [:]
    private var ownedListens: [NodeID: [(event: String, handler: HandlerID)]] = [:]
    /// The events the root listens for besides keys, such as `popstate`.
    private var rootListens: [(event: String, handler: HandlerID)] = []
    /// Other listeners on the root, such as `popstate`, by handler.
    private var rootHandlers: [HandlerID: @MainActor (EventPayload) -> Void] = [:]
    /// `focus` and `blur` calls, sent at the end of the frame, once every element they name is
    /// in the page.
    private var focusCalls: [(host: NodeID, method: String)] = []
    /// The failures of PDF viewers' documents to tell their apps about, after the pass.
    private var pdfFailures:
        [(onFailure: @MainActor (PDFViewerError) -> Void, error: PDFViewerError)] = []
    /// `scrollTo` requests from a `ScrollViewProxy`, resolved when the frame is flushed so a
    /// target mounted in the same pass exists.
    private var pendingScrolls: [(reader: NodeRef, id: AnyHashable, anchor: ScrollAnchor)] = []
    /// The ids that setting a `scrollPosition(id:anchor:)` binding asked to scroll to, by the
    /// modifier's node, resolved with the `scrollTo` requests.
    private var pendingPositionScrolls: [(modifier: NodeRef, id: AnyHashable)] = []
    /// The ids `scrollTo` already reported as not found.
    private var warnedScrollIDs: Set<AnyHashable> = []
    /// The plugins the app registered, whose elements the graph may render.
    var plugins = PluginRegistry()
    /// Plugin kinds already warned about, so each is reported once.
    private var warnedPluginKinds: Set<String> = []
    /// The renderings' warnings already reported.
    private var warnedRenderings: Set<String> = []
    /// Shortcuts the runtime handles itself, by name, such as the layout overlay's; they work
    /// whatever is on the page.
    var builtinShortcuts: [String: @MainActor () -> Void] = [:] {
        didSet { shortcutsChanged = true }
    }
    /// Dialogs mounted this frame, to open with `showModal` before any focus call, since opening
    /// a dialog moves the focus into it.
    private var openingDialogs: [NodeID] = []
    /// The open dialogs, oldest first; the last is the topmost.
    private var openDialogs: [NodeIndex] = []
    /// Popovers mounted this frame, to open with `showPopover` before any focus call, since
    /// opening a popover moves the focus into it.
    private var openingPopovers: [NodeID] = []
    /// The mounted popovers, each open in the page's top layer until the user dismisses it.
    private var openPopovers: [NodeIndex] = []

    /// The number of the current update pass: each pass, and each new root, starts another.
    private(set) var pass = 0
    /// Whether each node's renders are counted, for the graph inspector.
    var tracksRenders = false
    /// How often each node has rendered in an update, while ``tracksRenders`` is on.
    struct RenderStats {
        var count = 0
        var lastPass = 0
        var reasons: [RenderReason] = []
    }
    private var renderStats: [NodeRef: RenderStats] = [:]
    /// The view or modifier type that owns each `@State` box, for the inspector.
    private var stateOwners: [ObjectIdentifier: String] = [:]

    /// The platform the page runs on, which decides what a shortcut's `.command` means.
    var platform: RendererPlatform = .apple

    /// The time zone the page reported, which views read as `\.timeZone`; `nil` until it has
    /// said, when they see the key's default.
    private(set) var viewerTimeZone: TimeZone?

    /// Takes a new time zone from the page, and re-renders the views that read `\.timeZone`.
    func setViewerTimeZone(_ zone: TimeZone) {
        guard zone != viewerTimeZone else { return }
        viewerTimeZone = zone
        let keyPath: AnyKeyPath = \EnvironmentValues.timeZone
        for reader in keyReaders[keyPath] ?? [] {
            invalidate(reader)
            note(.environment(EnvironmentValues.name(of: keyPath)), for: reader)
        }
    }

    var builder = PatchBatchBuilder()
    let warn: @MainActor (String) -> Void
    /// The window's drag in progress, which `.draggable` and `.dropDestination` report to.
    let drags: DragSession
    /// The views the pointer is over, which `.onHover` reports to.
    let hovers = HoverSession()
    let diagnostics: RuntimeDiagnostics
    /// Where `.focusedSceneValue` publishes, for the host's menus; `nil` where there are none.
    let focusedValues: FocusedValueStore?
    /// Receives a record of each body that runs in an update; reasons are only collected while
    /// it is set.
    var onRender: (@MainActor (RenderRecord) -> Void)?
    /// Why each dirty node was invalidated, while ``onRender`` is set.
    private var renderReasons: [NodeRef: [RenderReason]] = [:]
    /// The property name of each `@State` box, for render records.
    private var stateNames: [ObjectIdentifier: String] = [:]
    /// Asks for an update pass; set by the runtime.
    var requestPass: @MainActor () -> Void = {}

    init(
        diagnostics: RuntimeDiagnostics, focusedValues: FocusedValueStore? = nil,
        warn: @escaping @MainActor (String) -> Void
    ) {
        self.diagnostics = diagnostics
        self.focusedValues = focusedValues
        self.warn = warn
        self.drags = DragSession(diagnostics: diagnostics, warn: warn)
    }

    var hasPendingUpdates: Bool { !dirty.isEmpty || !deferred.isEmpty }

    // MARK: Entry points

    func setRoot(_ view: any View) {
        pass += 1
        let context = Context(hostParent: .root)
        if let root, let node = nodes[root.raw] {
            if type(of: node.view) == type(of: view) {
                update(root, with: view, in: context)
                return
            }
            unmount(root, removingHosts: true)
        }
        root = mount(view, parent: nil, in: context, before: .null)
    }

    func dispatch(handler: HandlerID, event: EventPayload) {
        if handler == rootKeyHandler {
            runShortcut(event)
            return
        }
        if let action = rootHandlers[handler] {
            action(event)
            return
        }
        guard let target = handlers[handler], var node = nodes[target.node.raw],
            case .element(var element) = node.kind,
            element.actions[target.event] != nil || element.modifierActions[target.event] != nil
        else {
            // The page sends a drag's end right after its drop, and the move the drop made may
            // have removed the source; the drop has already ended the drag in Swift.
            if event.kind != "spar-dragend" {
                warn("event \(event.kind) for handler \(handler.rawValue), which no longer exists")
            }
            return
        }
        // The page doesn't send events for disabled controls; this guards against one that
        // was disabled after the event was sent.
        if element.description.attributes["disabled"] == .bool(true) {
            return
        }
        if event.kind == "focus" || event.kind == "blur" {
            element.isFocused = event.kind == "focus"
            element.description.wantsFocus = element.isFocused
            node.kind = .element(element)
            nodes[target.node.raw] = node
        }
        if event.kind == "input" {
            // The renderer already shows this value; record it so the next render doesn't echo
            // it back.
            element.inputSeq = event.seq ?? element.inputSeq
            if element.description.isSecret {
                // The page keeps what the user typed; only an empty value is ever sent back.
                let typed = event.value ?? ""
                element.description.inputValue = typed.isEmpty ? "" : nil
                element.description.secretDigest = typed.isEmpty ? nil : typed.hashValue
            } else {
                element.description.inputValue = event.value ?? element.description.inputValue
            }
            node.kind = .element(element)
            nodes[target.node.raw] = node
        }
        // The element's own handler first, then those its modifiers added, closest first.
        element.actions[target.event]?(event)
        for action in element.modifierActions[target.event] ?? [] {
            action(event)
        }
        if event.kind == "input", element.description.correctsEdits,
            let ref = ref(to: target.node)
        {
            invalidate(ref)
        }
    }

    /// Re-renders every dirty node, parents first. Nodes invalidated by a body during the pass
    /// wait for the next one, so a body that writes state can't loop forever.
    func runPass() {
        pass += 1
        isRunningPass = true
        dirty.formUnion(deferred)
        deferred = []
        while let next = dirty.min(by: { depth(of: $0) < depth(of: $1) }) {
            dirty.remove(next)
            guard let index = resolve(next), let node = nodes[index.raw] else { continue }
            // A leaving node is frozen as it was; if it comes back, it's rendered again then.
            guard !isLeaving(index) else {
                animatedInvalidations[next] = nil
                continue
            }
            update(index, with: node.view, in: node.context, forced: true)
        }
        isRunningPass = false
        if !deferred.isEmpty {
            requestPass()
        }
    }

    // MARK: Dependencies

    func didRead(_ source: AnyObject) {
        guard let current, let ref = ref(to: current) else { return }
        let id = ObjectIdentifier(source)
        stateReaders[id, default: []].insert(ref)
        nodes[current.raw]?.readStates.insert(id)
    }

    func didReadEnvironment(_ keyPath: AnyKeyPath) {
        guard let current, let ref = ref(to: current) else { return }
        keyReaders[keyPath, default: []].insert(ref)
        nodes[current.raw]?.readKeys.insert(keyPath)
    }

    private func stateDidChange(_ source: ObjectIdentifier) {
        if current != nil {
            warn("state changed while a body was being evaluated; updating again next frame")
        }
        let animation = Transaction.animation
        for reader in stateReaders[source] ?? [] {
            invalidate(reader, animation: animation)
            note(.state(stateNames[source] ?? "value"), for: reader)
        }
    }

    /// Records why a node was invalidated, for render records.
    private func note(_ reason: RenderReason, for ref: NodeRef) {
        guard onRender != nil || tracksRenders, resolve(ref) != nil else { return }
        if renderReasons[ref]?.contains(reason) != true {
            renderReasons[ref, default: []].append(reason)
        }
    }

    /// Reports a body about to run in an update, and counts it while renders are tracked.
    private func report(_ subject: Any, _ reasons: [RenderReason], _ ref: NodeRef) {
        if tracksRenders {
            var stats = renderStats[ref] ?? RenderStats()
            stats.count += 1
            stats.lastPass = pass
            stats.reasons = reasons
            renderStats[ref] = stats
        }
        guard let onRender else { return }
        var record = RenderRecord(view: "\(type(of: subject))", reasons: reasons, pass: pass)
        record.node = "\(ref.index).\(ref.generation)"
        onRender(record)
    }

    /// Marks a node dirty and asks for a pass if one isn't coming. A node invalidated inside
    /// ``withAnimation(_:_:)`` re-renders in its animation.
    func invalidate(_ ref: NodeRef, animation: Animation? = nil) {
        guard resolve(ref) != nil else { return }
        if let animation {
            animatedInvalidations[ref] = animation
        }
        let needsPass = !hasPendingUpdates && !isRunningPass
        if current != nil {
            deferred.insert(ref)
        } else {
            dirty.insert(ref)
        }
        if needsPass {
            requestPass()
        }
    }

    private func forgetDependencies(of index: NodeIndex) {
        guard let node = nodes[index.raw], let ref = ref(to: index) else { return }
        for id in node.readStates {
            stateReaders[id]?.remove(ref)
            if stateReaders[id]?.isEmpty == true {
                stateReaders[id] = nil
            }
        }
        for keyPath in node.readKeys {
            keyReaders[keyPath]?.remove(ref)
            if keyReaders[keyPath]?.isEmpty == true {
                keyReaders[keyPath] = nil
            }
        }
        nodes[index.raw]?.readStates = []
        nodes[index.raw]?.readKeys = []
    }

    /// Runs `work` with reads recorded against `index`, including observable properties.
    private func tracking<Result>(_ index: NodeIndex, _ work: () -> Result) -> Result {
        guard let ref = ref(to: index) else { return work() }
        let previousNode = current
        let previousReader = Tracking.reader
        current = index
        Tracking.reader = self
        defer {
            current = previousNode
            Tracking.reader = previousReader
        }
        return withObservationTracking(work) { [weak self] in
            // Called synchronously by the write, so the write's animation is still current.
            let animation = Transaction.animation
            // Observation may call this on any thread; the graph lives on the main actor.
            Task { @MainActor in
                self?.invalidate(ref, animation: animation)
                self?.note(.observable, for: ref)
            }
        }
    }

    /// Links a view's (or custom modifier's) `@State` to the node's long-lived boxes, adopting
    /// the boxes on the first render, and gives its `@Environment` properties their values.
    private func prepare(_ subject: Any, for index: NodeIndex) {
        var position = 0
        var environment: EnvironmentValues?
        for child in Mirror(reflecting: subject).children {
            if let state = child.value as? any StateProperty {
                if let boxes = nodes[index.raw]?.stateBoxes, position < boxes.count {
                    state.link(to: boxes[position])
                } else {
                    adopt(state.erasedBox, for: index)
                    stateOwners[ObjectIdentifier(state.erasedBox)] = typeName(of: subject)
                    let name = child.label.map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 }
                    stateNames[ObjectIdentifier(state.erasedBox)] = name
                }
                position += 1
            } else if let property = child.value as? any EnvironmentProperty {
                if environment == nil {
                    environment = self.environment(for: index)
                }
                property.inject(environment ?? EnvironmentValues())
            }
        }
    }

    private func adopt(_ box: AnyObject, for index: NodeIndex) {
        nodes[index.raw]?.stateBoxes.append(box)
        let id = ObjectIdentifier(box)
        (box as? any PersistentStateBox)?.onWrite = { [weak self] in self?.stateDidChange(id) }
    }

    /// The environment a node sees: the defaults with every override above it applied.
    private func environment(for index: NodeIndex) -> EnvironmentValues {
        var writers: [any EnvironmentWriting] = []
        var current = nodes[index.raw]?.parent
        while let ancestor = current, let node = nodes[ancestor.raw] {
            if case .environment(let writer?) = node.kind {
                writers.append(writer)
            }
            current = node.parent
        }
        var values = EnvironmentValues()
        if let viewerTimeZone {
            values.timeZone = viewerTimeZone
        }
        for writer in writers.reversed() {
            writer.apply(to: &values)
        }
        return values
    }

    private func evaluateBody(of view: any View, at index: NodeIndex) -> any View {
        prepare(view, for: index)
        return tracking(index) { view.erasedBody }
    }

    private func evaluateBody(of modifier: any ViewModifier, at index: NodeIndex) -> any View {
        prepare(modifier, for: index)
        return tracking(index) { modifier.erasedBody }
    }

    /// When an override's value changes, or a conditional override turns on or off,
    /// re-renders the readers of that key below it.
    private func environmentChanged(
        at index: NodeIndex, from old: (any EnvironmentWriting)?, to new: (any EnvironmentWriting)?
    ) {
        guard let keyPath = (new ?? old)?.environmentKeyPath else { return }
        if let old, let new, valuesEqual(old.environmentValue, new.environmentValue) {
            return
        }
        for reader in keyReaders[keyPath] ?? [] {
            if let readerIndex = resolve(reader), sees(keyPath, from: index, at: readerIndex) {
                dirty.insert(reader)
                note(.environment(EnvironmentValues.name(of: keyPath)), for: reader)
            }
        }
    }

    /// Whether the node at `index` is below the override at `ancestor` with no closer override
    /// of the same key in between, so it sees that override's value.
    private func sees(_ keyPath: AnyKeyPath, from ancestor: NodeIndex, at index: NodeIndex) -> Bool
    {
        var current = nodes[index.raw]?.parent
        while let node = current {
            if node == ancestor {
                return true
            }
            if case .environment(let writer?) = nodes[node.raw]?.kind,
                writer.environmentKeyPath == keyPath
            {
                return false
            }
            current = nodes[node.raw]?.parent
        }
        return false
    }

    // MARK: Classification

    /// An element's shape, with the styles and attributes from the modifiers above it.
    private func elementShape(_ rendering: ElementRendering, in context: Context) -> Shape {
        let applied = applyingModifierEffects(
            to: rendering, styles: context.styles,
            attributes: rendering.attributeTarget == .element ? context.attributes : [:])
        for warning in rendering.warnings + applied.warnings
        where warnedRenderings.insert(warning).inserted {
            warn(warning)
        }
        return .element(withTransition(applied.rendering, context.transition))
    }

    /// The handlers the modifiers above an element add to it: they go where the attributes go.
    private func modifierActions(
        for rendering: ElementRendering, in context: Context
    ) -> [String: [EventAction]] {
        rendering.attributeTarget == .element ? context.actions : [:]
    }

    /// A list of more rows than this with no fixed row height is reported in development.
    private static var longListRows: Int { 500 }

    private func shape(of view: any View, in context: Context, at index: NodeIndex) -> Shape {
        let classes = context.classes
        // First: a dynamic cast unwraps an optional, so `Text?.some(text) as? Text` succeeds,
        // and any later check would mistake a present optional for its wrapped view.
        if let optional = view as? any OptionalViewProtocol {
            return .optional(optional.wrappedView)
        }
        if diagnostics == .development, let part = view as? ListPart,
            case .root(let root) = part.kind, root.rowCount > Self.longListRows,
            root.rowHeight == nil
        {
            let message =
                "a List holds over \(Self.longListRows) rows and has no fixed row height, so it renders every one; give it listRowHeight(_:) to render only the rows in view"
            if warnedRenderings.insert(message).inserted {
                warn(message)
            }
        }
        if let element = view as? any PluginElement {
            if let problem = plugins.problem(with: element.elementKind) {
                if warnedPluginKinds.insert(element.elementKind).inserted {
                    warn("\(problem); rendering nothing")
                }
                return .empty
            }
            return elementShape(
                pluginRendering(for: element, extraClasses: classes), in: context)
        }
        if let rendering = elementRendering(
            for: view, extraClasses: classes, isDisabled: context.isDisabled,
            focus: context.focus, shortcut: context.shortcut, submit: context.submit,
            platform: platform, controlStyles: context.controlStyles,
            warn: { [weak self] message in
                guard let self, warnedRenderings.insert(message).inserted else { return }
                warn(message)
            })
        {
            for warning in rendering.warnings where warnedRenderings.insert(warning).inserted {
                warn(warning)
            }
            return elementShape(rendering, in: context)
        }
        if let tuple = view as? any TupleViewProtocol {
            return .tuple(tuple.childViews)
        }
        if let conditional = view as? any ConditionalViewProtocol {
            let branch = conditional.activeBranch
            return .conditional(isTrue: branch.isTrue, branch.view)
        }
        if let forEach = view as? any ForEachProtocol {
            let items = forEach.identifiedViews
            if diagnostics == .development {
                checkIDsAreStable(items.map(\.id), forEach.identifiers, at: index)
            }
            return .forEach(uniqued(items))
        }
        if let reader = view as? any ScrollViewReaderProtocol {
            let owner = ref(to: index)
            let proxy = ScrollViewProxy { [weak self] id, anchor in
                guard let self, let owner else { return }
                self.pendingScrolls.append((owner, id, anchor))
                self.requestPass()
            }
            return .scrollReader(content: reader.readerContent(proxy: proxy))
        }
        if let modified = view as? any ModifiedContentProtocol {
            let content = modified.contentView
            var modifier = modified.viewModifier
            var isConditional = false
            var isActive = true
            while let conditional = modifier as? any ConditionalModifierProtocol {
                isConditional = true
                isActive = isActive && conditional.isActive
                modifier = conditional.wrappedModifier
            }
            if let writer = modifier as? any EnvironmentWriting {
                return .environmentModifier(content: content, writer: isActive ? writer : nil)
            }
            if let lifecycle = modifier as? LifecycleModifier {
                return .lifecycle(content: content, modifier: lifecycle)
            }
            if let published = modifier as? FocusedSceneValueModifier {
                return .focusedValue(content: content, modifier: published)
            }
            if let identity = modifier as? IdentityModifier {
                return .identified(content: content, identity: identity.identity)
            }
            if let position = modifier as? any ScrollPositionProtocol {
                guard isActive else {
                    return .builtinModifier(content: content, effect: ModifierEffect())
                }
                return .scrollPosition(
                    content: content, modifier: position, current: position.current)
            }
            if let animated = modifier as? any AnimationModifierProtocol {
                return .animationModifier(
                    content: content, animation: isActive ? animated.animation : nil,
                    value: animated.watchedValue)
            }
            if let transition = modifier as? TransitionModifier {
                return .transitionModifier(
                    content: content,
                    transition: isActive ? transition.transition.attributeValue : "")
            }
            if let rendering = layoutRendering(
                for: modifier, isActive: isActive, content: content, extraClasses: classes,
                warn: warn)
            {
                return elementShape(rendering, in: context)
            }
            if let focused = modifier as? FocusedModifier {
                return .builtinModifier(
                    content: content, effect: ModifierEffect(),
                    focus: isActive ? focused.isFocused : nil)
            }
            if let keyboard = modifier as? KeyboardShortcutModifier {
                return .builtinModifier(
                    content: content, effect: ModifierEffect(),
                    shortcut: isActive ? keyboard.shortcut : nil)
            }
            if let submit = modifier as? SubmitModifier {
                return .builtinModifier(
                    content: content, effect: ModifierEffect(),
                    submit: isActive
                        ? SubmitAction(triggers: submit.triggers, action: submit.action) : nil)
            }
            if let disabled = modifier as? DisabledModifier {
                return .builtinModifier(
                    content: content, effect: ModifierEffect(),
                    disables: isActive && disabled.isDisabled)
            }
            if modifier is any BuiltinModifier {
                guard
                    let added = SparRuntime.effect(for: modifier)
                        ?? dragEffect(
                            for: modifier, session: drags, node: ref(to: index),
                            isActive: isActive)
                        ?? hoverEffect(for: modifier, session: hovers, node: ref(to: index))
                else {
                    warn("built-in modifier \(type(of: modifier)) has no rendering; ignoring it")
                    return .builtinModifier(content: content, effect: ModifierEffect())
                }
                for warning in added.warnings where warnedRenderings.insert(warning).inserted {
                    warn(warning)
                }
                return .builtinModifier(
                    content: content, effect: isActive ? added : ModifierEffect())
            }
            if isConditional {
                return .conditionalModifier(
                    content: content, modifier: modifier, isActive: isActive)
            }
            return .customModifier(content: content, modifier: modifier)
        }
        if view is any ViewModifierContentProtocol {
            return .modifierContent
        }
        if view is EmptyView {
            return .empty
        }
        if view.isPrimitive {
            warn("primitive view \(type(of: view)) has no rendering; rendering nothing")
            return .empty
        }
        return .composite
    }

    private func uniqued(
        _ items: [(id: AnyHashable, view: any View)]
    ) -> [(id: AnyHashable, view: any View)] {
        var seen = Set<AnyHashable>()
        return items.filter { item in
            guard seen.insert(item.id).inserted else {
                warn("ForEach has more than one element with id \(item.id); showing the first")
                return false
            }
            return true
        }
    }

    // MARK: Mounting

    /// Mounts a view, inserting its top-level elements into the context's element before
    /// `before` (``NodeID/null`` appends).
    @discardableResult
    private func mount(
        _ view: any View, parent: NodeIndex?, in context: Context, before: NodeID
    ) -> NodeIndex {
        let depth = parent.flatMap { nodes[$0.raw]?.depth }.map { $0 + 1 } ?? 0
        let index = allocate(
            Node(view: view, kind: .empty, parent: parent, depth: depth, context: context))
        let shape = tracking(index) {
            self.shape(of: view, in: context, at: index)
        }
        switch shape {
        case .element(let rendering):
            mountElement(rendering, at: index, in: context, before: before)
        case .composite:
            set(index, kind: .composite)
            let body = evaluateBody(of: view, at: index)
            let child = mount(body, parent: index, in: context, before: before)
            nodes[index.raw]?.children = [child]
        case .tuple(let views):
            set(index, kind: .tuple)
            let children = views.map { mount($0, parent: index, in: context, before: before) }
            nodes[index.raw]?.children = children
        case .conditional(let isTrue, let branch):
            set(index, kind: .conditional(isTrue: isTrue))
            let child = mount(branch, parent: index, in: context, before: before)
            nodes[index.raw]?.children = [child]
        case .optional(let wrapped):
            set(index, kind: .optional)
            if let wrapped {
                let child = mount(wrapped, parent: index, in: context, before: before)
                nodes[index.raw]?.children = [child]
            }
        case .forEach(let items):
            set(index, kind: .forEach(ids: items.map(\.id)))
            let children = items.map {
                mount(
                    $0.view, parent: index, in: context.markingScrollTarget($0.id), before: before)
            }
            nodes[index.raw]?.children = children
        case .builtinModifier(
            let content, let effect, let disables, let focus, let shortcut, let submit):
            set(index, kind: .modifier)
            var inner = context
            inner.add(effect)
            inner.isDisabled = inner.isDisabled || disables
            inner.focus = focus ?? inner.focus
            inner.shortcut = shortcut ?? inner.shortcut
            if let submit {
                // The nearest to the field goes first.
                inner.submit.insert(submit, at: 0)
            }
            let child = mount(content, parent: index, in: inner, before: before)
            nodes[index.raw]?.children = [child]
            if effect.needsOneElement, hosts(of: index).count > 1 {
                rejectAttributes(of: effect, at: index)
            } else if effect.attributes["data-spar-drop"] != nil {
                warnIfUnnamed(dropDestination: index)
            }
        case .environmentModifier(let content, let writer):
            set(index, kind: .environment(writer))
            let child = mount(content, parent: index, in: context, before: before)
            nodes[index.raw]?.children = [child]
        case .focusedValue(let content, let modifier):
            set(index, kind: .focusedValue)
            publish(modifier, for: index)
            let child = mount(content, parent: index, in: context, before: before)
            nodes[index.raw]?.children = [child]
        case .identified(let content, let identity):
            set(index, kind: .identified(identity))
            let child = mount(
                content, parent: index, in: context.markingScrollTarget(identity), before: before)
            nodes[index.raw]?.children = [child]
        case .scrollPosition(let content, let modifier, let current):
            set(index, kind: .modifier)
            let scope = ScrollPositionScope(modifier)
            nodes[index.raw]?.scrollScope = scope
            var inner = context
            inner.add(scope.effect())
            inner.pendingScrollPosition = scope
            let child = mount(content, parent: index, in: inner, before: before)
            nodes[index.raw]?.children = [child]
            syncScrollPosition(scope, current: current, at: index)
        case .scrollReader(let content):
            set(index, kind: .scrollReader)
            let child = mount(content, parent: index, in: context, before: before)
            nodes[index.raw]?.children = [child]
        case .animationModifier(let content, _, let value):
            // A view's first appearance isn't a change, so nothing animates.
            set(index, kind: .animation(value: value))
            let child = mount(content, parent: index, in: context, before: before)
            nodes[index.raw]?.children = [child]
        case .transitionModifier(let content, let transition):
            set(index, kind: .modifier)
            var inner = context
            inner.transition = transition.isEmpty ? nil : transition
            let child = mount(content, parent: index, in: inner, before: before)
            nodes[index.raw]?.children = [child]
        case .lifecycle(let content, let modifier):
            set(index, kind: .lifecycle)
            nodes[index.raw]?.lifecycle = modifier
            // Queued before the content mounts, so parents appear before children. A node on a
            // screen that's built hidden waits until the screen is first shown.
            if isOnHiddenScreen(index) {
                nodes[index.raw]?.isSuspended = true
            } else if let ref = ref(to: index) {
                lifecycleWork.append(.appear(ref))
            }
            let child = mount(content, parent: index, in: context, before: before)
            nodes[index.raw]?.children = [child]
        case .customModifier(let content, let modifier):
            set(index, kind: .modifier)
            let body = evaluateBody(of: modifier, at: index)
            let inner = bodyContext(context, content: content, owner: nil)
            let child = mount(body, parent: index, in: inner, before: before)
            nodes[index.raw]?.children = [child]
        case .conditionalModifier(let content, let modifier, let isActive):
            set(index, kind: .conditionalModifier(isActive: isActive, content: nil))
            if isActive {
                let body = evaluateBody(of: modifier, at: index)
                let inner = bodyContext(context, content: content, owner: ref(to: index))
                let child = mount(body, parent: index, in: inner, before: before)
                nodes[index.raw]?.children = [child]
            } else {
                let child = mount(content, parent: index, in: context, before: before)
                nodes[index.raw]?.children = [child]
                set(index, kind: .conditionalModifier(isActive: false, content: ref(to: child)))
            }
        case .modifierContent:
            set(index, kind: .modifierContent)
            guard let entry = context.modifierContents.last else {
                warn("modifier content used outside a modifier's body; rendering nothing")
                break
            }
            var inner = context
            inner.modifierContents.removeLast()
            let child: NodeIndex
            if let owner = entry.owner, let existing = detached.removeValue(forKey: owner) {
                // The conditional modifier just turned on: move its content here instead of
                // mounting it again, and update it once the whole body is in place.
                for host in hosts(of: existing) {
                    builder.insert(host, into: inner.hostParent, before: before)
                }
                if let oldParent = nodes[existing.raw]?.context.hostParent {
                    layoutDirty.insert(oldParent)
                }
                layoutDirty.insert(inner.hostParent)
                attach(existing, to: index, hostParent: inner.hostParent)
                adoptions[owner] = (existing, entry.view, inner)
                child = existing
            } else {
                child = mount(entry.view, parent: index, in: inner, before: before)
            }
            nodes[index.raw]?.children = [child]
            if let owner = entry.owner {
                recordContent(child, of: owner)
            }
        case .empty:
            break
        }
        return index
    }

    /// Mounts a primitive's element and its content, apart from `mount`, whose frame every
    /// level of the tree adds to the stack: a debug build gives every local of every case of
    /// its switch a slot of its own, so the element's locals live here instead.
    private func mountElement(
        _ rendering: ElementRendering, at index: NodeIndex, in context: Context, before: NodeID
    ) {
        let host = nextNode()
        var element = Element(
            host: host, description: rendering.description, layout: rendering.layout)
        element.shortcut = rendering.shortcut
        if rendering.shortcut != nil {
            shortcutsChanged = true
        }
        builder.create(host, kind: rendering.description.kind)
        warnIfSecretWasSet(from: nil, to: element.description)
        emitInitialProperties(of: &element)
        set(index, kind: .element(element))
        hostIndex[host] = index
        bindActions(
            rendering.actions, modifierActions: modifierActions(for: rendering, in: context),
            to: index)
        if let content = rendering.content {
            let inner = innerContext(context, host: host, rendering: rendering)
            let child = mount(content, parent: index, in: inner, before: .null)
            nodes[index.raw]?.children = [child]
            if rendering.description.classes.contains("spar-popover-anchor") {
                warnIfPopoverHasSeveralAnchors(child)
            }
        }
        // The classes go last, once the children are known, so a new element's
        // flexibility is in its first class list.
        if case .element(var mounted) = nodes[index.raw]?.kind {
            mounted.fill = fill(of: index, rule: mounted.layout)
            if !mounted.wireClasses.isEmpty {
                builder.setClass(host, classes: mounted.wireClasses)
            }
            set(index, kind: .element(mounted))
            if case .grid = mounted.layout {
                // Its tracks and cell placement are sent with the frame's layout.
                layoutDirty.insert(host)
            }
        }
        builder.insert(host, into: context.hostParent, before: before)
        layoutDirty.insert(context.hostParent)
        if rendering.description.kind == "dialog" {
            openingDialogs.append(host)
            openDialogs.append(index)
            shortcutsChanged = true
        } else if rendering.description.isPopover {
            openingPopovers.append(host)
            openPopovers.append(index)
        }
        if rendering.description.wantsFocus {
            focusCalls.append((host, "focus"))
        }
        if let pdf = rendering.description.pdf {
            sendPDF(pdf, to: host, reportsFailure: true)
        }
    }

    /// Warns, once for each field, when the app puts text into a secure field's binding, which
    /// the page never shows. The warning names the field's prompt, not its text.
    private func warnIfSecretWasSet(from old: ElementDescription?, to new: ElementDescription) {
        guard diagnostics == .development, new.isSecret, let digest = new.secretDigest,
            digest != old?.secretDigest
        else { return }
        var name = ""
        if case .string(let prompt)? = new.attributes["aria-label"] { name = " \"\(prompt)\"" }
        let message =
            "SecureField\(name) cannot show text the app sets, and never sends it to the page; "
            + "only the user can type into it"
        if warnedRenderings.insert(message).inserted {
            warn(message)
        }
    }

    /// Writes the whole tree again, for a page that has forgotten it: the frame a first mount into
    /// an empty root would send, from what the graph holds now, with the elements' ids, their
    /// handler ids and the text inputs hold. The string table starts again, so the frame defines
    /// every string it uses, and the frames after it carry on from it.
    ///
    /// What lasts in the page is written: the elements and their text, properties, styles,
    /// classes, listeners and text values, the root's listeners, shortcuts and runtime-owned
    /// elements, and the dialogs and popovers that are open. What acts once is not: focus, scrolls
    /// and animations, and elements still playing an exit are let go.
    func remount() {
        // A page that has forgotten them can't report them left.
        finishLeaving(Array(leaving.keys))
        builder.restart()
        openingDialogs = []
        openingPopovers = []
        focusCalls = []
        for entry in rootListens {
            builder.listen(.root, event: entry.event, handler: entry.handler)
        }
        if !publishedShortcuts.isEmpty {
            builder.setProp(.root, key: "data-spar-shortcuts", value: .string(publishedShortcuts))
        }
        if let handler = rootKeyHandler {
            builder.listen(.root, event: "keydown", handler: handler)
        }
        if let root {
            remount(root, into: .root)
        }
        for entry in ownedElements {
            builder.create(entry.host, kind: entry.kind)
            for key in (ownedProperties[entry.host] ?? [:]).keys.sorted() {
                builder.setProp(
                    entry.host, key: key, value: ownedProperties[entry.host]?[key] ?? .null)
            }
            for listen in ownedListens[entry.host] ?? [] {
                builder.listen(entry.host, event: listen.event, handler: listen.handler)
            }
            builder.insert(entry.host, into: .root)
        }
    }

    /// Writes a subtree's elements into `hostParent`, in order, as mounting does: an element's
    /// own properties and listeners, then its content, then its classes, then its place.
    private func remount(_ index: NodeIndex, into hostParent: NodeID) {
        guard let node = nodes[index.raw] else { return }
        guard case .element(let element) = node.kind else {
            for child in node.children {
                remount(child, into: hostParent)
            }
            return
        }
        let host = element.host
        let description = element.description
        builder.create(host, kind: description.kind)
        for key in description.attributes.keys.sorted() {
            builder.setProp(host, key: key, value: description.attributes[key] ?? .null)
        }
        for key in description.styles.keys.sorted() {
            builder.setStyle(host, key: key, value: description.styles[key] ?? .null)
        }
        if let textNode = element.textNode, let text = description.text {
            builder.createText(textNode, text: text)
            builder.insert(textNode, into: host)
        }
        if let value = description.inputValue {
            builder.setInputValue(host, value: value, seq: element.inputSeq)
        }
        if let pdf = description.pdf {
            sendPDF(pdf, to: host, reportsFailure: false)
        }
        for event in element.handlers.keys.sorted() {
            if let handler = element.handlers[event] {
                builder.listen(host, event: event, handler: handler)
            }
        }
        for child in node.children {
            remount(child, into: host)
        }
        if !element.wireClasses.isEmpty {
            builder.setClass(host, classes: element.wireClasses)
        }
        for key in element.tracks.keys.sorted() {
            builder.setStyle(host, key: key, value: element.tracks[key] ?? .null)
        }
        builder.insert(host, into: hostParent)
        if description.kind == "dialog" {
            openingDialogs.append(host)
        } else if description.isPopover {
            openingPopovers.append(host)
        }
        if description.wantsFocus {
            focusCalls.append((host, "focus"))
        }
        if let pdf = description.pdf {
            sendPDF(pdf, to: host, reportsFailure: true)
        }
    }

    /// Sends a PDF viewer's document to its element in chunks, or, when there is none to send,
    /// tells the app why once the pass is over.
    private func sendPDF(
        _ pdf: PDFContent, to host: NodeID, reportsFailure: Bool, clearsOnFailure: Bool = false
    ) {
        switch pdf.load() {
        case .success(let data):
            var offset = 0
            while offset < data.count {
                let end = min(offset + PDFContent.chunkSize, data.count)
                builder.call(
                    host, method: "loadPDF",
                    args: [
                        .int(Int64(offset)), .int(Int64(data.count)),
                        .bytes([UInt8](data[data.startIndex + offset..<data.startIndex + end])),
                    ])
                offset = end
            }
        case .failure(let error):
            if clearsOnFailure {
                // What the viewer showed before isn't what the app means to show now.
                builder.call(
                    host, method: "loadPDF", args: [.int(0), .int(0), .bytes([])])
            }
            if reportsFailure, let onFailure = pdf.onFailure {
                pdfFailures.append((onFailure, error))
            }
        }
    }

    /// Tells the apps whose PDF viewers have nothing to show, once the pass has finished.
    func flushPDFFailures() {
        let failures = pdfFailures
        pdfFailures = []
        for failure in failures {
            failure.onFailure(failure.error)
        }
    }

    private func emitInitialProperties(of element: inout Element) {
        let host = element.host
        let description = element.description
        for key in description.attributes.keys.sorted() {
            builder.setProp(host, key: key, value: description.attributes[key] ?? .null)
        }
        for key in description.styles.keys.sorted() {
            builder.setStyle(host, key: key, value: description.styles[key] ?? .null)
        }
        if let text = description.text {
            let textNode = nextNode()
            builder.createText(textNode, text: text)
            builder.insert(textNode, into: host)
            element.textNode = textNode
        }
        if let value = description.inputValue {
            builder.setInputValue(host, value: value, seq: element.inputSeq)
        }
    }

    /// Registers handlers for the element's events, its own and those its modifiers add,
    /// keeping existing handler ids, and listens for new events or stops listening for ones it
    /// no longer handles.
    private func bindActions(
        _ actions: [String: EventAction], modifierActions: [String: [EventAction]],
        to index: NodeIndex
    ) {
        guard var node = nodes[index.raw], case .element(var element) = node.kind else { return }
        let events = Set(actions.keys).union(modifierActions.keys)
        for event in element.handlers.keys.sorted() where !events.contains(event) {
            if let handler = element.handlers.removeValue(forKey: event) {
                handlers[handler] = nil
            }
            builder.unlisten(element.host, event: event)
        }
        for event in events.sorted() where element.handlers[event] == nil {
            let handler = HandlerID(nextHandlerID)
            nextHandlerID += 1
            element.handlers[event] = handler
            handlers[handler] = (index, event)
            builder.listen(element.host, event: event, handler: handler)
        }
        element.actions = actions
        element.modifierActions = modifierActions
        node.kind = .element(element)
        nodes[index.raw] = node
    }

    // MARK: Updating

    /// Brings a mounted node up to date with a new value for the same position.
    ///
    /// `forced` re-renders even an unchanged `Equatable` view, for a node that was invalidated.
    private func update(
        _ index: NodeIndex, with view: any View, in context: Context, forced: Bool = false
    ) {
        guard let node = nodes[index.raw], let ref = ref(to: index) else { return }
        guard type(of: node.view) == type(of: view) else {
            replace(index, with: view, in: context)
            return
        }
        let isDirty = forced || dirty.contains(ref)
        if isDirty, let animation = animatedInvalidations.removeValue(forKey: ref) {
            animating(animation, scope: context.hostParent) {
                update(index, with: view, in: context, forced: true)
            }
            return
        }
        let reasons = isDirty ? renderReasons.removeValue(forKey: ref) ?? [] : [.parent]
        if case .composite = node.kind, !isDirty, context.modifierContents.isEmpty,
            node.context.classes == context.classes, node.context.styles == context.styles,
            node.context.attributes == context.attributes,
            // Handlers can't be compared, so a composite under a modifier that adds them is
            // always rendered again, to pass the new ones down.
            node.context.actions.isEmpty, context.actions.isEmpty,
            node.context.submit.isEmpty, context.submit.isEmpty,
            node.context.isDisabled == context.isDisabled,
            node.context.controlStyles == context.controlStyles, context.focus == nil,
            node.context.shortcut == context.shortcut,
            node.context.unbounded == context.unbounded,
            node.context.scrollPosition === context.scrollPosition,
            node.context.pendingScrollPosition === context.pendingScrollPosition,
            valuesEqual(node.view, view)
        {
            return
        }
        dirty.remove(ref)
        nodes[index.raw]?.view = view
        nodes[index.raw]?.context = context
        forgetDependencies(of: index)

        let shape = tracking(index) {
            self.shape(of: view, in: context, at: index)
        }
        switch shape {
        case .element(let rendering):
            guard case .element(var element) = node.kind,
                element.description.kind == rendering.description.kind
            else {
                replace(index, with: view, in: context)
                return
            }
            warnIfSecretWasSet(from: element.description, to: rendering.description)
            emitChanges(from: element.description, to: rendering.description, of: &element)
            if element.shortcut != nil || rendering.shortcut != nil {
                shortcutsChanged = true
            }
            element.shortcut = rendering.shortcut
            element.description = rendering.description
            if element.layout != rendering.layout || node.context.unbounded != context.unbounded {
                element.layout = rendering.layout
                layoutDirty.insert(element.host)
            }
            set(index, kind: .element(element))
            bindActions(
                rendering.actions, modifierActions: modifierActions(for: rendering, in: context),
                to: index)
            let inner = innerContext(context, host: element.host, rendering: rendering)
            updateSingleChild(of: index, with: rendering.content, in: inner)
        case .composite:
            report(view, reasons, ref)
            updateSingleChild(of: index, with: evaluateBody(of: view, at: index), in: context)
        case .tuple(let views):
            for (child, childView) in zip(node.children, views) {
                update(child, with: childView, in: context)
            }
        case .conditional(let isTrue, let branch):
            guard case .conditional(let wasTrue) = node.kind, let child = node.children.first
            else { return }
            if wasTrue == isTrue {
                update(child, with: branch, in: context)
            } else {
                set(index, kind: .conditional(isTrue: isTrue))
                replace(child, with: branch, in: context, leavingAs: wasTrue, enteringAs: isTrue)
            }
        case .optional(let wrapped):
            updateSingleChild(of: index, with: wrapped, in: context)
        case .forEach(let items):
            updateForEach(index, with: items, in: context)
        case .builtinModifier(
            let content, let effect, let disables, let focus, let shortcut, let submit):
            var inner = context
            let rejected = node.attributesRejected
            inner.add(effect, includingAttributes: !rejected)
            inner.isDisabled = inner.isDisabled || disables
            inner.focus = focus ?? inner.focus
            inner.shortcut = shortcut ?? inner.shortcut
            if let submit {
                // The nearest to the field goes first.
                inner.submit.insert(submit, at: 0)
            }
            updateSingleChild(of: index, with: content, in: inner)
            if effect.needsOneElement {
                let shared = hosts(of: index).count > 1
                if shared && !rejected {
                    rejectAttributes(of: effect, at: index)
                } else if !shared && rejected {
                    // The content is down to one element again, which can take them.
                    nodes[index.raw]?.attributesRejected = false
                    inner.add(effect)
                    updateSingleChild(of: index, with: content, in: inner)
                }
            }
            if let old = (node.view as? any ModifiedContentProtocol)?.viewModifier
                as? NavigationScreenModifier,
                let new = (view as? any ModifiedContentProtocol)?.viewModifier
                    as? NavigationScreenModifier,
                old.isHidden != new.isHidden
            {
                screenVisibilityChanged(at: index)
            }
        case .environmentModifier(let content, let writer):
            if case .environment(let old) = node.kind {
                environmentChanged(at: index, from: old, to: writer)
            }
            set(index, kind: .environment(writer))
            updateSingleChild(of: index, with: content, in: context)
        case .focusedValue(let content, let modifier):
            publish(modifier, for: index)
            updateSingleChild(of: index, with: content, in: context)
        case .identified(let content, let identity):
            guard case .identified(let old) = node.kind, let child = node.children.first else {
                return
            }
            set(index, kind: .identified(identity))
            let marked = context.markingScrollTarget(identity)
            if old == identity {
                update(child, with: content, in: marked)
            } else {
                // A new identity is a new view: its state and elements start over.
                replace(child, with: content, in: marked)
            }
        case .scrollPosition(let content, let modifier, let current):
            let scope = node.scrollScope ?? ScrollPositionScope(modifier)
            scope.modifier = modifier
            nodes[index.raw]?.scrollScope = scope
            var inner = context
            inner.add(scope.effect())
            inner.pendingScrollPosition = scope
            updateSingleChild(of: index, with: content, in: inner)
            syncScrollPosition(scope, current: current, at: index)
        case .scrollReader(let content):
            updateSingleChild(of: index, with: content, in: context)
        case .animationModifier(let content, let animation, let value):
            var changed = false
            if case .animation(let old) = node.kind {
                changed = !valuesEqual(old, value)
            }
            set(index, kind: .animation(value: value))
            if changed, let animation {
                animating(animation, scope: context.hostParent) {
                    updateSingleChild(of: index, with: content, in: context)
                }
            } else {
                updateSingleChild(of: index, with: content, in: context)
            }
        case .transitionModifier(let content, let transition):
            var inner = context
            inner.transition = transition.isEmpty ? nil : transition
            updateSingleChild(of: index, with: content, in: inner)
        case .lifecycle(let content, let modifier):
            if case .task(let oldID?, _, _)? = node.lifecycle?.kind,
                case .task(let newID?, _, _) = modifier.kind, !valuesEqual(oldID, newID)
            {
                nodes[index.raw]?.runningTask?.cancel()
                nodes[index.raw]?.runningTask = nil
                if !node.isSuspended {
                    lifecycleWork.append(.restart(ref))
                }
            }
            if case .change(let oldValue, _, _)? = node.lifecycle?.kind,
                case .change(let newValue, _, _) = modifier.kind, !valuesEqual(oldValue, newValue)
            {
                lifecycleWork.append(.changed(ref))
            }
            nodes[index.raw]?.lifecycle = modifier
            updateSingleChild(of: index, with: content, in: context)
        case .customModifier(let content, let modifier):
            report(modifier, reasons, ref)
            let body = evaluateBody(of: modifier, at: index)
            let inner = bodyContext(context, content: content, owner: nil)
            updateSingleChild(of: index, with: body, in: inner)
        case .conditionalModifier(let content, let modifier, let isActive):
            guard case .conditionalModifier(let wasActive, let contentNode) = node.kind else {
                return
            }
            switch (wasActive, isActive) {
            case (false, false):
                updateSingleChild(of: index, with: content, in: context)
            case (true, true):
                report(modifier, reasons, ref)
                let body = evaluateBody(of: modifier, at: index)
                let inner = bodyContext(context, content: content, owner: ref)
                updateSingleChild(of: index, with: body, in: inner)
            case (false, true):
                activate(index, content: content, modifier: modifier, in: context)
            case (true, false):
                deactivate(index, content: content, contentNode: contentNode, in: context)
            }
        case .modifierContent:
            var inner = context
            let entry = inner.modifierContents.popLast()
            updateSingleChild(of: index, with: entry?.view, in: inner)
        case .empty:
            break
        }
    }

    /// Updates, mounts or unmounts a node's only child.
    private func updateSingleChild(
        of index: NodeIndex, with view: (any View)?, in context: Context
    ) {
        let existing = nodes[index.raw]?.children.first
        let slot = ref(to: index).map { Slot(parent: $0, key: "content") }
        switch (existing, view) {
        case (let child?, let view?):
            update(child, with: view, in: context)
        case (let child?, nil):
            unmount(child, removingHosts: true, slot: slot)
            nodes[index.raw]?.children = []
        case (nil, let view?):
            let before = nextHost(after: index, inside: true)
            let child =
                slot.flatMap { revive(view, slot: $0, parent: index, in: context, before: before) }
                ?? mount(view, parent: index, in: context, before: before)
            nodes[index.raw]?.children = [child]
        case (nil, nil):
            break
        }
    }

    /// Replaces a node with a newly mounted one in the same position. A conditional names the
    /// branches, so a branch still leaving can come back.
    private func replace(
        _ index: NodeIndex, with view: any View, in context: Context,
        leavingAs oldKey: AnyHashable? = nil, enteringAs newKey: AnyHashable? = nil
    ) {
        guard let node = nodes[index.raw] else { return }
        let before = nextHost(after: index, inside: false)
        let parentRef = node.parent.flatMap(ref(to:))
        unmount(
            index, removingHosts: true,
            slot: parentRef.flatMap { parent in oldKey.map { Slot(parent: parent, key: $0) } })
        var revived: NodeIndex?
        if let parent = node.parent, let parentRef, let newKey {
            revived = revive(
                view, slot: Slot(parent: parentRef, key: newKey), parent: parent, in: context,
                before: before)
        }
        let replacement =
            revived ?? mount(view, parent: node.parent, in: context, before: before)
        if let parent = node.parent, let siblings = nodes[parent.raw]?.children {
            nodes[parent.raw]?.children = siblings.map { $0 == index ? replacement : $0 }
        } else {
            root = replacement
        }
    }

    private func emitChanges(
        from old: ElementDescription, to new: ElementDescription, of element: inout Element
    ) {
        let host = element.host
        if old.classes != new.classes {
            builder.setClass(
                host,
                classes: (new.classes + element.fill.classes + element.placement)
                    .joined(separator: " "))
        }
        for key in Set(old.attributes.keys).union(new.attributes.keys).sorted()
        where old.attributes[key] != new.attributes[key] {
            builder.setProp(host, key: key, value: new.attributes[key] ?? .null)
        }
        for key in Set(old.styles.keys).union(new.styles.keys).sorted()
        where old.styles[key] != new.styles[key] {
            builder.setStyle(host, key: key, value: new.styles[key] ?? .null)
        }
        if old.text != new.text {
            switch (element.textNode, new.text) {
            case (let textNode?, let text?):
                builder.setText(textNode, text: text)
            case (let textNode?, nil):
                builder.remove(textNode)
                element.textNode = nil
            case (nil, let text?):
                let textNode = nextNode()
                builder.createText(textNode, text: text)
                builder.insert(textNode, into: host)
                element.textNode = textNode
            case (nil, nil):
                break
            }
        }
        if let value = new.inputValue, value != old.inputValue {
            builder.setInputValue(host, value: value, seq: element.inputSeq)
        }
        if old.pdf != new.pdf, let pdf = new.pdf {
            sendPDF(pdf, to: host, reportsFailure: true, clearsOnFailure: true)
        }
        // Focus moves only when Swift's wish changes, and never to echo what the user did.
        if new.wantsFocus, !old.wantsFocus, !element.isFocused {
            focusCalls.append((host, "focus"))
        } else if !new.wantsFocus, old.wantsFocus, element.isFocused {
            focusCalls.append((host, "blur"))
        }
    }

    /// Diffs `ForEach` children by id: removes, then updates in place, then mounts and moves,
    /// moving only children outside the longest run already in order.
    private func updateForEach(
        _ index: NodeIndex, with items: [(id: AnyHashable, view: any View)], in context: Context
    ) {
        guard let node = nodes[index.raw], case .forEach(let oldIDs) = node.kind else { return }
        let newIDs = Set(items.map(\.id))
        let replacesFreely = (node.view as? any ForEachProtocol)?.replacesItemsFreely == true
        if diagnostics == .development, !replacesFreely {
            checkForChurn(index, oldIDs: oldIDs, newIDs: newIDs, count: items.count)
        }

        // Remove children whose ids are gone.
        var keptIDs: [AnyHashable] = []
        var keptChildren: [NodeIndex] = []
        for (id, child) in zip(oldIDs, node.children) {
            if newIDs.contains(id) {
                keptIDs.append(id)
                keptChildren.append(child)
            } else {
                unmount(
                    child, removingHosts: true,
                    slot: ref(to: index).map { Slot(parent: $0, key: id) })
            }
        }
        nodes[index.raw]?.children = keptChildren
        set(index, kind: .forEach(ids: keptIDs))

        // Update the children that stay, in their current order, so positions computed inside
        // them still match the renderer's tree.
        let newViews = Dictionary(
            items.map { ($0.id, $0.view) }, uniquingKeysWith: { first, _ in first })
        for (id, child) in zip(keptIDs, keptChildren) {
            if let view = newViews[id] {
                update(child, with: view, in: context.markingScrollTarget(id))
            }
        }

        // Mount new children and move the ones out of order, from the last to the first.
        var keptPosition: [AnyHashable: Int] = [:]
        for (position, id) in keptIDs.enumerated() {
            keptPosition[id] = position
        }
        let staying = longestIncreasingSubsequence(items.compactMap { keptPosition[$0.id] })
        var before = nextHost(after: index, inside: false)
        var newChildren = [NodeIndex]()
        newChildren.reserveCapacity(items.count)
        for item in items.reversed() {
            let child: NodeIndex
            if let position = keptPosition[item.id] {
                child = keptChildren[position]
                if !staying.contains(position) {
                    for host in hosts(of: child) {
                        builder.insert(host, into: context.hostParent, before: before)
                    }
                }
            } else {
                child =
                    ref(to: index).flatMap { parent in
                        revive(
                            item.view, slot: Slot(parent: parent, key: item.id), parent: index,
                            in: context.markingScrollTarget(item.id), before: before)
                    }
                    ?? mount(
                        item.view, parent: index, in: context.markingScrollTarget(item.id),
                        before: before)
            }
            if let first = firstHost(of: child) {
                before = first
            }
            newChildren.append(child)
        }
        nodes[index.raw]?.children = newChildren.reversed()
        set(index, kind: .forEach(ids: items.map(\.id)))
    }

    // MARK: Focus and shortcuts

    /// The context for an element's content: inside the element, with the classes used up, and
    /// the focus binding and shortcut used up if the element took them.
    private func innerContext(
        _ context: Context, host: NodeID, rendering: ElementRendering
    ) -> Context {
        var inner = context
        inner.hostParent = host
        inner.classes = []
        inner.styles = [:]
        inner.attributes = rendering.attributeTarget == .content ? context.attributes : [:]
        inner.actions = rendering.attributeTarget == .content ? context.actions : [:]
        inner.transition = nil
        // A scroll view holds the targets of the `scrollPosition` that modifies it, and none of
        // the one around it; a pending one is used up by the first element.
        if rendering.description.classes.contains("spar-scroll") {
            inner.scrollPosition = context.pendingScrollPosition
        }
        inner.pendingScrollPosition =
            rendering.attributeTarget == .content ? context.pendingScrollPosition : nil
        inner.unbounded = context.unbounded.union(rendering.unboundsContent)
            .subtracting(rendering.boundsContent)
        if rendering.takesFocus {
            inner.focus = nil
        }
        if rendering.shortcut != nil {
            inner.shortcut = nil
        }
        return inner
    }

    /// The buttons' shortcuts, by name, in mount order; the first button with a shortcut wins
    /// it. While a dialog is open, only the buttons in the topmost one count, since everything
    /// behind it is out of reach.
    ///
    /// A disabled button gives up its shortcut only when `enabledOnly` is set: the page is told
    /// about every shortcut, so it forwards the key whatever the last pass rendered, and the
    /// decision to run it is made in Swift, from what has been rendered by then.
    private func activeShortcuts(enabledOnly: Bool = true) -> [(name: String, button: NodeIndex)] {
        var seen = Set<String>()
        var shortcuts: [(name: String, button: NodeIndex)] = []
        let topmost = openDialogs.last
        for (raw, node) in nodes.enumerated() {
            guard case .element(let element)? = node?.kind, let shortcut = element.shortcut,
                !enabledOnly || element.description.attributes["disabled"] != .bool(true)
            else { continue }
            if let topmost, !isInside(NodeIndex(raw: raw), topmost) {
                continue
            }
            let name = shortcutName(shortcut, on: platform)
            if seen.insert(name).inserted {
                shortcuts.append((name, NodeIndex(raw: raw)))
            }
        }
        return shortcuts.sorted { $0.button.raw < $1.button.raw }
    }

    /// Whether a node is `ancestor` or below it.
    private func isInside(_ index: NodeIndex, _ ancestor: NodeIndex) -> Bool {
        var current: NodeIndex? = index
        while let at = current, let node = nodes[at.raw] {
            if at == ancestor {
                return true
            }
            current = node.parent
        }
        return false
    }

    /// Listens on the root for an event, such as `popstate`, for as long as the graph lives.
    func listenOnRoot(_ event: String, action: @escaping @MainActor (EventPayload) -> Void) {
        let handler = HandlerID(nextHandlerID)
        nextHandlerID += 1
        rootHandlers[handler] = action
        rootListens.append((event, handler))
        builder.listen(.root, event: event, handler: handler)
    }

    /// Sends the frame's focus calls, for elements still mounted, after all its inserts.
    func flushFocusCalls() {
        for dialog in openingDialogs where hostIndex[dialog] != nil {
            builder.call(dialog, method: "showModal")
        }
        openingDialogs = []
        for popover in openingPopovers where hostIndex[popover] != nil {
            builder.call(popover, method: "showPopover")
        }
        openingPopovers = []
        for call in focusCalls where hostIndex[call.host] != nil {
            builder.call(call.host, method: call.method)
        }
        focusCalls = []
        flushScrollPositions()
        flushScrolls()
    }

    /// Sends which drop destinations refuse the drag in progress, after the frame's inserts, so
    /// a destination mounted in this frame is on the page by then.
    func flushDropRefusals() {
        let refusals = drags.reconcile(
            host: { ref in
                guard let index = resolve(ref) else { return nil }
                let hosts = hosts(of: index)
                return hosts.count == 1 ? hosts.first : nil
            },
            exists: { hostIndex[$0] != nil })
        builder.refuseDrops(refusals)
    }

    /// Sends the frame's `scrollTo` requests, after the focus calls so an explicit scroll has
    /// the last word.
    private func flushScrolls() {
        // A change that is waiting for its pass may still mount the target; the frame that
        // runs it flushes again.
        guard !hasPendingUpdates else { return }
        let requests = pendingScrolls
        pendingScrolls = []
        for request in requests {
            guard let reader = resolve(request.reader) else { continue }
            guard let target = scrollTarget(request.id, under: reader) else {
                if warnedScrollIDs.insert(request.id).inserted {
                    warn("scrollTo found no view with id \(request.id) below its ScrollViewReader")
                }
                continue
            }
            guard let host = firstHost(of: target) else {
                warn("scrollTo: the view with id \(request.id) has no element to scroll to")
                continue
            }
            builder.call(host, method: "scrollIntoView", args: [.string(request.anchor.alignment)])
        }
    }

    /// Notes the id a `scrollPosition(id:anchor:)` binding holds, and asks to scroll to it unless
    /// it is the one the page reported or the last one scrolled to.
    private func syncScrollPosition(
        _ scope: ScrollPositionScope, current: AnyHashable?, at index: NodeIndex
    ) {
        if scope.hasSynced, scope.synced == current { return }
        scope.hasSynced = true
        scope.synced = current
        if let current, let ref = ref(to: index) {
            pendingPositionScrolls.removeAll { $0.modifier == ref }
            pendingPositionScrolls.append((ref, current))
        }
    }

    /// Sends the scrolls that setting a `scrollPosition(id:anchor:)` binding asked for, to the
    /// target in the modifier's own scroll view, after the frame's inserts so a target mounted in
    /// it is on the page.
    private func flushScrollPositions() {
        guard !hasPendingUpdates else { return }
        let requests = pendingPositionScrolls
        pendingPositionScrolls = []
        for request in requests {
            guard let modifier = resolve(request.modifier),
                let scope = nodes[modifier.raw]?.scrollScope
            else { continue }
            guard let target = scrollTarget(request.id, under: modifier, inNestedScroll: false)
            else {
                if warnedScrollIDs.insert(request.id).inserted {
                    warn("scrollPosition found no view with id \(request.id) in its ScrollView")
                }
                continue
            }
            guard let host = firstHost(of: target) else {
                warn("scrollPosition: the view with id \(request.id) has no element to scroll to")
                continue
            }
            let point = scope.modifier.anchorPoint
            let alongY = scrollAxes(below: modifier).map { $0.contains(.vertical) } ?? true
            builder.call(
                host, method: "scrollIntoView",
                args: [.string(ScrollPositionScope.alignment(for: alongY ? point.y : point.x))])
        }
    }

    /// The axes of the first scroll view at or below `index`.
    private func scrollAxes(below index: NodeIndex) -> Axis.Set? {
        guard let node = nodes[index.raw] else { return nil }
        if let scroll = node.view as? any ScrollViewProtocol {
            return scroll.scrollAxes
        }
        for child in node.children {
            if let axes = scrollAxes(below: child) { return axes }
        }
        return nil
    }

    /// The first node below `index`, in document order, that a `scrollTo` id names: a `ForEach`
    /// child with that id or a view given it with `.id(_:)`.
    ///
    /// With `inNestedScroll` set, as for a `scrollPosition(id:anchor:)`, the search stays out of
    /// the scroll views below the first, whose views are targets of their own; the flag says
    /// whether the search is inside a scroll view yet. Left `nil`, it searches everything.
    private func scrollTarget(
        _ id: AnyHashable, under index: NodeIndex, inNestedScroll: Bool? = nil
    ) -> NodeIndex? {
        guard let node = nodes[index.raw] else { return nil }
        var inScroll = inNestedScroll
        if inScroll != nil, case .element(let element) = node.kind,
            element.description.classes.contains("spar-scroll")
        {
            // The first scroll view is the modifier's own; any other holds its own targets.
            if inScroll == true { return nil }
            inScroll = true
        }
        switch node.kind {
        case .identified(let identity) where identity == id:
            return index
        case .forEach(let ids):
            if let position = ids.firstIndex(of: id), position < node.children.count {
                return node.children[position]
            }
        default:
            break
        }
        for child in node.children {
            if let found = scrollTarget(id, under: child, inNestedScroll: inScroll) {
                return found
            }
        }
        return nil
    }

    /// Lists the active shortcuts on the root, and listens for keys there while there are any.
    /// The renderer only sends the root the combinations listed.
    func resolveShortcuts() {
        guard shortcutsChanged else { return }
        shortcutsChanged = false
        let names = activeShortcuts(enabledOnly: false).map(\.name)
        let listed = (names + builtinShortcuts.keys.sorted().filter { !names.contains($0) })
            .joined(separator: " ")
        guard listed != publishedShortcuts else { return }
        publishedShortcuts = listed
        builder.setProp(
            .root, key: "data-spar-shortcuts", value: listed.isEmpty ? .null : .string(listed))
        if !listed.isEmpty, rootKeyHandler == nil {
            let handler = HandlerID(nextHandlerID)
            nextHandlerID += 1
            rootKeyHandler = handler
            builder.listen(.root, event: "keydown", handler: handler)
        } else if listed.isEmpty, rootKeyHandler != nil {
            rootKeyHandler = nil
            builder.unlisten(.root, event: "keydown")
        }
    }

    /// Clicks the button whose shortcut a forwarded `keydown` matches.
    private func runShortcut(_ event: EventPayload) {
        guard event.kind == "keydown", let key = event.key else { return }
        let name = shortcutName(key: key, mods: event.mods)
        guard let button = activeShortcuts().first(where: { $0.name == name })?.button else {
            builtinShortcuts[name]?()
            return
        }
        guard
            case .element(let element)? = nodes[button.raw]?.kind,
            let click = element.actions["click"]
        else { return }
        click(EventPayload(kind: "click"))
    }

    // MARK: Focused values

    /// Publishes what a `.focusedSceneValue` writes, owned by its node, suspended while the node
    /// is on a hidden screen of a navigation stack.
    private func publish(_ modifier: FocusedSceneValueModifier, for index: NodeIndex) {
        guard let focusedValues, let ref = ref(to: index) else { return }
        var written = FocusedValues()
        modifier.write(&written)
        focusedValues.publish(written, by: ref, isSuspended: isOnHiddenScreen(index))
    }

    /// Whether a node is inside a navigation stack's hidden screen.
    private func isOnHiddenScreen(_ index: NodeIndex) -> Bool {
        var current = nodes[index.raw]?.parent
        while let ancestor = current, let node = nodes[ancestor.raw] {
            if let modified = node.view as? any ModifiedContentProtocol,
                let screen = modified.viewModifier as? NavigationScreenModifier, screen.isHidden
            {
                return true
            }
            current = node.parent
        }
        return false
    }

    /// After a screen is hidden or shown, suspends or resumes what's inside it: the values it
    /// publishes, and its lifecycle. A screen that's covered disappears, as in SwiftUI, and
    /// appears again when it's uncovered; one built hidden appears when first shown.
    private func screenVisibilityChanged(at index: NodeIndex) {
        var pending = Array((nodes[index.raw]?.children ?? []).reversed())
        while let next = pending.popLast() {
            guard let node = nodes[next.raw] else { continue }
            if case .focusedValue = node.kind, let ref = ref(to: next), let focusedValues {
                focusedValues.setSuspended(isOnHiddenScreen(next), for: ref)
            }
            if let kind = node.lifecycle?.kind, let ref = ref(to: next) {
                let hidden = isOnHiddenScreen(next)
                if hidden && !node.isSuspended {
                    nodes[next.raw]?.isSuspended = true
                    switch kind {
                    case .disappear(let action):
                        lifecycleWork.append(.disappear(action))
                    case .task:
                        node.runningTask?.cancel()
                        nodes[next.raw]?.runningTask = nil
                    case .appear, .change:
                        break
                    }
                } else if !hidden && node.isSuspended {
                    nodes[next.raw]?.isSuspended = false
                    lifecycleWork.append(.appear(ref))
                }
            }
            pending.append(contentsOf: node.children.reversed())
        }
    }

    // MARK: Lifecycle

    /// Runs the lifecycle work the last frame caused: appear actions, task starts and restarts,
    /// and disappear actions, in the order they happened. The runtime calls this right after it
    /// sends each frame, so the elements a view's actions expect are already in the page.
    func runLifecycleWork() {
        while !lifecycleWork.isEmpty {
            let work = lifecycleWork.removeFirst()
            switch work {
            case .changed(let ref):
                if let index = resolve(ref),
                    case .change(_, _, let action)? = nodes[index.raw]?.lifecycle?.kind
                {
                    action()
                }
            case .appear(let ref), .restart(let ref):
                // A node mounted and removed in the same pass never appears.
                guard let index = resolve(ref), let kind = nodes[index.raw]?.lifecycle?.kind
                else { continue }
                let appearedBefore = nodes[index.raw]?.hasAppeared ?? false
                if case .appear = work {
                    nodes[index.raw]?.hasAppeared = true
                }
                switch kind {
                case .appear(let action):
                    if case .appear = work {
                        action()
                    }
                case .task(_, let priority, let action):
                    nodes[index.raw]?.runningTask?.cancel()
                    nodes[index.raw]?.runningTask = Task(priority: priority) { @MainActor in
                        await action()
                    }
                case .change(_, let initial, let action):
                    // The initial action runs when the view first appears, not each time.
                    if case .appear = work, initial, !appearedBefore {
                        action()
                    }
                case .disappear:
                    break
                }
            case .disappear(let action):
                action()
            }
        }
    }

    // MARK: Flexibility

    /// Brings the flexibility classes up to date for the elements whose children or layout
    /// changed, deepest first, going up to each parent only while the result changes.
    func resolveLayout() {
        // Deepest first, and among equals the lowest node, so the ops do not depend on set order.
        // The heap holds an entry per push; the set stays the authority on what is dirty, so an
        // entry for a host that is no longer in it, or that was handled already, is skipped.
        while !layoutDirty.isEmpty {
            var heap = LayoutHeap()
            for host in layoutDirty {
                pushLayout(host, onto: &heap)
            }
            while let entry = heap.pop(counting: &layoutOrderSteps) {
                let host = entry.host
                guard layoutDirty.remove(host) != nil else { continue }
                guard let index = hostIndex[host],
                    case .element(var element) = nodes[index.raw]?.kind
                else { continue }
                // A host that moved since it was queued is queued again at its new depth.
                if let depth = nodes[index.raw]?.depth, depth != entry.depth {
                    layoutDirty.insert(host)
                    heap.push(
                        LayoutHeap.Entry(host: host, depth: depth), counting: &layoutOrderSteps)
                    continue
                }
                let updated = fill(of: index, rule: element.layout)
                if case .grid(let layout) = element.layout {
                    updateGrid(index, layout: layout, element: &element)
                }
                let changed = updated != element.fill
                element.fill = updated
                set(index, kind: .element(element))
                if changed {
                    builder.setClass(host, classes: element.wireClasses)
                }
                // A row owns no box and its flexibility is not its grid's: the grid works out its
                // tracks from the cells, so it is looked at whenever a row's cells change.
                if changed || element.layout == .gridRow,
                    let parent = nodes[index.raw]?.context.hostParent
                {
                    if layoutDirty.insert(parent).inserted {
                        pushLayout(parent, onto: &heap)
                    }
                }
            }
        }
    }

    /// Queues a dirty host, reading its depth once. A host with no node has nothing to resolve.
    private func pushLayout(_ host: NodeID, onto heap: inout LayoutHeap) {
        layoutOrderSteps += 1
        let depth = hostIndex[host].flatMap { nodes[$0.raw]?.depth } ?? -1
        heap.push(LayoutHeap.Entry(host: host, depth: depth), counting: &layoutOrderSteps)
    }

    /// How many depth reads and heap comparisons `resolveLayout` has made, to show that its
    /// cost grows with the dirty hosts times their logarithm and not with their square.
    package private(set) var layoutOrderSteps = 0

    /// The dirty hosts in the order they are resolved: deepest first, then the lowest node.
    private struct LayoutHeap {
        struct Entry {
            var host: NodeID
            var depth: Int
        }

        private var items: [Entry] = []

        private static func before(_ lhs: Entry, _ rhs: Entry) -> Bool {
            lhs.depth != rhs.depth ? lhs.depth > rhs.depth : lhs.host.rawValue < rhs.host.rawValue
        }

        mutating func push(_ entry: Entry, counting steps: inout Int) {
            items.append(entry)
            var child = items.count - 1
            while child > 0 {
                let parent = (child - 1) / 2
                steps += 1
                guard Self.before(items[child], items[parent]) else { break }
                items.swapAt(child, parent)
                child = parent
            }
        }

        mutating func pop(counting steps: inout Int) -> Entry? {
            guard let top = items.first else { return nil }
            let last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var parent = 0
                while true {
                    var best = parent
                    for child in (2 * parent + 1)...(2 * parent + 2) where child < items.count {
                        steps += 1
                        if Self.before(items[child], items[best]) { best = child }
                    }
                    if best == parent { break }
                    items.swapAt(parent, best)
                    parent = best
                }
            }
            return top
        }
    }

    /// A grid's columns and rows, from its cells.
    private struct GridPlan {
        /// Whether each column has a cell that is flexible along the row.
        var columnFlexible: [Bool]
        /// Whether each row has a cell that is flexible down the column.
        var rowFlexible: [Bool]
        /// Each cell's node and its column, for a cell that is in a row and spans one column; a
        /// cell that spans several columns, or is not in a row, belongs to no column and has `nil`.
        var cells: [(node: NodeIndex, column: Int?)]
    }

    /// The columns a cell spans, from the `grid-column-end` its modifier sets.
    private func columnSpan(of element: Element) -> Int {
        guard case .string(let text)? = element.description.styles["grid-column-end"],
            text.hasPrefix("span "), let count = Int(text.dropFirst("span ".count))
        else { return 1 }
        return max(count, 1)
    }

    /// Works out a grid's tracks. The column count is the greatest sum of cell spans over the
    /// rows; a view outside any row is a row of one cell across every column.
    private func gridPlan(of index: NodeIndex) -> GridPlan {
        typealias Cell = (node: NodeIndex, fill: Fill, start: Int, span: Int?)
        var rows: [[Cell]] = []
        var columnCount = 1
        for child in nodes[index.raw]?.children ?? [] {
            for top in topElements(of: child) {
                guard case .element(let element) = nodes[top.raw]?.kind else { continue }
                guard element.layout == .gridRow else {
                    rows.append([(top, element.fill, 0, nil)])
                    continue
                }
                var cells: [Cell] = []
                var column = 0
                for rowChild in nodes[top.raw]?.children ?? [] {
                    for cell in topElements(of: rowChild) {
                        guard case .element(let cellElement) = nodes[cell.raw]?.kind else {
                            continue
                        }
                        let span = columnSpan(of: cellElement)
                        cells.append((cell, cellElement.fill, column, span))
                        column += span
                    }
                }
                columnCount = max(columnCount, column)
                rows.append(cells)
            }
        }
        var columnFlexible = Array(repeating: false, count: columnCount)
        var spanning: [Range<Int>] = []
        for cells in rows {
            for cell in cells where cell.fill.contains(.horizontal) {
                let range = cell.start..<(cell.span.map { cell.start + $0 } ?? columnCount)
                if range.count == 1 {
                    columnFlexible[cell.start] = true
                } else {
                    spanning.append(range)
                }
            }
        }
        // A flexible cell that spans several columns makes the last of them flexible, unless
        // one already is, so the cell can take the space it asks for.
        for range in spanning where !range.contains(where: { columnFlexible[$0] }) {
            columnFlexible[range.upperBound - 1] = true
        }
        return GridPlan(
            columnFlexible: columnFlexible,
            rowFlexible: rows.map { cells in cells.contains { $0.fill.contains(.vertical) } },
            cells: rows.flatMap { cells in cells.map { ($0.node, $0.span == 1 ? $0.start : nil) } })
    }

    /// Sends a grid's track styles and gives its cells the classes that place them by column.
    private func updateGrid(_ index: NodeIndex, layout: GridLayout, element: inout Element) {
        let plan = gridPlan(of: index)
        func tracks(_ flexible: [Bool]) -> PatchBatchBuilder.Value {
            .string(flexible.map { $0 ? "1fr" : "auto" }.joined(separator: " "))
        }
        var sent: [String: PatchBatchBuilder.Value] = [
            "grid-template-columns": tracks(plan.columnFlexible)
        ]
        if !plan.rowFlexible.isEmpty {
            sent["grid-template-rows"] = tracks(plan.rowFlexible)
        }
        for key in Set(element.tracks.keys).union(sent.keys).sorted()
        where element.tracks[key] != sent[key] {
            builder.setStyle(element.host, key: key, value: sent[key] ?? .null)
        }
        element.tracks = sent
        for cell in plan.cells {
            var placement: [String] = []
            if let column = cell.column, column < layout.columnAlignments.count,
                layout.columnAlignments[column] != layout.alignment
            {
                placement = ["spar-grid-col-\(layout.columnAlignments[column])"]
            }
            guard case .element(var cellElement)? = nodes[cell.node.raw]?.kind,
                cellElement.placement != placement
            else { continue }
            cellElement.placement = placement
            set(cell.node, kind: .element(cellElement))
            builder.setClass(cellElement.host, classes: cellElement.wireClasses)
        }
    }

    /// The axes along which an element is flexible, from its rule and its child elements, less
    /// the axes along which it is offered no bound: there it is as large as its content.
    private func fill(of index: NodeIndex, rule: LayoutRule) -> Fill {
        let unbounded = nodes[index.raw]?.context.unbounded ?? []
        return flexibility(of: index, rule: rule).subtracting(unbounded.union(unbounded.shrinking))
    }

    /// The axes along which an element would be flexible offered a bound on each.
    private func flexibility(of index: NodeIndex, rule: LayoutRule) -> Fill {
        var fromChildren: Fill = []
        var hasSpacer = false
        var hasDivider = false
        for child in nodes[index.raw]?.children ?? [] {
            for element in topElements(of: child) {
                guard case .element(let childElement) = nodes[element.raw]?.kind else { continue }
                if childElement.layout == .spacer {
                    hasSpacer = true
                } else if childElement.layout == .divider {
                    hasDivider = true
                } else {
                    fromChildren.formUnion(childElement.fill)
                }
            }
        }
        switch rule {
        case .fixed(let fill):
            return fill
        case .spacer, .divider:
            return []
        case .stack(let axis):
            var fill = fromChildren
            if hasSpacer {
                fill.formUnion(axis == .vertical ? .vertical : .horizontal)
            }
            if hasDivider {
                fill.formUnion(axis == .vertical ? .horizontal : .vertical)
            }
            return fill
        case .wrapper(let forces, let blocks):
            return fromChildren.subtracting(blocks.union(blocks.shrinking)).union(forces)
        case .gridRow:
            return fromChildren
        case .grid:
            let plan = gridPlan(of: index)
            // A grid is compressible if a cell is.
            var fill = fromChildren.intersection(.compressesHorizontally)
            if plan.columnFlexible.contains(true) { fill.insert(.horizontal) }
            if plan.rowFlexible.contains(true) { fill.insert(.vertical) }
            return fill
        }
    }

    /// The nodes of a subtree's top-level elements, in order.
    private func topElements(of index: NodeIndex) -> [NodeIndex] {
        guard let node = nodes[index.raw] else { return [] }
        if case .element = node.kind {
            return [index]
        }
        return node.children.flatMap { topElements(of: $0) }
    }

    // MARK: Conditional modifiers

    private func bodyContext(_ context: Context, content: any View, owner: NodeRef?) -> Context {
        var inner = context
        inner.modifierContents.append(ModifierContent(view: content, owner: owner))
        return inner
    }

    /// Notes the first content node a conditional modifier's body mounts or takes over, so it
    /// can be moved out again when the modifier turns off.
    private func recordContent(_ content: NodeIndex, of owner: NodeRef) {
        guard let ownerIndex = resolve(owner),
            case .conditionalModifier(let isActive, let existing) = nodes[ownerIndex.raw]?.kind,
            existing.flatMap(resolve) == nil
        else { return }
        set(ownerIndex, kind: .conditionalModifier(isActive: isActive, content: ref(to: content)))
    }

    /// Turns a conditional modifier on: mounts its body around the existing content node.
    private func activate(
        _ index: NodeIndex, content: any View, modifier: any ViewModifier, in context: Context
    ) {
        guard let ref = ref(to: index) else { return }
        let before = nextHost(after: index, inside: false)
        if let existing = nodes[index.raw]?.children.first {
            detached[ref] = existing
        }
        nodes[index.raw]?.children = []
        set(index, kind: .conditionalModifier(isActive: true, content: nil))
        let body = evaluateBody(of: modifier, at: index)
        let inner = bodyContext(context, content: content, owner: ref)
        let child = mount(body, parent: index, in: inner, before: before)
        nodes[index.raw]?.children = [child]
        if let adoption = adoptions.removeValue(forKey: ref) {
            update(adoption.node, with: adoption.view, in: adoption.context)
        }
        if let unused = detached.removeValue(forKey: ref) {
            // The body has no placeholder, so the content isn't shown.
            unmount(unused, removingHosts: true)
        }
    }

    /// Turns a conditional modifier off: moves the content node out of the body, removes the
    /// body, and puts the content in its place.
    private func deactivate(
        _ index: NodeIndex, content: any View, contentNode: NodeRef?, in context: Context
    ) {
        let body = nodes[index.raw]?.children.first
        guard let existing = contentNode.flatMap(resolve),
            let oldParent = nodes[existing.raw]?.parent
        else {
            if let body {
                unmount(body, removingHosts: true)
            }
            nodes[index.raw]?.children = []
            set(index, kind: .conditionalModifier(isActive: false, content: nil))
            updateSingleChild(of: index, with: content, in: context)
            if let child = nodes[index.raw]?.children.first {
                set(index, kind: .conditionalModifier(isActive: false, content: ref(to: child)))
            }
            return
        }
        nodes[oldParent.raw]?.children.removeAll { $0 == existing }
        // Move the content's elements out before removing the body, since removing an element
        // removes everything inside it.
        let before = body.flatMap(firstHost(of:)) ?? nextHost(after: index, inside: false)
        for host in hosts(of: existing) {
            builder.insert(host, into: context.hostParent, before: before)
        }
        if let oldParent = nodes[existing.raw]?.context.hostParent {
            layoutDirty.insert(oldParent)
        }
        layoutDirty.insert(context.hostParent)
        if let body {
            unmount(body, removingHosts: true)
        }
        attach(existing, to: index, hostParent: context.hostParent)
        nodes[index.raw]?.children = [existing]
        set(index, kind: .conditionalModifier(isActive: false, content: ref(to: existing)))
        update(existing, with: content, in: context)
    }

    /// Gives a moved node its new parent, and fixes the depths and element parents recorded
    /// in its subtree.
    private func attach(_ index: NodeIndex, to parent: NodeIndex, hostParent: NodeID) {
        nodes[index.raw]?.parent = parent
        let depth = (nodes[parent.raw]?.depth ?? 0) + 1
        reposition(index, depth: depth, hostParent: hostParent)
    }

    private func reposition(_ index: NodeIndex, depth: Int, hostParent: NodeID?) {
        guard let node = nodes[index.raw] else { return }
        nodes[index.raw]?.depth = depth
        if let hostParent {
            nodes[index.raw]?.context.hostParent = hostParent
        }
        // Below an element, the element parents are inside the moved subtree and unchanged.
        let below: NodeID? = if case .element = node.kind { nil } else { hostParent }
        for child in node.children {
            reposition(child, depth: depth + 1, hostParent: below)
        }
    }

    // MARK: Identity diagnostics

    /// Reports a `ForEach` whose ids differ between two reads of the same data, which means
    /// they are made fresh each time they are read.
    private func checkIDsAreStable(
        _ first: [AnyHashable], _ second: [AnyHashable], at index: NodeIndex
    ) {
        guard first != second, nodes[index.raw]?.warnedUnstableIdentity == false else { return }
        nodes[index.raw]?.warnedUnstableIdentity = true
        warn(
            "\(forEachName(index)) has ids that change each time they are read, so every update "
                + "replaces its items and their state; use ids stored in the data")
    }

    /// Reports a `ForEach` that replaced every item on several updates in a row, keeping the
    /// item count: the sign of ids created during `body`.
    private func checkForChurn(
        _ index: NodeIndex, oldIDs: [AnyHashable], newIDs: Set<AnyHashable>, count: Int
    ) {
        guard let node = nodes[index.raw] else { return }
        let churned = !oldIDs.isEmpty && oldIDs.count == count && newIDs.isDisjoint(with: oldIDs)
        let streak = churned ? node.churnStreak + 1 : 0
        nodes[index.raw]?.churnStreak = streak
        guard streak >= Self.churnThreshold, !node.warnedUnstableIdentity else { return }
        nodes[index.raw]?.warnedUnstableIdentity = true
        warn(
            "\(forEachName(index)) replaced every item on \(streak) updates in a row; its ids "
                + "are probably unstable (for example, ids created in body)")
    }

    private static let churnThreshold = 3

    /// "ForEach in <the nearest composite view above it>".
    private func forEachName(_ index: NodeIndex) -> String {
        var current = nodes[index.raw]?.parent
        while let ancestor = current, let node = nodes[ancestor.raw] {
            if case .composite = node.kind {
                return "ForEach in \(type(of: node.view))"
            }
            current = node.parent
        }
        return "ForEach at the root"
    }

    // MARK: Unmounting

    private func unmount(_ index: NodeIndex, removingHosts: Bool, slot: Slot? = nil) {
        if removingHosts, segment != nil, startLeaving(index, slot: slot) {
            return
        }
        if removingHosts {
            // An open dialog is closed before it goes, so the page returns the focus to where it
            // was before the dialog opened.
            for dialog in openDialogs.reversed() where isInside(dialog, index) {
                if case .element(let element)? = nodes[dialog.raw]?.kind {
                    builder.call(element.host, method: "close")
                }
            }
            // The same for a popover, which also gives the focus back when it hides.
            for popover in openPopovers.reversed() where isInside(popover, index) {
                if case .element(let element)? = nodes[popover.raw]?.kind {
                    builder.call(element.host, method: "hidePopover")
                }
            }
            let removed = hosts(of: index)
            for host in removed {
                builder.remove(host)
            }
            if !removed.isEmpty, let hostParent = nodes[index.raw]?.context.hostParent {
                layoutDirty.insert(hostParent)
            }
        }
        release(index)
    }

    /// Frees a subtree's nodes, handlers, state and dependencies. The renderer forgets
    /// descendants of a removed element by itself, so no ops are needed below the top.
    private func release(_ index: NodeIndex) {
        guard let node = nodes[index.raw] else { return }
        if let ref = ref(to: index), let record = leavingNodes.removeValue(forKey: ref) {
            for host in record.waiting {
                leaving[host] = nil
            }
        }
        if case .element(let element) = node.kind {
            for handler in element.handlers.values {
                handlers[handler] = nil
            }
            hostIndex[element.host] = nil
            releaseLeaving(inside: element.host)
            layoutDirty.remove(element.host)
            if element.description.kind == "dialog" {
                openDialogs.removeAll { $0 == index }
                shortcutsChanged = true
            }
            if element.description.isPopover {
                openPopovers.removeAll { $0 == index }
            }
            if element.shortcut != nil {
                shortcutsChanged = true
            }
        }
        node.runningTask?.cancel()
        if let ref = ref(to: index) {
            // The pointer can't leave a view that is gone, nor a drag leave a destination that
            // is, so each is told here, after the frame.
            if let leave = hovers.remove(ref) {
                lifecycleWork.append(.disappear { leave(false) })
            }
            if let leave = drags.remove(ref) {
                lifecycleWork.append(.disappear(leave))
            }
        }
        if case .focusedValue = node.kind, let ref = ref(to: index) {
            focusedValues?.withdraw(ref)
        }
        if case .disappear(let action)? = node.lifecycle?.kind, !node.isSuspended {
            lifecycleWork.append(.disappear(action))
        }
        for box in node.stateBoxes {
            (box as? any PersistentStateBox)?.onWrite = nil
            stateNames[ObjectIdentifier(box)] = nil
            stateOwners[ObjectIdentifier(box)] = nil
        }
        forgetDependencies(of: index)
        if let ref = ref(to: index) {
            dirty.remove(ref)
            deferred.remove(ref)
            renderReasons[ref] = nil
            renderStats[ref] = nil
        }
        for child in node.children {
            release(child)
        }
        nodes[index.raw] = nil
        generations[index.raw] &+= 1
        freeSlots.append(index.raw)
    }

    // MARK: Inspection

    /// Starts the render counts over.
    func resetRenderCounts() {
        renderStats = [:]
    }

    /// The tree of views, custom modifiers and elements, with structural nodes (tuples,
    /// conditionals, `ForEach`, built-in modifiers) folded into their parents.
    func inspect() -> [InspectedNode] {
        guard let root else { return [] }
        return inspected(root)
    }

    private func inspected(_ index: NodeIndex) -> [InspectedNode] {
        guard let node = nodes[index.raw] else { return [] }
        let children = node.children.flatMap { inspected($0) }
        let kind: InspectedNode.Kind
        var element: UInt64?
        switch node.kind {
        case .composite:
            kind = .view
        case .conditionalModifier:
            kind = .modifier
        case .modifier where customModifier(of: node.view) != nil:
            kind = .modifier
        case .element(let described):
            kind = .element
            element = described.host.rawValue
        default:
            return children
        }
        let ref = ref(to: index)
        let stats = ref.flatMap { renderStats[$0] } ?? RenderStats()
        let name =
            kind == .modifier
            ? customModifier(of: node.view).map { typeName(of: $0) } ?? typeName(of: node.view)
            : typeName(of: node.view)
        return [
            InspectedNode(
                id: ref.map { "\($0.index).\($0.generation)" } ?? "",
                name: name, kind: kind, element: element, renders: stats.count,
                lastPass: stats.lastPass, reasons: stats.reasons,
                states: node.readStates.compactMap { id in
                    stateNames[id].map { "\(stateOwners[id] ?? "?").\($0)" }
                }.sorted(),
                environment: node.readKeys.map { environmentName($0) }.sorted(),
                children: children)
        ]
    }

    /// The modifier of a modified view, when it's one an app wrote, with a body of its own.
    private func customModifier(of view: any View) -> (any ViewModifier)? {
        guard var modifier = (view as? any ModifiedContentProtocol)?.viewModifier else {
            return nil
        }
        while let conditional = modifier as? any ConditionalModifierProtocol {
            modifier = conditional.wrappedModifier
        }
        let builtin =
            modifier is any BuiltinModifier || modifier is any EnvironmentWriting
            || modifier is LifecycleModifier || modifier is FocusedSceneValueModifier
            || modifier is any AnimationModifierProtocol || modifier is TransitionModifier
            || modifier is IdentityModifier
        return builtin ? nil : modifier
    }

    private func environmentName(_ keyPath: AnyKeyPath) -> String {
        EnvironmentValues.name(of: keyPath)
    }

    /// A type's name without its generic arguments: `Button`, not `Button<Text>`.
    private func typeName(of value: Any) -> String {
        let name = "\(type(of: value))"
        return name.firstIndex(of: "<").map { String(name[..<$0]) } ?? name
    }

    // MARK: Runtime-owned elements

    /// Creates an element the runtime itself owns, outside the view tree, and appends it to the
    /// root; the graph inspector's panel is one.
    func createOwnedElement(kind: String) -> NodeID {
        let host = nextNode()
        builder.create(host, kind: kind)
        builder.insert(host, into: .root)
        ownedElements.append((host, kind))
        return host
    }

    /// Sets a property of a runtime-owned element.
    func setOwnedProperty(_ host: NodeID, key: String, value: PatchBatchBuilder.Value) {
        ownedProperties[host, default: [:]][key] = value
        builder.setProp(host, key: key, value: value)
    }

    /// Forwards an event on a runtime-owned element to `action`.
    func listen(
        toOwned host: NodeID, _ event: String, action: @escaping @MainActor (EventPayload) -> Void
    ) {
        let handler = HandlerID(nextHandlerID)
        nextHandlerID += 1
        rootHandlers[handler] = action
        ownedHandlers[host, default: []].append(handler)
        ownedListens[host, default: []].append((event, handler))
        builder.listen(host, event: event, handler: handler)
    }

    /// Removes a runtime-owned element and forgets its listeners.
    func removeOwned(_ host: NodeID) {
        for handler in ownedHandlers.removeValue(forKey: host) ?? [] {
            rootHandlers[handler] = nil
        }
        ownedElements.removeAll { $0.host == host }
        ownedProperties[host] = nil
        ownedListens[host] = nil
        builder.remove(host)
    }

    // MARK: Animation

    /// Emits the ops `work` causes in an animated segment of the frame, scoped to the
    /// subtree of `scope`, then returns to the segment around it.
    private func animating(_ animation: Animation, scope: NodeID, _ work: () -> Void) {
        let previous = segment
        let next = Segment(scope: scope, animation: animation)
        if previous != next {
            emit(next)
        }
        segment = next
        work()
        segment = previous
        if previous != next {
            emit(previous)
        }
    }

    private func emit(_ segment: Segment?) {
        builder.animate(
            segment?.scope ?? .null, duration: segment?.animation.duration,
            bounce: segment?.animation.bounce)
    }

    /// Starts a node leaving instead of removing it, in an animated segment: its elements play
    /// their exit transitions, and the node is kept, frozen, until the page reports them left.
    /// Returns `false` for a node that is removed at once.
    private func startLeaving(_ index: NodeIndex, slot: Slot?) -> Bool {
        let elements = hosts(of: index)
        guard !elements.isEmpty, let ref = ref(to: index),
            // A dialog or popover in the page's top layer closes at once.
            !openDialogs.contains(where: { isInside($0, index) }),
            !openPopovers.contains(where: { isInside($0, index) })
        else { return false }
        for host in elements {
            builder.leave(host)
            leaving[host] = ref
        }
        leavingNodes[ref] = Leaving(node: index, slot: slot, waiting: Set(elements))
        nodes[index.raw]?.parent = nil
        if let hostParent = nodes[index.raw]?.context.hostParent {
            layoutDirty.insert(hostParent)
        }
        return true
    }

    /// Whether a node is in a subtree that is leaving.
    private func isLeaving(_ index: NodeIndex) -> Bool {
        guard !leavingNodes.isEmpty else { return false }
        var top = index
        while let parent = nodes[top.raw]?.parent {
            top = parent
        }
        return ref(to: top).map { leavingNodes[$0] != nil } ?? false
    }

    /// Brings back a node still leaving from `slot`, if one of the same type is, in place of
    /// mounting `view`: its elements return to the page and the node renders `view`, keeping
    /// its state.
    private func revive(
        _ view: any View, slot: Slot, parent: NodeIndex, in context: Context, before: NodeID
    ) -> NodeIndex? {
        guard
            let (ref, record) = leavingNodes.first(where: { entry in
                entry.value.slot == slot
                    && nodes[entry.value.node.raw].map { type(of: $0.view) == type(of: view) }
                        == true
            })
        else { return nil }
        leavingNodes[ref] = nil
        for host in hosts(of: record.node) {
            leaving[host] = nil
            builder.insert(host, into: context.hostParent, before: before)
        }
        attach(record.node, to: parent, hostParent: context.hostParent)
        layoutDirty.insert(context.hostParent)
        // It didn't follow its dependencies while it was leaving, so all of it renders again.
        markDirty(record.node)
        update(record.node, with: view, in: context, forced: true)
        return record.node
    }

    private func markDirty(_ index: NodeIndex) {
        guard let node = nodes[index.raw] else { return }
        if let ref = ref(to: index) {
            dirty.insert(ref)
        }
        for child in node.children {
            markDirty(child)
        }
    }

    /// Frees the nodes whose elements the page reports have finished leaving, once all of a
    /// node's elements have.
    func finishLeaving(_ elements: [NodeID]) {
        for host in elements {
            guard let ref = leaving.removeValue(forKey: host), var record = leavingNodes[ref]
            else { continue }
            record.waiting.remove(host)
            guard record.waiting.isEmpty else {
                leavingNodes[ref] = record
                continue
            }
            leavingNodes[ref] = nil
            for element in hosts(of: record.node) {
                builder.remove(element)
            }
            if let hostParent = nodes[record.node.raw]?.context.hostParent {
                layoutDirty.insert(hostParent)
            }
            release(record.node)
        }
    }

    /// Frees the leaving nodes inside an element being freed: the page forgets them with it.
    private func releaseLeaving(inside host: NodeID) {
        guard !leavingNodes.isEmpty else { return }
        let orphans = leavingNodes.values.filter {
            nodes[$0.node.raw]?.context.hostParent == host
        }
        for orphan in orphans {
            release(orphan.node)
        }
    }

    /// Warns, once, that a popover's content renders several elements: the popover points at the
    /// last of them, which is rarely the one meant.
    private func warnIfPopoverHasSeveralAnchors(_ parts: NodeIndex) {
        let anchors = hosts(of: parts).filter { host in
            guard let index = hostIndex[host], case .element(let element)? = nodes[index.raw]?.kind
            else { return false }
            return !element.description.isPopover
        }
        let message =
            "popover needs content that renders one element to point at; it points at the last of \(anchors.count). Wrap the content in a stack"
        if anchors.count > 1, warnedRenderings.insert(message).inserted {
            warn(message)
        }
    }

    /// Warns, in development, about a drop destination that has neither an accessibility label
    /// nor any text: the keyboard's drag announces each place by one or the other.
    private func warnIfUnnamed(dropDestination index: NodeIndex) {
        guard diagnostics == .development, let host = hosts(of: index).first,
            let element = hostIndex[host],
            case .element(let rendered)? = nodes[element.raw]?.kind,
            rendered.description.attributes["aria-label"] == nil, !hasText(element)
        else { return }
        let message =
            "dropDestination has no accessibility label and no text, so the keyboard can't name it; give it accessibilityLabel(_:)"
        if warnedRenderings.insert(message).inserted {
            warn(message)
        }
    }

    /// Whether any element of a subtree shows text.
    private func hasText(_ index: NodeIndex) -> Bool {
        guard let node = nodes[index.raw] else { return false }
        if case .element(let element) = node.kind, let text = element.description.text,
            !text.isEmpty
        {
            return true
        }
        return node.children.contains { hasText($0) }
    }

    /// Takes a modifier's attributes and handlers off its content, which renders more than one
    /// element: an attribute such as a label on several siblings would be wrong, and so would a
    /// drag that could start from any of them.
    private func rejectAttributes(of effect: ModifierEffect, at index: NodeIndex) {
        let names = effect.attributes.keys.sorted()
        // A modifier that adds only handlers is named by the events it listens for.
        let named = names.isEmpty ? effect.actions.keys.sorted() : names
        let message =
            "\(named.joined(separator: ", ")) needs content that renders one element; ignoring it. Wrap the content in a stack"
        if warnedRenderings.insert(message).inserted {
            warn(message)
        }
        nodes[index.raw]?.attributesRejected = true
        for host in hosts(of: index) {
            guard let elementIndex = hostIndex[host],
                case .element(var element)? = nodes[elementIndex.raw]?.kind
            else { continue }
            var removed = names
            if let help = effect.attributes["data-spar-help"],
                element.description.attributes["aria-description"] == help
            {
                removed.append("aria-description")
            }
            if effect.attributes["aria-label"] != nil,
                case .string(let role)? = element.description.attributes["role"],
                role == addedLabelRole(for: element.description)
            {
                removed.append("role")
            }
            for name in removed where element.description.attributes[name] != nil {
                element.description.attributes[name] = nil
                builder.setProp(host, key: name, value: .null)
            }
            set(elementIndex, kind: .element(element))
            if !effect.actions.isEmpty {
                var kept = element.modifierActions
                for event in effect.actions.keys {
                    kept[event] = nil
                }
                bindActions(element.actions, modifierActions: kept, to: elementIndex)
            }
        }
    }

    // MARK: Positions

    /// The top-level elements of a subtree, in order.
    func hosts(of index: NodeIndex) -> [NodeID] {
        guard let node = nodes[index.raw] else { return [] }
        if case .element(let element) = node.kind {
            return [element.host]
        }
        return node.children.flatMap { hosts(of: $0) }
    }

    private func firstHost(of index: NodeIndex) -> NodeID? {
        guard let node = nodes[index.raw] else { return nil }
        if case .element(let element) = node.kind {
            return element.host
        }
        for child in node.children {
            if let host = firstHost(of: child) {
                return host
            }
        }
        return nil
    }

    /// The first element after a node's position in its host element, or ``NodeID/null`` when
    /// nothing follows. With `inside`, the position is the end of the node's own children.
    private func nextHost(after index: NodeIndex, inside: Bool) -> NodeID {
        if inside, let node = nodes[index.raw], case .element = node.kind {
            return .null
        }
        var current = index
        while let node = nodes[current.raw], let parent = node.parent,
            let parentNode = nodes[parent.raw]
        {
            if case .element = parentNode.kind {
                return .null
            }
            if let position = parentNode.children.firstIndex(of: current) {
                for sibling in parentNode.children[(position + 1)...] {
                    if let host = firstHost(of: sibling) {
                        return host
                    }
                }
            }
            current = parent
        }
        return .null
    }

    // MARK: Storage

    private func allocate(_ node: Node) -> NodeIndex {
        if let slot = freeSlots.popLast() {
            nodes[slot] = node
            return NodeIndex(raw: slot)
        }
        nodes.append(node)
        generations.append(0)
        return NodeIndex(raw: nodes.count - 1)
    }

    private func ref(to index: NodeIndex) -> NodeRef? {
        guard nodes[index.raw] != nil else { return nil }
        return NodeRef(index: index.raw, generation: generations[index.raw])
    }

    private func resolve(_ ref: NodeRef) -> NodeIndex? {
        guard ref.index < nodes.count, nodes[ref.index] != nil,
            generations[ref.index] == ref.generation
        else { return nil }
        return NodeIndex(raw: ref.index)
    }

    private func depth(of ref: NodeRef) -> Int {
        resolve(ref).flatMap { nodes[$0.raw]?.depth } ?? 0
    }

    private func set(_ index: NodeIndex, kind: Kind) {
        nodes[index.raw]?.kind = kind
    }

    private func nextNode() -> NodeID {
        defer { nextNodeID += 1 }
        return NodeID(nextNodeID)
    }
}
