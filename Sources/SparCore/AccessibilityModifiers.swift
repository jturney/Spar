extension View {
    /// Gives this view the name assistive technology announces for it.
    ///
    /// A view that has no role that takes a name gets one: text and images become an image with
    /// this label, and a container becomes a group (a region for a scroll view). Buttons, fields
    /// and dialogs take the label as their name unchanged. The view must render exactly one
    /// element; to label several views, wrap them in a stack.
    public func accessibilityLabel(
        _ label: String
    ) -> ModifiedContent<Self, AccessibilityLabelModifier> {
        modifier(AccessibilityLabelModifier(label: label))
    }

    /// Gives this view a longer description, which assistive technology reads after its name.
    ///
    /// Use it for what the view does when its label doesn't say. The view must render exactly
    /// one element.
    public func accessibilityHint(
        _ hint: String
    ) -> ModifiedContent<Self, AccessibilityHintModifier> {
        modifier(AccessibilityHintModifier(hint: hint))
    }

    /// Gives this view a text for its current value, such as "3 of 10 steps" for a progress bar.
    ///
    /// The text is only meaningful on a slider, a progress bar, a meter or a stepper's value;
    /// anywhere else it is ignored, with a warning in development.
    public func accessibilityValue(
        _ value: String
    ) -> ModifiedContent<Self, AccessibilityValueModifier> {
        modifier(AccessibilityValueModifier(value: value))
    }

    /// Hides this view from assistive technology, for decoration that adds nothing.
    ///
    /// Hiding a control that can take focus is a defect, since the focus would land on
    /// something the user can't perceive; it is reported in development.
    public func accessibilityHidden(
        _ isHidden: Bool = true
    ) -> ModifiedContent<Self, AccessibilityHiddenModifier> {
        modifier(AccessibilityHiddenModifier(isHidden: isHidden))
    }
}

/// Names the modified view for assistive technology. Apply it with
/// ``View/accessibilityLabel(_:)``.
public struct AccessibilityLabelModifier: ViewModifier, Equatable {
    /// The label.
    package let label: String

    package init(label: String) {
        self.label = label
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Describes the modified view for assistive technology. Apply it with
/// ``View/accessibilityHint(_:)``.
public struct AccessibilityHintModifier: ViewModifier, Equatable {
    /// The hint.
    package let hint: String

    package init(hint: String) {
        self.hint = hint
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Gives the modified view a spoken value. Apply it with ``View/accessibilityValue(_:)``.
public struct AccessibilityValueModifier: ViewModifier, Equatable {
    /// The value text.
    package let value: String

    package init(value: String) {
        self.value = value
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Hides the modified view from assistive technology. Apply it with
/// ``View/accessibilityHidden(_:)``.
public struct AccessibilityHiddenModifier: ViewModifier, Equatable {
    /// Whether the view is hidden.
    package let isHidden: Bool

    package init(isHidden: Bool) {
        self.isHidden = isHidden
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}
