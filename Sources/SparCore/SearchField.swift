/// Where a ``SearchField`` made by ``View/searchable(text:placement:prompt:debounce:onSubmit:)``
/// goes.
///
/// Spar has no hoisting, so the field is always part of the view that is modified: its first row.
/// The placement decides how the field is drawn.
public struct SearchFieldPlacement: Hashable, Sendable {
    /// The class suffix of the placement.
    package let name: String

    private init(_ name: String) {
        self.name = name
    }

    /// The first row of the modified view. Inside a split view's sidebar column the field is
    /// drawn as the sidebar's.
    public static let automatic = SearchFieldPlacement("automatic")
    /// A field of a toolbar's width. Until a toolbar can take it, it is the first row of the
    /// modified view, like ``automatic``.
    public static let toolbar = SearchFieldPlacement("toolbar")
    /// The first row of the modified view, drawn as a sidebar's field.
    public static let sidebar = SearchFieldPlacement("sidebar")
}

/// A field for entering a search: a text field with a magnifier and a button that clears it.
///
/// ```swift
/// SearchField("Search files", text: $query, debounce: .milliseconds(250))
/// ```
///
/// It is a text field in every way that matters to the app: the binding is written as the user
/// types, and the focus works as it does for ``TextField``. The clear button shows only while the
/// field has text; clearing writes the empty string like any other edit, and so does Escape in a
/// field that has text. Enter calls `onSubmit` with the text.
///
/// With a `debounce`, the page holds what the user types until they have paused for that long,
/// and until they press Enter, leave the field or do anything else the app hears of. The text
/// on screen is never delayed: only how often the binding is written, and so how often the app
/// and, over a network, the server do work. A desktop or Wasm app that filters locally can keep
/// the default of no delay; over a server, 200 to 300 milliseconds keeps a typist well under the
/// server's message limit.
public struct SearchField: View {
    /// The hint shown while the field is empty, and the field's accessible name.
    package let prompt: String
    /// The text the field reads and writes.
    package let text: Binding<String>
    /// How long the field's text must be still before the binding is written.
    package let debounce: Duration
    /// What to do with the text when the user presses Enter.
    package let onSubmit: (@MainActor (String) -> Void)?
    /// How the field is drawn.
    package var placement: SearchFieldPlacement = .automatic

    /// Creates a search field.
    ///
    /// - Parameters:
    ///   - prompt: The hint shown while the field is empty, and the field's accessible name.
    ///     An empty prompt is replaced by "Search".
    ///   - text: The text the field reads and writes.
    ///   - debounce: How long the text must be still before the binding is written. The default
    ///     writes it on every keystroke.
    ///   - onSubmit: What to do with the text when the user presses Enter. Any text typed
    ///     before it has been written to the binding first.
    public init(
        _ prompt: String = "Search", text: Binding<String>, debounce: Duration = .zero,
        onSubmit: (@MainActor (String) -> Void)? = nil
    ) {
        self.prompt = prompt.isEmpty ? "Search" : prompt
        self.text = text
        self.debounce = debounce
        self.onSubmit = onSubmit
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }

    /// The debounce in whole milliseconds; zero for none or a negative time.
    package var debounceMilliseconds: Int {
        let parts = debounce.components
        let milliseconds = Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
        guard milliseconds.isFinite, milliseconds > 0 else { return 0 }
        return Int(min(milliseconds, Double(Int32.max)).rounded())
    }
}

/// One of the elements inside a search field: its magnifier, its input or its clear button.
package struct SearchFieldPart: View {
    package enum Kind: Sendable { case input, clear }

    package let kind: Kind
    /// The search field, for its input.
    package let field: SearchField

    package init(kind: Kind, field: SearchField) {
        self.kind = kind
        self.field = field
    }

    package var body: Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Adds a search field as the first row of this view.
    ///
    /// There is no hoisting, so the field is part of the view it modifies: put `searchable` on
    /// the column it belongs in, such as the sidebar of a split view. This does not merge into a
    /// toolbar: to put a field in a toolbar, make a ``SearchField`` one of its items.
    ///
    /// - Parameters:
    ///   - text: The text the field reads and writes.
    ///   - placement: How the field is drawn.
    ///   - prompt: The hint shown while the field is empty.
    ///   - debounce: How long the text must be still before the binding is written.
    ///   - onSubmit: What to do with the text when the user presses Enter.
    public func searchable(
        text: Binding<String>, placement: SearchFieldPlacement = .automatic,
        prompt: String = "Search", debounce: Duration = .zero,
        onSubmit: (@MainActor (String) -> Void)? = nil
    ) -> some View {
        var field = SearchField(prompt, text: text, debounce: debounce, onSubmit: onSubmit)
        field.placement = placement
        return VStack(alignment: .leading) {
            field
            self
        }
    }
}
