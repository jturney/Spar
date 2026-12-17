import Observation

/// Encodes and decodes navigation paths; the runtime supplies one, so the core needs no JSON.
@MainActor
package protocol PathCoding {
    func encode<Value: Encodable>(_ value: Value) -> String?
    func decode<Value: Decodable>(_ type: Value.Type, from text: String) -> Value?
}

/// The window's (or page's) navigation history: every path its stack has shown, and where the
/// user is now. Back and forward move through it; the browser's buttons do too.
///
/// One ``NavigationStack`` per window takes part, the first to appear. Stacks nested in it, or
/// beside it, navigate without history.
@MainActor
@Observable
public final class NavigationHistory {
    /// The encoded paths, oldest first.
    package private(set) var entries: [String] = []
    /// The entry shown now.
    package private(set) var index = 0

    /// Whether there is an entry before the current one.
    public var canGoBack: Bool { index > 0 }
    /// Whether there is an entry after the current one.
    public var canGoForward: Bool { index + 1 < entries.count }
    /// Whether a stack takes part, so there's history to move through at all.
    public private(set) var hasStack = false

    @ObservationIgnored package var coding: (any PathCoding)?
    /// Called when an entry is added or the first one is set: the page's URL and the entry's
    /// index, for a host that mirrors history into the page.
    @ObservationIgnored package var onPush: ((_ fragment: String, _ index: Int) -> Void)?
    @ObservationIgnored package var onReplace: ((_ fragment: String, _ index: Int) -> Void)?
    /// Receives a warning, for a link the app can't read.
    @ObservationIgnored package var onWarning: ((String) -> Void)?
    /// The page's location fragment when the app started, for a deep link.
    @ObservationIgnored package var initialFragment = ""

    @ObservationIgnored private var owner: AnyHashable?
    @ObservationIgnored private var apply: ((String) -> Bool)?
    /// Set while history itself is changing the path, so the change isn't recorded as a step.
    @ObservationIgnored private var restoring = false

    package init() {}

    /// Makes a stack the history's own, unless one already is. A deep link in the initial
    /// fragment is applied to it.
    package func attach(owner: AnyHashable, current: String, apply: @escaping (String) -> Bool) {
        guard self.owner == nil else { return }
        self.owner = owner
        self.apply = apply
        hasStack = true
        var start = current
        if let linked = Self.path(fromFragment: initialFragment), linked != current {
            restoring = true
            if apply(linked) {
                start = linked
            } else {
                restoring = false
                print("[Spar] warning: ignoring a link to a path this app can't read: \(linked)")
            }
        }
        entries = [start]
        index = 0
        onReplace?(Self.fragment(for: start), 0)
    }

    /// Gives up a stack's place, when it disappears.
    package func detach(owner: AnyHashable) {
        guard self.owner == owner else { return }
        self.owner = nil
        apply = nil
        hasStack = false
    }

    /// Records the path a stack now shows: a new entry after the current one, which drops any
    /// entries ahead of it, unless the change came from history itself.
    package func record(owner: AnyHashable, path: String) {
        guard self.owner == owner, !entries.isEmpty else { return }
        if restoring {
            restoring = false
            return
        }
        guard path != entries[index] else { return }
        entries = Array(entries[...index]) + [path]
        index += 1
        onPush?(Self.fragment(for: path), index)
    }

    /// Shows the entry before the current one.
    public func back() {
        go(to: index - 1)
    }

    /// Shows the entry after the current one.
    public func forward() {
        go(to: index + 1)
    }

    /// Follows a fragment the browser moved to on its own, such as one typed into the address
    /// bar: the path it holds is shown and becomes the entry after the current one, dropping any
    /// entries ahead. The browser has already made its entry, so the page isn't asked for another;
    /// the entry is told its index, so going back to it later restores this path. A fragment
    /// that holds no path, or one this app can't read, is warned about once, the screen stays, and
    /// the page's entry is given the current path's URL again.
    package func navigate(toFragment fragment: String) {
        guard let apply, !entries.isEmpty else { return }
        guard let linked = Self.path(fromFragment: fragment) else {
            // The page's own root, or no path at all: nothing to show.
            onReplace?(Self.fragment(for: entries[index]), index)
            return
        }
        if linked == entries[index] {
            onReplace?(Self.fragment(for: linked), index)
            return
        }
        restoring = true
        guard apply(linked) else {
            restoring = false
            onWarning?("ignoring a link to a path this app can't read: \(linked)")
            onReplace?(Self.fragment(for: entries[index]), index)
            return
        }
        // The stack shows the path, though a path equal to what it had shows no change, which
        // never calls `record`.
        restoring = false
        entries = Array(entries[...index]) + [linked]
        index += 1
        onReplace?(Self.fragment(for: linked), index)
    }

    /// Shows an entry by its index, as the browser's buttons ask.
    package func go(to target: Int) {
        guard entries.indices.contains(target), target != index, let apply else { return }
        index = target
        restoring = true
        if !apply(entries[target]) {
            restoring = false
        }
    }

    /// The URL fragment for an encoded path: `#/` and the path, percent-encoded where URLs need it.
    package static func fragment(for path: String) -> String {
        var out = "#/"
        for byte in path.utf8 {
            let kept =
                (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte)
                || (0x61...0x7A).contains(byte)
                || Array("-._~!$&'()*+,;=:@/?[]{}".utf8).contains(byte)
            if kept {
                out.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                let hex = Array("0123456789ABCDEF".utf8)
                out += "%"
                out.unicodeScalars.append(Unicode.Scalar(hex[Int(byte >> 4)]))
                out.unicodeScalars.append(Unicode.Scalar(hex[Int(byte & 0xF)]))
            }
        }
        return out
    }

    /// The encoded path in a fragment, or `nil` when it has none.
    package static func path(fromFragment fragment: String) -> String? {
        guard fragment.hasPrefix("#/"), fragment.count > 2 else { return nil }
        var bytes: [UInt8] = []
        var utf8 = Array(fragment.utf8.dropFirst(2))[...]
        while let byte = utf8.popFirst() {
            if byte == UInt8(ascii: "%"), utf8.count >= 2,
                let value = UInt8(String(decoding: utf8.prefix(2), as: UTF8.self), radix: 16)
            {
                bytes.append(value)
                utf8 = utf8.dropFirst(2)
            } else {
                bytes.append(byte)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Pushes a value onto the nearest ``NavigationStack``, for ``NavigationLink``.
package struct NavigationPushAction: Sendable {
    package let push: @MainActor @Sendable (AnyHashable) -> Void
}

private struct NavigationPushKey: EnvironmentKey {
    static let defaultValue = NavigationPushAction { value in
        print("[Spar] warning: a NavigationLink to \(value.base) isn't inside a NavigationStack")
    }
}

private struct NavigationHistoryKey: EnvironmentKey {
    static let defaultValue: NavigationHistory? = nil
}

extension EnvironmentValues {
    package var navigationPush: NavigationPushAction {
        get { self[NavigationPushKey.self] }
        set { self[NavigationPushKey.self] = newValue }
    }

    /// The navigation history of the view's window or page, which the runtime provides.
    public var navigationHistory: NavigationHistory? {
        get { self[NavigationHistoryKey.self] }
        set { self[NavigationHistoryKey.self] = newValue }
    }
}

/// Identifies one mounted stack to its history.
@MainActor
private final class StackToken {}

/// Screens in a stack, shown one at a time, and moved through by changing a path.
///
/// ```swift
/// @State private var path: [Route] = []
///
/// NavigationStack(path: $path) {
///     RecordList(model: model)
/// } destination: { route in
///     switch route {
///     case .record(let id): RecordView(id: id)
///     case .history(let id): HistoryView(id: id)
///     }
/// }
/// ```
///
/// The path is the app's own `Codable` data: saving it, restoring it and deep-linking to it are
/// ordinary value operations. Every screen on the path stays mounted, hidden below the top one,
/// so going back finds it as it was; a screen that leaves the path is gone.
///
/// A screen is shown only while it is on top, and its lifecycle follows, as in SwiftUI: `onAppear` and
/// `task` run when it is first shown, `onDisappear` runs and `task` is cancelled when a push covers
/// it, and uncovering it runs `onAppear` and starts `task` again. A screen built hidden, as the
/// lower screens of a deep link are, runs none of them until it is first shown.
public struct NavigationStack<Value: Hashable & Codable, Root: View, Destination: View>: View {
    private let path: Binding<[Value]>
    private let root: Root
    private let destination: @MainActor (Value) -> Destination
    @Environment(\.navigationHistory) private var history
    @State private var token = StackToken()

    /// Creates a stack.
    ///
    /// - Parameters:
    ///   - path: The values of the screens pushed on top of the root, bottom first.
    ///   - root: The screen at the bottom, shown when the path is empty.
    ///   - destination: The screen for a value on the path.
    public init(
        path: Binding<[Value]>, @ViewBuilder root: () -> Root,
        @ViewBuilder destination: @escaping @MainActor (Value) -> Destination
    ) {
        self.path = path
        self.root = root()
        self.destination = destination
    }

    private struct Screen: Identifiable {
        struct ID: Hashable {
            let position: Int
            let value: Value
        }

        let id: ID
    }

    /// Screens are identified by position and value, so one that leaves the path is unmounted.
    public var body: some View {
        let values = path.wrappedValue
        let screens = values.enumerated().map {
            Screen(id: .init(position: $0.offset, value: $0.element))
        }
        let path = path
        let history = history
        let owner = AnyHashable(ObjectIdentifier(token))
        VStack(alignment: .leading, spacing: 0) {
            root.modifier(NavigationScreenModifier(isHidden: !values.isEmpty))
            ForEach(screens) { screen in
                destination(screen.id.value)
                    .modifier(
                        NavigationScreenModifier(isHidden: screen.id.position != values.count - 1))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(
            \.navigationPush,
            NavigationPushAction { pushed in
                guard let value = pushed.base as? Value else {
                    print(
                        "[Spar] warning: a NavigationLink to \(pushed.base) is in a stack of \(Value.self)"
                    )
                    return
                }
                path.wrappedValue.append(value)
            }
        )
        .onAppear {
            guard let history, let coding = history.coding,
                let current = coding.encode(path.wrappedValue)
            else { return }
            history.attach(owner: owner, current: current) { text in
                guard let restored = coding.decode([Value].self, from: text) else { return false }
                path.wrappedValue = restored
                return true
            }
        }
        .onDisappear { history?.detach(owner: owner) }
        .onChange(of: values) {
            if let history, let encoded = history.coding?.encode(values) {
                history.record(owner: owner, path: encoded)
            }
        }
    }
}

/// Hides a screen of a ``NavigationStack`` that isn't on top. Package-internal: it hides by
/// taking the screen out of layout, which only a stack's screens should do.
package struct NavigationScreenModifier: ViewModifier, Equatable {
    package let isHidden: Bool

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// A button that pushes a value onto the nearest ``NavigationStack``.
///
/// ```swift
/// NavigationLink("History", value: Route.history(record.id))
/// ```
///
/// A value of a type the stack doesn't hold reports a warning and does nothing.
public struct NavigationLink<Label: View, Value: Hashable & Codable>: View {
    private let value: Value
    private let label: Label
    @Environment(\.navigationPush) private var push

    /// A link with a label of your own.
    public init(value: Value, @ViewBuilder label: () -> Label) {
        self.value = value
        self.label = label()
    }

    /// The link's button.
    public var body: some View {
        let value = value
        let push = push
        Button(action: { push.push(AnyHashable(value)) }) { label }
    }
}

extension NavigationLink where Label == Text {
    /// A link with a text label.
    public init(_ title: String, value: Value) {
        self.init(value: value) { Text(title) }
    }
}

private struct NavigationTitleKey: FocusedValueKey { typealias Value = String }

extension FocusedValues {
    /// The title the top screen asks for, published by ``View/navigationTitle(_:)``.
    package var navigationTitle: String? {
        get { self[NavigationTitleKey.self] }
        set { self[NavigationTitleKey.self] = newValue }
    }
}

extension View {
    /// Titles the window (on desktop) or the document (in the browser) while this view is
    /// mounted. In a ``NavigationStack``, the top screen's title wins.
    public func navigationTitle(_ title: String) -> ModifiedContent<Self, FocusedSceneValueModifier>
    {
        focusedSceneValue(\.navigationTitle, title)
    }
}

/// A sidebar beside a detail area, the usual layout of a desktop app's window.
///
/// ```swift
/// NavigationSplitView {
///     RecordList(model: model)
/// } detail: {
///     NavigationStack(path: $path) { Overview() } destination: { route in ... }
/// }
/// ```
///
/// The split fills the space it's offered. The sidebar has the design system's sidebar width and
/// the detail takes the rest; each scrolls on its own. On desktop the sidebar is translucent,
/// showing the window's vibrancy; in the browser it has the surface color.
public struct NavigationSplitView<Sidebar: View, Detail: View>: View {
    package let sidebar: Sidebar
    package let detail: Detail

    /// Creates a split view.
    public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        self.sidebar = sidebar()
        self.detail = detail()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// One column of a ``NavigationSplitView``. Package-internal: the split view makes them.
package struct SplitColumn<Content: View>: View {
    package enum Role: Sendable {
        case sidebar, detail
    }

    package let role: Role
    package let content: Content

    package init(role: Role, content: Content) {
        self.role = role
        self.content = content
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}
