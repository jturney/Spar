extension View {
    /// Limits the lines of text in this view, ending a text that is cut with an ellipsis.
    ///
    /// The limit reaches every ``Text`` below this view, and the nearest one wins. `nil`, the
    /// default, has no limit, and so undoes a limit from further out. A limit of zero or less is
    /// ignored, with a warning in development.
    ///
    /// A limited text in an ``HStack`` is as wide as its content while there is room. When the
    /// stack's children do not fit, limited texts give up width, down to nothing, and nothing
    /// else shrinks. A limited text is never flexible: it does not take leftover space. When a
    /// text is cut, hovering it shows the full text.
    public func lineLimit(_ limit: Int?) -> ModifiedContent<Self, LineLimitModifier> {
        modifier(LineLimitModifier(limit: limit))
    }

    /// Sets how the lines of a text that wraps are aligned with each other.
    ///
    /// The alignment reaches every ``Text`` below this view. It only shows when a text wraps to
    /// more than one line, since a text is as wide as its longest line.
    public func multilineTextAlignment(
        _ alignment: TextAlignment
    ) -> ModifiedContent<Self, TextAlignmentModifier> {
        modifier(TextAlignmentModifier(alignment: alignment))
    }
}

/// How the lines of a text that wraps line up, for ``View/multilineTextAlignment(_:)``.
public enum TextAlignment: Hashable, Sendable {
    /// The reading direction's start edge.
    case leading
    /// The middle.
    case center
    /// The reading direction's end edge.
    case trailing
}

/// Limits the lines of the text below. Apply it with ``View/lineLimit(_:)``.
public struct LineLimitModifier: ViewModifier, Equatable {
    /// The limit as given, before it is checked.
    package let limit: Int?

    package init(limit: Int?) {
        self.limit = limit
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Aligns the lines of the text below. Apply it with ``View/multilineTextAlignment(_:)``.
public struct TextAlignmentModifier: ViewModifier, Equatable {
    /// The alignment.
    package let alignment: TextAlignment

    package init(alignment: TextAlignment) {
        self.alignment = alignment
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}
