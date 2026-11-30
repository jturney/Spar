/// How a ``Label`` shows its title and icon. Apply it with ``View/labelStyle(_:)``.
public struct LabelStyle: Hashable, Sendable {
    private let name: String

    private init(_ name: String) {
        self.name = name
    }

    /// The icon, then the title. This is the default.
    public static let titleAndIcon = LabelStyle("titleAndIcon")
    /// The icon alone. The title stays on the page, out of sight, so assistive technology reads
    /// it as the icon's name.
    public static let iconOnly = LabelStyle("iconOnly")
    /// The title alone.
    public static let titleOnly = LabelStyle("titleOnly")
}

private struct LabelStyleKey: EnvironmentKey {
    static let defaultValue = LabelStyle.titleAndIcon
}

extension EnvironmentValues {
    /// How the labels below show their title and icon.
    public var labelStyle: LabelStyle {
        get { self[LabelStyleKey.self] }
        set { self[LabelStyleKey.self] = newValue }
    }
}

extension View {
    /// Sets how every ``Label`` in this view shows its title and icon.
    ///
    /// ```swift
    /// Button(action: save) { Label("Save", icon: .save) }
    ///     .labelStyle(.iconOnly)
    /// ```
    public func labelStyle(_ style: LabelStyle) -> ModifiedContent<
        Self, EnvironmentModifier<LabelStyle>
    > {
        environment(\.labelStyle, style)
    }
}

/// A title with an icon, in one line.
///
/// ```swift
/// Label("Settings", icon: .gear)
/// ```
///
/// The icon is hidden from assistive technology, since the title says the same thing. With
/// ``LabelStyle/iconOnly`` the title is only hidden from the eye, so an icon-only button is still
/// named. The style comes from the environment, so one `.labelStyle` sets every label inside it.
public struct Label<Title: View, Icon: View>: View {
    private let title: Title
    private let icon: Icon
    @Environment(\.labelStyle) private var style

    /// Creates a label from a title view and an icon view.
    public init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) {
        self.title = title()
        self.icon = icon()
    }

    /// The icon, then the title, as the style shows them.
    public var body: some View {
        HStack(alignment: .center) {
            if style != .titleOnly {
                LabelPart(isIcon: true, isVisible: true, content: icon)
            }
            LabelPart(isIcon: false, isVisible: style != .iconOnly, content: title)
        }
    }
}

extension Label where Title == Text, Icon == SparCore.Icon {
    /// Creates a label with a text title and one of Spar's icons.
    public init(_ title: String, icon: IconName) {
        self.init(title: { Text(title) }, icon: { SparCore.Icon(icon) })
    }
}

/// The icon or the title of a ``Label``, in a box of its own so it can be hidden as a unit.
package struct LabelPart<Content: View>: View {
    package let isIcon: Bool
    /// Whether the part shows. A hidden title stays in the page for assistive technology.
    package let isVisible: Bool
    package let content: Content

    package init(isIcon: Bool, isVisible: Bool, content: Content) {
        self.isIcon = isIcon
        self.isVisible = isVisible
        self.content = content
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}

/// A ``LabelPart`` of any content type.
@MainActor
package protocol LabelPartProtocol {
    var isIcon: Bool { get }
    var isVisible: Bool { get }
    var partContent: any View { get }
}

extension LabelPart: LabelPartProtocol {
    package var partContent: any View { content }
}
