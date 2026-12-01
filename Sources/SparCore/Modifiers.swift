/// Changes how a view looks or behaves, applied with ``View/modifier(_:)``.
///
/// A modifier written in an app describes its result in ``body(content:)``, where `content`
/// stands for the view being modified:
///
/// ```swift
/// struct Card: ViewModifier {
///     func body(content: Content) -> some View {
///         VStack { content }
///     }
/// }
/// ```
///
/// Built-in modifiers such as ``FontModifier`` have a body of type `Never`; the runtime turns
/// them into styles on the modified view rather than extra nodes.
@MainActor
public protocol ViewModifier {
    /// The type of view the modifier produces.
    associatedtype Body: View

    /// The placeholder for the view being modified.
    typealias Content = ViewModifierContent<Self>

    /// Describes the modified view in terms of `content`.
    @ViewBuilder func body(content: Content) -> Body
}

/// The view being modified, as seen from inside ``ViewModifier/body(content:)``.
public struct ViewModifierContent<Modifier: ViewModifier>: View {
    package init() {}

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A view with a modifier applied.
public struct ModifiedContent<Content: View, Modifier: ViewModifier>: View {
    /// The view being modified.
    package let content: Content
    /// The modifier.
    package let modifier: Modifier

    /// Creates a view with a modifier applied.
    public init(content: Content, modifier: Modifier) {
        self.content = content
        self.modifier = modifier
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Applies a modifier to this view.
    public func modifier<Modifier: ViewModifier>(
        _ modifier: Modifier
    ) -> ModifiedContent<Self, Modifier> {
        ModifiedContent(content: self, modifier: modifier)
    }

    /// Applies a modifier to this view only while `isActive` is true, keeping the view's
    /// identity either way.
    ///
    /// ```swift
    /// Text(row.name)
    ///     .modifier(Highlight(), when: row.isSelected)
    /// ```
    ///
    /// Turning the modifier on or off never remounts the view, so its state, and the state of
    /// everything inside it, survives. The modifier's own `@State` is kept while it is off.
    ///
    /// There is deliberately no `.if { }` that transforms the view with a closure: the two
    /// branches of such a closure are different views, so switching between them would remount
    /// the view and lose its state.
    public func modifier<Modifier: ViewModifier>(
        _ modifier: Modifier, when isActive: Bool
    ) -> ModifiedContent<Self, ConditionalModifier<Modifier>> {
        self.modifier(ConditionalModifier(modifier: modifier, isActive: isActive))
    }

    /// Sets the font of text in this view.
    public func font(_ font: Font) -> ModifiedContent<Self, FontModifier> {
        modifier(FontModifier(font: font))
    }

    /// Sets the color of text in this view from the design system: secondary for subtitles and
    /// captions, positive and negative for signed changes, accent for text that acts, or
    /// destructive for a warning.
    ///
    /// ```swift
    /// Text("↑ $504 since last month")
    ///     .foregroundStyle(.positive)
    /// ```
    ///
    /// Every style meets WCAG AA contrast on the theme's backgrounds in light and dark mode. Pair
    /// a positive or negative color with a sign or an arrow, so the color never carries the
    /// meaning alone.
    ///
    /// On a button in the bordered or borderless style, set on the button or on a view around it,
    /// it colors the label. A button with a fill, which is the default and prominent styles and a
    /// destructive button in them, keeps its label color, since the text colors are not made to
    /// read on a fill.
    public func foregroundStyle(_ style: ForegroundStyle) -> ModifiedContent<
        Self, ForegroundStyleModifier
    > {
        modifier(ForegroundStyleModifier(style: style))
    }
}

/// A text color from the design system, for ``View/foregroundStyle(_:)``.
///
/// Styles name design tokens rather than colors, so they follow the theme and its color scheme.
public struct ForegroundStyle: Hashable, Sendable {
    package enum Name: String, Sendable {
        case primary, secondary, positive, negative, accent, destructive
    }

    package let name: Name

    package init(_ name: Name) {
        self.name = name
    }

    /// The text color, as running text has; it undoes a style from further out.
    public static let primary = ForegroundStyle(.primary)
    /// The color for subtitles, captions and other secondary information.
    public static let secondary = ForegroundStyle(.secondary)
    /// The color for a change for the better, such as a rise in revenue.
    public static let positive = ForegroundStyle(.positive)
    /// The color for a change for the worse, such as a fall in revenue.
    public static let negative = ForegroundStyle(.negative)
    /// The color for text that acts or points somewhere, such as a link-like label.
    public static let accent = ForegroundStyle(.accent)
    /// The color for text that warns of a destructive action or reports an error.
    public static let destructive = ForegroundStyle(.destructive)
}

/// Sets the color of text in the modified view. Apply it with ``View/foregroundStyle(_:)``.
public struct ForegroundStyleModifier: ViewModifier, Equatable {
    /// The style to apply.
    package let style: ForegroundStyle

    package init(style: ForegroundStyle) {
        self.style = style
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Sets the font of text in the modified view. Apply it with ``View/font(_:)``.
public struct FontModifier: ViewModifier, Equatable {
    /// The font to apply.
    package let font: Font

    package init(font: Font) {
        self.font = font
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// A modifier applied only while it is active. Apply it with ``View/modifier(_:when:)``.
public struct ConditionalModifier<Wrapped: ViewModifier>: ViewModifier {
    /// The modifier applied while active.
    package let modifier: Wrapped
    /// Whether the modifier is applied.
    package let isActive: Bool

    package init(modifier: Wrapped, isActive: Bool) {
        self.modifier = modifier
        self.isActive = isActive
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// A font from the design system's type scale.
///
/// Fonts name design tokens rather than sizes, so the whole type scale can be tuned in one place.
public struct Font: Hashable, Sendable {
    package enum Style: String, Sendable {
        case largeTitle, title, headline, body, caption
    }

    package var style: Style
    package var monospacedDigits = false

    package init(style: Style) {
        self.style = style
    }

    /// The largest style, for the main title of a screen.
    public static let largeTitle = Font(style: .largeTitle)
    /// The style for section and card titles.
    public static let title = Font(style: .title)
    /// The style for emphasized labels and row titles.
    public static let headline = Font(style: .headline)
    /// The default style for running text and controls.
    public static let body = Font(style: .body)
    /// The style for secondary information and annotations.
    public static let caption = Font(style: .caption)

    /// This font with tabular figures, so digits line up in columns.
    public func monospacedDigit() -> Font {
        var font = self
        font.monospacedDigits = true
        return font
    }
}
