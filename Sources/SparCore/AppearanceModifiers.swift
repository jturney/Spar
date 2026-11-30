extension View {
    /// Sets how opaque this view is, from `0` (invisible) to `1` (the default).
    ///
    /// A value outside that range is clamped, with a warning in development. The view stays in
    /// the accessibility tree and the focus order at any opacity; to remove it, leave it out with
    /// `if`, or use ``View/accessibilityHidden(_:)``. A change of opacity is not animated.
    public func opacity(_ value: Double) -> ModifiedContent<Self, OpacityModifier> {
        modifier(OpacityModifier(value: value))
    }

    /// Rounds the corners of this view's box and clips what is inside it to the rounded shape.
    ///
    /// The radius is a design token, not a number of points. The clip also cuts a focus ring
    /// on a child that sits flush with the edge.
    public func cornerRadius(_ radius: CornerRadius) -> ModifiedContent<Self, CornerRadiusModifier>
    {
        modifier(CornerRadiusModifier(radius: radius))
    }

    /// Clips this view to a shape.
    public func clipShape(_ shape: ClipShape) -> ModifiedContent<Self, ClipShapeModifier> {
        modifier(ClipShapeModifier(shape: shape))
    }

    /// Draws a border, one design-token wide, inside this view's box.
    ///
    /// The border is an inset outline, so it never changes the view's size. A control that has
    /// keyboard focus shows its focus ring in place of the border.
    public func border(_ style: BorderStyle = .divider) -> ModifiedContent<Self, BorderModifier> {
        modifier(BorderModifier(style: style))
    }

    /// Sets the accent color the controls in this view use.
    ///
    /// Buttons, switches and the other controls that draw in the accent color take the tint
    /// instead; text on a tinted control keeps its contrast.
    public func tint(_ style: TintStyle) -> ModifiedContent<Self, TintModifier> {
        modifier(TintModifier(style: style))
    }
}

/// A corner radius from the design system, for ``View/cornerRadius(_:)`` and
/// ``ClipShape/rect(cornerRadius:)``.
public struct CornerRadius: Hashable, Sendable {
    package enum Name: String, Sendable {
        case none, small = "sm", medium = "md", large = "lg"
    }

    package let name: Name

    package init(_ name: Name) {
        self.name = name
    }

    /// Square corners.
    public static let none = CornerRadius(.none)
    /// The radius of small elements such as tags.
    public static let small = CornerRadius(.small)
    /// The radius of controls.
    public static let medium = CornerRadius(.medium)
    /// The radius of cards and panels.
    public static let large = CornerRadius(.large)
}

/// A shape to clip a view to, for ``View/clipShape(_:)``.
public struct ClipShape: Hashable, Sendable {
    package enum Name: Hashable, Sendable {
        case rect(CornerRadius.Name)
        case circle
        case capsule
    }

    package let name: Name

    package init(_ name: Name) {
        self.name = name
    }

    /// The view's box, with rounded corners if `cornerRadius` is not ``CornerRadius/none``.
    public static func rect(cornerRadius: CornerRadius = .none) -> ClipShape {
        ClipShape(.rect(cornerRadius.name))
    }

    /// An ellipse inscribed in the box: a circle for a square view.
    public static let circle = ClipShape(.circle)
    /// A box with fully rounded ends.
    public static let capsule = ClipShape(.capsule)
}

/// A border color from the design system, for ``View/border(_:)``.
public struct BorderStyle: Hashable, Sendable {
    package enum Name: String, Sendable {
        case divider, field, accent, destructive
    }

    package let name: Name

    package init(_ name: Name) {
        self.name = name
    }

    /// The hairline color between sections.
    public static let divider = BorderStyle(.divider)
    /// The color of a text field's border, which meets the contrast a control's boundary needs.
    public static let field = BorderStyle(.field)
    /// The accent color.
    public static let accent = BorderStyle(.accent)
    /// The color of a destructive action or an error.
    public static let destructive = BorderStyle(.destructive)
}

/// A tint from the design system, for ``View/tint(_:)``.
public struct TintStyle: Hashable, Sendable {
    package enum Name: String, Sendable {
        case accent, destructive
    }

    package let name: Name

    package init(_ name: Name) {
        self.name = name
    }

    /// The theme's accent color, which undoes a tint from further out.
    public static let accent = TintStyle(.accent)
    /// The destructive color, for a control that discards or deletes.
    public static let destructive = TintStyle(.destructive)
}

/// Sets the opacity of the modified view. Apply it with ``View/opacity(_:)``.
public struct OpacityModifier: ViewModifier, Equatable {
    /// The opacity as given, before clamping.
    package let value: Double

    package init(value: Double) {
        self.value = value
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Rounds and clips the modified view. Apply it with ``View/cornerRadius(_:)``.
public struct CornerRadiusModifier: ViewModifier, Equatable {
    /// The radius.
    package let radius: CornerRadius

    package init(radius: CornerRadius) {
        self.radius = radius
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Clips the modified view to a shape. Apply it with ``View/clipShape(_:)``.
public struct ClipShapeModifier: ViewModifier, Equatable {
    /// The shape.
    package let shape: ClipShape

    package init(shape: ClipShape) {
        self.shape = shape
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Draws a border inside the modified view. Apply it with ``View/border(_:)``.
public struct BorderModifier: ViewModifier, Equatable {
    /// The border's color.
    package let style: BorderStyle

    package init(style: BorderStyle) {
        self.style = style
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Sets the accent color in the modified view. Apply it with ``View/tint(_:)``.
public struct TintModifier: ViewModifier, Equatable {
    /// The tint.
    package let style: TintStyle

    package init(style: TintStyle) {
        self.style = style
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}
