// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// Text: one string, or runs of styled text joined with `+`.
///
/// ```swift
/// Text("A note with a ") + Text("bold").bold() + Text(" word")
/// ```
///
/// The modifiers that return `Text`, such as ``bold()``, ``font(_:)`` and
/// ``foregroundStyle(_:)``, style every run of the text they are called on, except where a run
/// already has its own value for that style: the modifier closest to a run wins. Text can also
/// come from an `AttributedString`, with its emphasis, code, strikethrough and links; see
/// ``init(_:)-(AttributedString)``.
public struct Text: View, Equatable {
    /// The runs, in order; always at least one.
    package var runs: [TextRun]

    /// The text to show, every run's text joined.
    package var content: String { runs.map(\.content).joined() }

    /// Creates a text view.
    public init(_ content: String) {
        self.runs = [TextRun(content: content)]
    }

    package init(runs: [TextRun]) {
        self.runs = runs.isEmpty ? [TextRun(content: "")] : runs
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// How views in a ``VStack`` line up horizontally.
public enum HorizontalAlignment: Hashable, Sendable {
    /// Along the leading edge.
    case leading
    /// Centered.
    case center
    /// Along the trailing edge.
    case trailing
}

/// How views in an ``HStack`` line up vertically.
public enum VerticalAlignment: Hashable, Sendable {
    /// Along the top edge.
    case top
    /// Centered.
    case center
    /// Along the bottom edge.
    case bottom
}

/// Views arranged in a vertical line.
public struct VStack<Content: View>: View {
    /// How the children line up horizontally.
    package let alignment: HorizontalAlignment
    /// The space between children in points, or `nil` for the design system's default.
    package let spacing: Double?
    /// The children.
    package let content: Content

    /// Creates a vertical stack.
    ///
    /// - Parameters:
    ///   - alignment: How the children line up horizontally.
    ///   - spacing: The space between children in points, or `nil` for the default spacing.
    ///   - content: The children.
    public init(
        alignment: HorizontalAlignment = .center, spacing: Double? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// Views arranged in a horizontal line.
public struct HStack<Content: View>: View {
    /// How the children line up vertically.
    package let alignment: VerticalAlignment
    /// The space between children in points, or `nil` for the design system's default.
    package let spacing: Double?
    /// The children.
    package let content: Content

    /// Creates a horizontal stack.
    ///
    /// - Parameters:
    ///   - alignment: How the children line up vertically.
    ///   - spacing: The space between children in points, or `nil` for the default spacing.
    ///   - content: The children.
    public init(
        alignment: VerticalAlignment = .center, spacing: Double? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// Flexible space that grows along the axis of its stack.
public struct Spacer: View, Equatable {
    /// The smallest size the spacer takes, or `nil` for none.
    package let minLength: Double?

    /// Creates a spacer.
    ///
    /// - Parameter minLength: The smallest size the spacer takes, in points.
    public init(minLength: Double? = nil) {
        self.minLength = minLength
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A control that runs an action when activated.
public struct Button<Label: View>: View {
    /// What the button shows.
    package let label: Label
    /// What the button does.
    package let action: @MainActor () -> Void
    /// The button's purpose, if it has a special one.
    package let role: ButtonRole?

    /// Creates a button with a custom label.
    ///
    /// - Parameters:
    ///   - role: The button's purpose, which sets how it looks; see ``ButtonRole``.
    ///   - action: What the button does.
    ///   - label: What the button shows.
    public init(
        role: ButtonRole? = nil, action: @escaping @MainActor () -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.role = role
        self.action = action
        self.label = label()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension Button where Label == Text {
    /// Creates a button with a text label.
    public init(
        _ title: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void
    ) {
        self.init(role: role, action: action) { Text(title) }
    }
}

/// A control that opens a web address in the browser when the user activates it.
///
/// ```swift
/// Link("Documentation", destination: docsAddress)
/// ```
///
/// A link renders as a real anchor that opens a new tab or window, so the browser itself performs
/// the click. That works where ``OpenURLAction`` may not: a browser lets a page open a tab only
/// soon after the user's click, and a server's answer can arrive too late. In a desktop app the
/// click goes to the user's default browser or mail app, and the app's window stays where it is.
///
/// - A link opens `http`, `https` and `mailto` addresses, the schemes ``OpenURLAction`` opens in a
///   browser. For any other scheme, a link shows its label, does nothing when activated, and
///   writes one warning for the scheme.
/// - A link disabled with `.disabled(true)` shows its label, does nothing when activated, and says
///   so to assistive technology.
/// - A link does not call the action in `@Environment(\.openURL)`, and so an app's own `openURL`
///   value doesn't change what it does: that would send the click through Swift and lose the
///   fresh click that lets the browser open the address. Use a ``Button`` that calls `openURL`
///   when the app needs to decide what an address does.
public struct Link<Label: View>: View {
    /// What the link shows.
    package let label: Label
    /// Where the link goes.
    package let destination: URL

    /// Creates a link with a custom label.
    ///
    /// - Parameters:
    ///   - destination: The address to open.
    ///   - label: What the link shows.
    public init(destination: URL, @ViewBuilder label: () -> Label) {
        self.destination = destination
        self.label = label()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension Link where Label == Text {
    /// Creates a link with a text label.
    ///
    /// - Parameters:
    ///   - title: The text the link shows.
    ///   - destination: The address to open.
    public init(_ title: String, destination: URL) {
        self.init(destination: destination) { Text(title) }
    }
}

/// A control that switches a value on and off.
public struct Toggle: View {
    /// What the toggle controls, shown next to it.
    package let title: String
    /// The value the toggle reads and writes.
    package let isOn: Binding<Bool>

    /// Creates a toggle.
    public init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self.isOn = isOn
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A single-line field for editing text.
public struct TextField: View {
    /// The hint shown while the field is empty.
    package let prompt: String
    /// The value the field reads and writes.
    package let text: Binding<String>
    /// What the field holds, which a browser's autofill reads.
    package let contentType: TextContentType

    /// Creates a text field.
    ///
    /// - Parameters:
    ///   - prompt: The hint shown while the field is empty.
    ///   - text: The value the field reads and writes.
    ///   - contentType: What the field holds, such as ``TextContentType/username``, so a
    ///     password manager in a browser can recognize it. The desktop web views ignore it.
    public init(
        _ prompt: String, text: Binding<String>, contentType: TextContentType = .none
    ) {
        self.prompt = prompt
        self.text = text
        self.contentType = contentType
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// One view per element of a collection, each identified by an id from its element.
///
/// The id, not the position, is each child's identity, so inserting, moving or removing
/// elements keeps the state of the others.
public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content: View>: View {
    /// The elements.
    package let data: Data
    /// Where each element's id comes from.
    package let id: KeyPath<Data.Element, ID>
    /// Builds the view for one element.
    package let content: @MainActor (Data.Element) -> Content
    /// Whether every item may be replaced at once in normal use, as in a window onto a long
    /// list that jumps or re-sorts, so the runtime doesn't take that for unstable ids.
    package var replacesItemsFreely = false

    /// Creates views for a collection, identifying each element by the value at a key path.
    ///
    /// - Parameters:
    ///   - data: The elements.
    ///   - id: The key path to each element's id. Ids must be unique and stable across updates.
    ///   - content: Builds the view for one element.
    public init(
        _ data: Data, id: KeyPath<Data.Element, ID>,
        @ViewBuilder content: @escaping @MainActor (Data.Element) -> Content
    ) {
        self.data = data
        self.id = id
        self.content = content
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension ForEach where Data.Element: Identifiable, ID == Data.Element.ID {
    /// Creates views for a collection of identifiable elements.
    public init(
        _ data: Data, @ViewBuilder content: @escaping @MainActor (Data.Element) -> Content
    ) {
        self.init(data, id: \.id, content: content)
    }
}
