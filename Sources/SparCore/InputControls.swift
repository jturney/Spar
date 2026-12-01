// Toggle styles, control sizes, `Stepper` and `ProgressView`.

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

/// Hides the drawn labels of the controls in the modified view. Apply it with
/// ``View/labelsHidden()``.
public struct LabelsHiddenModifier: ViewModifier, Equatable {
    package init() {}

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Hides the label of every labeled control in this view, and keeps it as the control's
    /// accessible name.
    ///
    /// ```swift
    /// Grid {
    ///     GridRow {
    ///         Text(category.name)
    ///         CurrencyField(category.name, value: $category.budget, currency: "USD")
    ///             .labelsHidden()
    ///     }
    /// }
    /// ```
    ///
    /// The label is not drawn and takes no room, so a row of a table is as tall as the control
    /// alone. A `SparForms` field also keeps no line for its message while it has none; a
    /// message that appears takes its line, and the field grows to show it. It stays the control's name, so a screen reader still announces "Groceries" for the
    /// field. The labels it hides are the ones a control draws: those of a `Toggle` and a
    /// `Stepper`, and of the fields in `SparForms`. A `TextField`, `SecureField`, `SearchField`
    /// or `TextEditor` draws only its prompt, which stays, and a `Picker` and a `Slider` draw
    /// their titles nowhere, so for these the modifier changes nothing on screen.
    ///
    /// The modifier reaches every control inside the view, so one on a container covers a whole
    /// form.
    public func labelsHidden() -> ModifiedContent<Self, LabelsHiddenModifier> {
        modifier(LabelsHiddenModifier())
    }
}

// MARK: Stepper

/// A pair of buttons that step a number down and up, with its title beside them.
///
/// Each click adds or subtracts `step` and clamps to `range`. A button whose direction is at its
/// bound reports `aria-disabled` and ignores the click, and keeps the keyboard focus.
///
/// Each click reads the binding's current value, so two clicks in one frame both count. The
/// binding's value, and an app's readout of it, follows each click by a round trip.
///
/// A `Double` step accumulates rounding error; prefer `Decimal` or `Int`. The value is never
/// snapped: a step larger than the room left goes to the bound.
public struct Stepper<Value: Numeric & Comparable>: View {
    package let title: String
    package let value: Binding<Value>
    package let range: ClosedRange<Value>?
    package let step: Value

    /// Creates a stepper.
    ///
    /// - Parameters:
    ///   - title: What the stepper changes. It is drawn beside the buttons and names the control.
    ///   - value: The number the stepper reads and writes.
    ///   - range: The values the stepper keeps to, or `nil` for any.
    ///   - step: How much each click changes the value. It must be positive.
    public init(
        _ title: String, value: Binding<Value>, in range: ClosedRange<Value>? = nil,
        step: Value = 1
    ) {
        self.title = title
        self.value = value
        self.range = range
        self.step = step
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A ``Stepper`` of any value type.
@MainActor
package protocol StepperProtocol {
    var stepperTitle: String { get }
    /// Whether the step is positive; a stepper with no usable step has both buttons at a bound.
    var hasUsableStep: Bool { get }
    var canDecrement: Bool { get }
    var canIncrement: Bool { get }
    func decrement()
    func increment()
}

extension Stepper: StepperProtocol {
    package var stepperTitle: String { title }
    package var hasUsableStep: Bool { step > .zero }

    package var canDecrement: Bool {
        guard hasUsableStep else { return false }
        guard let range else { return true }
        return value.wrappedValue > range.lowerBound
    }

    package var canIncrement: Bool {
        guard hasUsableStep else { return false }
        guard let range else { return true }
        return value.wrappedValue < range.upperBound
    }

    package func decrement() {
        guard canDecrement else { return }
        let next = value.wrappedValue - step
        value.wrappedValue = range.map { max(next, $0.lowerBound) } ?? next
    }

    package func increment() {
        guard canIncrement else { return }
        let next = value.wrappedValue + step
        value.wrappedValue = range.map { min(next, $0.upperBound) } ?? next
    }
}

/// One element inside a stepper's group: its title or one of its two buttons.
package struct StepperPart: View {
    package enum Kind: Sendable { case title, decrement, increment }

    package let kind: Kind
    package let title: String
    /// Whether the button is at its bound.
    package let isAtBound: Bool
    package let action: @MainActor () -> Void

    package init(
        kind: Kind, title: String, isAtBound: Bool, action: @escaping @MainActor () -> Void
    ) {
        self.kind = kind
        self.title = title
        self.isAtBound = isAtBound
        self.action = action
    }

    package var body: Never { primitiveBody(of: Self.self) }
}

// MARK: ProgressView

/// How a progress view is drawn. Apply it with ``View/progressViewStyle(_:)``.
public struct ProgressViewStyle: Hashable, Sendable {
    /// The style's name, which is also the class suffix.
    package let name: String

    private init(_ name: String) {
        self.name = name
    }

    /// Circular while indeterminate, and a bar once there is a value.
    public static let automatic = ProgressViewStyle("automatic")
    /// A bar.
    public static let linear = ProgressViewStyle("linear")
    /// A ring.
    public static let circular = ProgressViewStyle("circular")
}

/// Sets how the progress views in the modified view are drawn. Apply it with
/// ``View/progressViewStyle(_:)``.
public struct ProgressViewStyleModifier: ViewModifier, Equatable {
    package let style: ProgressViewStyle

    package init(style: ProgressViewStyle) {
        self.style = style
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Sets how the progress views in this view are drawn; the nearest style wins.
    public func progressViewStyle(
        _ style: ProgressViewStyle
    ) -> ModifiedContent<Self, ProgressViewStyleModifier> {
        modifier(ProgressViewStyleModifier(style: style))
    }
}

/// How far a task has got, or that it is working with no way to say how far.
///
/// With no `value` the view is indeterminate: it moves, or under reduced motion shows a
/// stripe or an arc that cannot be mistaken for a value. A `value` outside `0...total` is
/// clamped, and a `total` that isn't positive makes the view indeterminate; both are reported.
///
/// The value is not announced on every change. Give a longer description with
/// ``View/accessibilityValue(_:)``.
public struct ProgressView: View {
    package let title: String?
    package let value: Double?
    package let total: Double

    /// Creates a progress view.
    ///
    /// - Parameters:
    ///   - title: What is in progress. It is drawn as a caption and names the control.
    ///   - value: How much is done, or `nil` while that is unknown.
    ///   - total: The value at which the work is done.
    public init(_ title: String? = nil, value: Double? = nil, total: Double = 1) {
        self.title = title
        self.value = value
        self.total = total
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// One element inside a progress view: its title, the track and fill of a bar, or the ring and
/// its two circles.
package struct ProgressPart: View {
    package enum Kind: Sendable { case title, track, fill, circle, circleTrack, circleFill }

    package let kind: Kind
    package let title: String

    package init(_ kind: Kind, title: String = "") {
        self.kind = kind
        self.title = title
    }

    package var body: Never { primitiveBody(of: Self.self) }
}

extension ToggleStyleModifier: BuiltinModifier {}
extension ControlSizeModifier: BuiltinModifier {}
extension LabelsHiddenModifier: BuiltinModifier {}
extension ProgressViewStyleModifier: BuiltinModifier {}
