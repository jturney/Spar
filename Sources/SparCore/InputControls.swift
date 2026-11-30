// Toggle styles and control sizes.

// MARK: Toggle style

/// How toggles look and what they announce: a switch for a setting that takes effect at once,
/// or a checkbox for a choice in a form or a list. Apply it with ``View/toggleStyle(_:)``.
public struct ToggleStyle: Hashable, Sendable {
    /// The style's name, which is also the class suffix.
    package let name: String

    private init(_ name: String) {
        self.name = name
    }

    /// The default: a switch.
    public static let automatic = ToggleStyle("switch")
    /// A switch, drawn after the title. It has the role `switch`.
    public static let `switch` = ToggleStyle("switch")
    /// A box, drawn before the title. It has the role `checkbox`.
    public static let checkbox = ToggleStyle("checkbox")
}

/// Sets how the toggles in the modified view look. Apply it with ``View/toggleStyle(_:)``.
public struct ToggleStyleModifier: ViewModifier, Equatable {
    package let style: ToggleStyle

    package init(style: ToggleStyle) {
        self.style = style
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Sets how the toggles in this view look; the nearest style wins.
    ///
    /// A switch is for a setting that takes effect at once, a checkbox for a choice in a form or
    /// a list. The role changes with the style, so assistive technology announces the right
    /// control. A toggle in a ``Menu`` is always a menu item, whatever the style.
    ///
    /// ```swift
    /// Toggle("I agree to the terms", isOn: $agreed)
    ///     .toggleStyle(.checkbox)
    /// ```
    public func toggleStyle(_ style: ToggleStyle) -> ModifiedContent<Self, ToggleStyleModifier> {
        modifier(ToggleStyleModifier(style: style))
    }
}

// MARK: Control size

/// How tall controls are: small, regular or large. Apply it with ``View/controlSize(_:)``.
public struct ControlSize: Hashable, Sendable {
    /// The size's name, which is also the class suffix.
    package let name: String

    private init(_ name: String) {
        self.name = name
    }

    /// Compact controls, in the caption size.
    public static let small = ControlSize("small")
    /// The default.
    public static let regular = ControlSize("regular")
    /// Roomy controls.
    public static let large = ControlSize("large")
}

/// Sets how tall the controls in the modified view are. Apply it with ``View/controlSize(_:)``.
public struct ControlSizeModifier: ViewModifier, Equatable {
    package let size: ControlSize

    package init(size: ControlSize) {
        self.size = size
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Sets how tall the controls in this view are; the nearest size wins.
    ///
    /// Buttons, fields, toggles and steppers all follow it. A `.regular` inside a `.large`
    /// returns to the default.
    public func controlSize(_ size: ControlSize) -> ModifiedContent<Self, ControlSizeModifier> {
        modifier(ControlSizeModifier(size: size))
    }
}

extension ToggleStyleModifier: BuiltinModifier {}
extension ControlSizeModifier: BuiltinModifier {}
