/// A titled group of views, with an optional header above it and footer below it.
///
/// ```swift
/// Form(isValid: $valid) {
///     Section("Profile") {
///         TextField("Name", text: $name)
///     }
///     Section {
///         Toggle("Notifications", isOn: $notify)
///     } header: {
///         Text("Alerts")
///     } footer: {
///         Text("Sent once a day.")
///     }
/// }
/// ```
///
/// A section is a leading stack of its header, its content and its footer, drawn the same way in
/// a form, a stack or anywhere else. The header is in the headline font and the footer in the
/// caption font, in the secondary text color. A section that follows another gets extra space
/// above it, on top of the stack's own.
///
/// A section made with a string title is also a named group for assistive technology. A header
/// that is a view is not tied to the group, so give the section a string title as well, or
/// ``View/accessibilityLabel(_:)``, when it should be named.
public struct Section<Header: View, Content: View, Footer: View>: View {
    private let title: String?
    private let header: Header
    private let content: Content
    private let footer: Footer

    /// Creates a section with a header and a footer.
    public init(
        @ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header,
        @ViewBuilder footer: () -> Footer
    ) {
        title = nil
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    fileprivate init(title: String, header: Header, content: Content, footer: Footer) {
        self.title = title
        self.header = header
        self.content = content
        self.footer = footer
    }

    /// The section's stack.
    public var body: some View {
        VStack(alignment: .leading) {
            header.font(.headline)
            content
            footer.font(.caption)
        }
        .modifier(SectionModifier(title: title))
    }
}

extension Section where Header == EmptyView, Footer == EmptyView {
    /// Creates a section with neither header nor footer.
    public init(@ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }, footer: { EmptyView() })
    }
}

extension Section where Footer == EmptyView {
    /// Creates a section with a header.
    public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension Section where Header == EmptyView {
    /// Creates a section with a footer.
    public init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

extension Section where Header == Text, Footer == EmptyView {
    /// Creates a section titled with a string, which also names it for assistive technology.
    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, header: Text(title), content: content(), footer: EmptyView())
    }
}

extension Section where Header == Text {
    /// Creates a section titled with a string and with a footer.
    public init(
        _ title: String, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer
    ) {
        self.init(title: title, header: Text(title), content: content(), footer: footer())
    }
}

/// Marks a section's stack: the class that spaces it from the section before it, and the group
/// name for a string title.
package struct SectionModifier: ViewModifier, Equatable {
    package let title: String?

    package init(title: String?) {
        self.title = title
    }

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// A ``Section`` of any content types, for views that lay sections out themselves.
@MainActor
package protocol SectionProtocol {
    var sectionTitle: String? { get }
    var sectionHeader: any View { get }
    var sectionContent: any View { get }
    var sectionFooter: any View { get }
}

extension Section: SectionProtocol {
    package var sectionTitle: String? { title }
    package var sectionHeader: any View { header }
    package var sectionContent: any View { content }
    package var sectionFooter: any View { footer }
}
