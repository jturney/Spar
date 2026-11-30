extension View {
    /// Gives this view a tooltip, and a description for assistive technology.
    ///
    /// The tooltip shows after a short delay when the pointer rests on the view, and when the view
    /// takes keyboard focus. The pointer can move onto it, and Escape hides it. Touch has no hover,
    /// so on a touch screen the text reaches people only as the view's description, which
    /// assistive technology reads after its name; don't put anything in a tooltip that the
    /// interface needs and shows nowhere else. An ``View/accessibilityHint(_:)`` on the same view
    /// replaces that description but not the tooltip. The view must render exactly one element.
    public func help(_ text: String) -> ModifiedContent<Self, HelpModifier> {
        modifier(HelpModifier(text: text))
    }
}

/// Gives the modified view a tooltip. Apply it with ``View/help(_:)``.
public struct HelpModifier: ViewModifier, Equatable {
    /// The tooltip text.
    package let text: String

    package init(text: String) {
        self.text = text
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}
