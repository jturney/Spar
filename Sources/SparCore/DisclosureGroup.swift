/// A section that shows or hides its content: a label row, with a chevron, that the user clicks
/// or presses Return or Space on, and the content below it while it's expanded.
///
/// ```swift
/// DisclosureGroup(isExpanded: $showsGroceries) {
///     ForEach(groceries) { record in RecordRow(record) }
/// } label: {
///     HStack { Text("Groceries"); Spacer(); Text(total) }
/// }
/// ```
///
/// The label row is a button that assistive technology hears as expanded or collapsed. Without
/// a binding, the group keeps whether it's expanded itself, starting collapsed.
public struct DisclosureGroup<Label: View, Content: View>: View {
    private let label: Label
    private let content: Content
    private let isExpanded: Binding<Bool>?
    @State private var isExpandedHere = false

    /// Creates a group that shows its content while `isExpanded` is true.
    public init(
        isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content,
        @ViewBuilder label: () -> Label
    ) {
        self.isExpanded = isExpanded
        self.content = content()
        self.label = label()
    }

    /// Creates a group that keeps whether it's expanded itself, starting collapsed.
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        isExpanded = nil
        self.content = content()
        self.label = label()
    }

    /// The label row, then the content while expanded.
    public var body: some View {
        let isExpanded = self.isExpanded ?? $isExpandedHere
        VStack(alignment: .leading) {
            DisclosureButton(isExpanded: isExpanded, label: label)
            if isExpanded.wrappedValue {
                content
            }
        }
    }
}

extension DisclosureGroup where Label == Text {
    /// Creates a group titled with a string, that shows its content while `isExpanded` is true.
    public init(
        _ title: String, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content
    ) {
        self.init(isExpanded: isExpanded, content: content) { Text(title) }
    }

    /// Creates a group titled with a string, that keeps whether it's expanded itself.
    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }
}

/// A disclosure group's label row: a button with a chevron that shows and hides the content.
package struct DisclosureButton<Label: View>: View {
    package let isExpanded: Binding<Bool>
    package let label: Label

    package init(isExpanded: Binding<Bool>, label: Label) {
        self.isExpanded = isExpanded
        self.label = label
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}

/// A ``DisclosureButton`` of any label type.
package protocol DisclosureButtonProtocol: ButtonProtocol {
    var isExpanded: Binding<Bool> { get }
}

extension DisclosureButton: DisclosureButtonProtocol {
    package var labelView: any View { label }
    package var buttonAction: @MainActor () -> Void {
        let isExpanded = isExpanded
        return { isExpanded.wrappedValue.toggle() }
    }
    package var buttonRole: ButtonRole? { nil }
    package var isDefaultButton: Bool { false }
}
