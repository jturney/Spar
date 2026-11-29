/// A card: its label, then its content, on a surface of their own.
///
/// ```swift
/// GroupBox {
///     ForEach(accounts) { account in
///         HStack { Text(account.name); Spacer(); Text(account.balance) }
///         Divider()
///     }
/// } label: {
///     HStack { Text("Accounts"); Spacer(); Text(total) }
/// }
/// ```
///
/// The surface, its border, corner radius and padding come from the design system, in light and
/// dark mode. The label is in the headline font. Put several side by side or stacked, and give
/// each the width it should take with a frame.
public struct GroupBox<Label: View, Content: View>: View {
    private let label: Label
    private let content: Content

    /// Creates a card with a label above its content.
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.content = content()
    }

    /// The card's stack, on its surface.
    public var body: some View {
        VStack(alignment: .leading) {
            label.font(.headline)
            content
        }
        .modifier(GroupBoxSurfaceModifier())
    }
}

extension GroupBox where Label == Text {
    /// Creates a card titled with a string.
    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }
}

extension GroupBox where Label == EmptyView {
    /// Creates a card without a label.
    public init(@ViewBuilder content: () -> Content) {
        self.init(content: content) { EmptyView() }
    }
}

/// Draws a group box's stack on its surface.
package struct GroupBoxSurfaceModifier: ViewModifier, Equatable {
    package init() {}

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}
