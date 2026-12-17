// Package-only access to the structure of views, for SparRuntime. Apps never see these.

// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

extension View {
    /// Whether this is a primitive view, one the runtime renders directly.
    package var isPrimitive: Bool { Body.self == Never.self }

    /// The body of a composite view, type-erased so the runtime can walk any view.
    package var erasedBody: any View { body }
}

/// A view made of a fixed sequence of children.
@MainActor
package protocol TupleViewProtocol {
    var childViews: [any View] { get }
}

extension TupleView: TupleViewProtocol {
    package var childViews: [any View] {
        var views: [any View] = []
        for child in repeat each content {
            views.append(child)
        }
        return views
    }
}

/// A view that shows one of two branches.
@MainActor
package protocol ConditionalViewProtocol {
    var activeBranch: (isTrue: Bool, view: any View) { get }
}

extension ConditionalView: ConditionalViewProtocol {
    package var activeBranch: (isTrue: Bool, view: any View) {
        switch storage {
        case .trueContent(let view): (true, view)
        case .falseContent(let view): (false, view)
        }
    }
}

/// A view that may be absent.
@MainActor
package protocol OptionalViewProtocol {
    var wrappedView: (any View)? { get }
}

extension Optional: OptionalViewProtocol where Wrapped: View {
    package var wrappedView: (any View)? { self }
}

/// A view with one child per element, each identified by an id.
@MainActor
package protocol ForEachProtocol {
    var identifiedViews: [(id: AnyHashable, view: any View)] { get }
    /// The ids alone, read again without building the views.
    var identifiers: [AnyHashable] { get }
    /// Whether every item may be replaced at once in normal use.
    var replacesItemsFreely: Bool { get }
}

extension ForEach {
    /// Marks this `ForEach` as a window onto longer data, whose items may all change at once in
    /// normal use, as when the window jumps or the data re-sorts; the runtime doesn't warn about
    /// that as it would about unstable ids.
    package func replacingItemsFreely() -> Self {
        var copy = self
        copy.replacesItemsFreely = true
        return copy
    }
}

extension ForEach: ForEachProtocol {
    package var identifiedViews: [(id: AnyHashable, view: any View)] {
        data.map { element in (AnyHashable(element[keyPath: id]), content(element)) }
    }

    package var identifiers: [AnyHashable] {
        data.map { AnyHashable($0[keyPath: id]) }
    }
}

/// A view with a modifier applied.
@MainActor
package protocol ModifiedContentProtocol {
    var contentView: any View { get }
    var viewModifier: any ViewModifier { get }
}

extension ModifiedContent: ModifiedContentProtocol {
    package var contentView: any View { content }
    package var viewModifier: any ViewModifier { modifier }
}

/// The placeholder for modified content inside a custom modifier's body.
@MainActor
package protocol ViewModifierContentProtocol {}

extension ViewModifierContent: ViewModifierContentProtocol {}

/// A modifier the runtime applies itself, rather than by evaluating a body.
@MainActor
package protocol BuiltinModifier {}

extension FontModifier: BuiltinModifier {}
extension ForegroundStyleModifier: BuiltinModifier {}
extension GroupBoxSurfaceModifier: BuiltinModifier {}
extension SectionModifier: BuiltinModifier {}
extension BackgroundStyleModifier: BuiltinModifier {}
extension GridCellColumnsModifier: BuiltinModifier {}
extension ButtonStyleModifier: BuiltinModifier {}
extension DisabledModifier: BuiltinModifier {}
extension KeyboardShortcutModifier: BuiltinModifier {}
extension FocusedModifier: BuiltinModifier {}
extension NavigationScreenModifier: BuiltinModifier {}
extension OpacityModifier: BuiltinModifier {}
extension CornerRadiusModifier: BuiltinModifier {}
extension ClipShapeModifier: BuiltinModifier {}
extension BorderModifier: BuiltinModifier {}
extension TintModifier: BuiltinModifier {}
extension LineLimitModifier: BuiltinModifier {}
extension TextAlignmentModifier: BuiltinModifier {}
extension AccessibilityLabelModifier: BuiltinModifier {}
extension AccessibilityHintModifier: BuiltinModifier {}
extension AccessibilityValueModifier: BuiltinModifier {}
extension AccessibilityHiddenModifier: BuiltinModifier {}
extension HelpModifier: BuiltinModifier {}
extension DraggableModifier: BuiltinModifier {}
extension DropDestinationModifier: BuiltinModifier {}
extension HoverModifier: BuiltinModifier {}
extension TapGestureModifier: BuiltinModifier {}
extension SubmitModifier: BuiltinModifier {}
extension HoverEffectModifier: BuiltinModifier {}
extension ToolbarFrameModifier: BuiltinModifier {}

/// A modifier that is applied only while it is active.
@MainActor
package protocol ConditionalModifierProtocol {
    var wrappedModifier: any ViewModifier { get }
    var isActive: Bool { get }
}

extension ConditionalModifier: ConditionalModifierProtocol {
    package var wrappedModifier: any ViewModifier { modifier }
}

extension ViewModifier {
    /// The body of a custom modifier, with the placeholder standing for the modified content.
    package var erasedBody: any View { body(content: ViewModifierContent<Self>()) }
}

/// The direction a stack lays out its children.
package enum StackAxis: Sendable {
    case vertical, horizontal
}

/// A ``VStack`` or ``HStack``.
@MainActor
package protocol StackProtocol {
    var axis: StackAxis { get }
    /// The alignment across the axis: `leading`, `center`, `trailing`, `top` or `bottom`.
    var crossAlignment: String { get }
    var stackSpacing: Double? { get }
    var stackContent: any View { get }
}

extension VStack: StackProtocol {
    package var axis: StackAxis { .vertical }
    package var crossAlignment: String {
        switch alignment {
        case .leading: "leading"
        case .center: "center"
        case .trailing: "trailing"
        }
    }
    package var stackSpacing: Double? { spacing }
    package var stackContent: any View { content }
}

extension HStack: StackProtocol {
    package var axis: StackAxis { .horizontal }
    package var crossAlignment: String {
        switch alignment {
        case .top: "top"
        case .center: "center"
        case .bottom: "bottom"
        }
    }
    package var stackSpacing: Double? { spacing }
    package var stackContent: any View { content }
}

/// A ``Button`` of any label type, or an alert's button.
@MainActor
package protocol ButtonProtocol {
    var labelView: any View { get }
    var buttonAction: @MainActor () -> Void { get }
    var buttonRole: ButtonRole? { get }
    /// Whether the button has the focus when its dialog opens.
    var isDefaultButton: Bool { get }
}

extension Button: ButtonProtocol {
    package var labelView: any View { label }
    package var buttonAction: @MainActor () -> Void { action }
    package var buttonRole: ButtonRole? { role }
    package var isDefaultButton: Bool { false }
}

extension AlertButton: ButtonProtocol {
    package var labelView: any View { label }
    package var buttonAction: @MainActor () -> Void { action }
    package var buttonRole: ButtonRole? { role }
    package var isDefaultButton: Bool { isDefault }
}

/// A ``Link`` of any label type.
@MainActor
package protocol LinkProtocol {
    var labelView: any View { get }
    /// The address the link goes to.
    var linkDestination: URL { get }
}

extension Link: LinkProtocol {
    package var labelView: any View { label }
    package var linkDestination: URL { destination }
}

/// A ``MeasuredBox`` of any content type.
@MainActor
package protocol MeasuredBoxProtocol {
    var resizeAction: @MainActor (Size) -> Void { get }
    var measuredContent: any View { get }
}

extension MeasuredBox: MeasuredBoxProtocol {
    package var resizeAction: @MainActor (Size) -> Void { onResize }
    package var measuredContent: any View { content }
}

/// The primitive behind `ExtensionView`: a slot for an instance of an extension's element,
/// with its input as JSON text.
package struct ExtensionSlot: View {
    /// The element, `<extension id>/<element>`.
    package let element: String
    /// The input's JSON text.
    package let input: String
    /// Receives each status the page reports: `loading`, `ready`, or `failed: <reason>`.
    package let onStatus: @MainActor (String) -> Void
    /// Receives the JSON text of each event the instance sends.
    package let onEvent: @MainActor (String) -> Void

    package init(
        element: String, input: String, onStatus: @escaping @MainActor (String) -> Void,
        onEvent: @escaping @MainActor (String) -> Void
    ) {
        self.element = element
        self.input = input
        self.onStatus = onStatus
        self.onEvent = onEvent
    }

    package var body: Never { primitiveBody(of: Self.self) }
}

/// A ``PresentationDialog`` of any content type.
@MainActor
package protocol PresentationDialogProtocol {
    var dialogKind: PresentationDialog<EmptyView>.Kind { get }
    var dialogLabel: String? { get }
    var cancelAction: @MainActor () -> Void { get }
    var dialogContent: any View { get }
}

extension PresentationDialog: PresentationDialogProtocol {
    package var dialogKind: PresentationDialog<EmptyView>.Kind {
        switch kind {
        case .sheet: .sheet
        case .alert: .alert
        }
    }
    package var dialogLabel: String? { label }
    package var cancelAction: @MainActor () -> Void { onCancel }
    package var dialogContent: any View { content }
}

// MARK: Scenes and commands

extension Scene {
    /// The body of a composite scene, type-erased so the host can walk any scene.
    package var erasedSceneBody: any Scene { body }
    /// Whether this is a primitive scene, one the host handles directly.
    package var isPrimitiveScene: Bool { Body.self == Never.self }
}

/// Several scenes.
@MainActor
package protocol TupleSceneProtocol {
    var childScenes: [any Scene] { get }
}

extension TupleScene: TupleSceneProtocol {
    package var childScenes: [any Scene] {
        var scenes: [any Scene] = []
        for child in repeat each content {
            scenes.append(child)
        }
        return scenes
    }
}

/// A ``WindowGroup`` of any content type.
@MainActor
package protocol WindowGroupProtocol {
    var groupID: String { get }
    var groupTitle: String { get }
    var groupValueType: Any.Type? { get }
    /// The view for a window: for a group with values, `nil` when the value has the wrong type.
    func makeView(for value: AnyHashable?) -> (any View)?
}

extension WindowGroup: WindowGroupProtocol {
    package var groupID: String { id }
    package var groupTitle: String { title }
    package var groupValueType: Any.Type? { valueType }
    package func makeView(for value: AnyHashable?) -> (any View)? { makeContent(value) }
}

/// A ``MenuBarExtra`` of any content type.
@MainActor
package protocol MenuBarExtraProtocol {
    var extraTitle: String { get }
    var extraImage: String { get }
    /// Whether the app wants the item in the menu bar now; reads the app's state.
    var extraIsInserted: Bool { get }
    func makeExtraView() -> any View
}

extension MenuBarExtra: MenuBarExtraProtocol {
    package var extraTitle: String { title }
    package var extraImage: String { image }
    package var extraIsInserted: Bool { isInserted.wrappedValue }
    package func makeExtraView() -> any View { makeContent() }
}

/// A ``Settings`` scene of any content type.
@MainActor
package protocol SettingsSceneProtocol {
    func makeSettingsView() -> any View
}

extension Settings: SettingsSceneProtocol {
    package func makeSettingsView() -> any View { makeContent() }
}

#if !os(WASI)
    /// Where a remote window group's server is.
    package enum RemoteServerSource {
        /// A server at a fixed address.
        case fixed(URL)
        /// A closure that starts or finds the server, given a new secret, and returns its
        /// address.
        case closure(@MainActor (_ secret: String) async throws -> URL)
    }

    /// A `RemoteWindowGroup`, which SparApp declares and the native hosts show, read here so
    /// `SceneContents` can find it without seeing the hosts.
    @MainActor
    package protocol RemoteWindowGroupProtocol {
        /// The windows' title until the page sets one; `nil` for the app's name.
        var remoteTitle: String? { get }
        /// The origins the windows may load besides the server's.
        var remoteAllowedNavigation: [String] { get }
        /// Where the server is.
        var remoteServer: RemoteServerSource { get }
    }
#endif

/// A scene with a handler that runs when the app quits.
@MainActor
package protocol OnQuitSceneProtocol {
    var baseScene: any Scene { get }
    var quitTimeout: Duration { get }
    var quitAction: @MainActor () async -> Void { get }
}

extension OnQuitScene: OnQuitSceneProtocol {
    package var baseScene: any Scene { base }
    package var quitTimeout: Duration { timeout }
    package var quitAction: @MainActor () async -> Void { action }
}

/// A scene with commands added.
@MainActor
package protocol CommandsSceneProtocol {
    var baseScene: any Scene { get }
    func makeCommands() -> any Commands
}

/// A scene whose browser menu bar is shown or not.
@MainActor
package protocol BrowserMenuBarSceneProtocol {
    var baseScene: any Scene { get }
    var menuBarVisibility: Visibility { get }
}

extension BrowserMenuBarScene: BrowserMenuBarSceneProtocol {
    package var baseScene: any Scene { base }
    package var menuBarVisibility: Visibility { visibility }
}

/// A scene whose windows open at a size of the app's choosing.
@MainActor
package protocol DefaultSizeSceneProtocol {
    var baseScene: any Scene { get }
    var defaultWindowSize: Size { get }
}

extension DefaultSizeScene: DefaultSizeSceneProtocol {
    package var baseScene: any Scene { base }
    package var defaultWindowSize: Size { size }
}

extension CommandsScene: CommandsSceneProtocol {
    package var baseScene: any Scene { base }
    package func makeCommands() -> any Commands { content() }
}

extension Commands {
    /// The body of composite commands, type-erased.
    package var erasedCommandsBody: any Commands { body }
    /// Whether these are primitive commands.
    package var isPrimitiveCommands: Bool { Body.self == Never.self }
}

/// Several groups of commands.
@MainActor
package protocol TupleCommandsProtocol {
    var childCommands: [any Commands] { get }
}

extension TupleCommands: TupleCommandsProtocol {
    package var childCommands: [any Commands] {
        var commands: [any Commands] = []
        for child in repeat each content {
            commands.append(child)
        }
        return commands
    }
}

/// A ``CommandMenu`` of any content type.
@MainActor
package protocol CommandMenuProtocol {
    var menuName: String { get }
    var menuContent: any View { get }
}

extension CommandMenu: CommandMenuProtocol {
    package var menuName: String { name }
    package var menuContent: any View { content }
}

/// A ``CommandGroup`` of any content type.
@MainActor
package protocol CommandGroupProtocol {
    var groupPlacement: CommandGroupPlacement { get }
    var groupPosition: CommandGroup<EmptyView>.Position { get }
    var groupContent: any View { get }
}

extension CommandGroup: CommandGroupProtocol {
    package var groupPlacement: CommandGroupPlacement { placement }
    package var groupPosition: CommandGroup<EmptyView>.Position {
        switch position {
        case .before: .before
        case .after: .after
        case .replacing: .replacing
        }
    }
    package var groupContent: any View { content }
}

/// A ``NavigationSplitView`` of any content types.
@MainActor
package protocol SplitViewProtocol {
    /// The two columns, as one view.
    var columns: any View { get }
}

extension NavigationSplitView: SplitViewProtocol {
    package var columns: any View {
        TupleView(
            SplitColumn(role: .sidebar, content: sidebar),
            SplitColumn(role: .detail, content: detail))
    }
}

/// A ``SplitColumn`` of any content type.
@MainActor
package protocol SplitColumnProtocol {
    var columnRole: SplitColumn<EmptyView>.Role { get }
    var columnContent: any View { get }
}

extension SplitColumn: SplitColumnProtocol {
    package var columnRole: SplitColumn<EmptyView>.Role {
        switch role {
        case .sidebar: .sidebar
        case .detail: .detail
        }
    }
    package var columnContent: any View { content }
}
