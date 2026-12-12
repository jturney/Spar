/// Views layered on top of one another, later views above earlier ones.
///
/// ```swift
/// ZStack(alignment: .topTrailing) {
///     Text("Inbox")
///     Text("3").padding(4).background(.accent)
/// }
/// ```
///
/// A stack of layers is as large as its largest child on each axis, and places every child inside
/// that size by `alignment`. A child that is flexible along an axis takes the whole size there.
/// The stack is flexible along an axis when a child is. A `Spacer` has no size in it, and a
/// `Divider` draws nothing.
public struct ZStack<Content: View>: View {
    package let alignment: Alignment
    package let content: Content

    /// Creates a stack of layers.
    ///
    /// - Parameters:
    ///   - alignment: Where each child sits inside the stack. The default is the center.
    ///   - content: The layers, from the bottom one to the top one.
    public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.content = content()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A ``ZStack`` of any content type.
@MainActor
package protocol ZStackProtocol {
    var stackAlignment: Alignment { get }
    var stackContent: any View { get }
}

extension ZStack: ZStackProtocol {
    package var stackAlignment: Alignment { alignment }
    package var stackContent: any View { content }
}

extension View {
    /// Draws a view above this one, in this view's box.
    ///
    /// The overlay is offered this view's size and never changes it: an overlay larger than this
    /// view overflows, and the layout around this view is as if there were none. It receives
    /// pointer events, and is read by assistive technology after this view. There is no `Color`
    /// to overlay; the content is a view, which reads design tokens like any other.
    ///
    /// - Parameters:
    ///   - alignment: Where the overlay sits in this view's box. The default is the center.
    ///   - content: The overlay.
    public func overlay<Overlay: View>(
        alignment: Alignment = .center, @ViewBuilder content: () -> Overlay
    ) -> some View {
        Layered(base: self, layer: content(), alignment: alignment, isBackground: false)
    }

    /// Draws a view behind this one, in this view's box.
    ///
    /// The background is offered this view's size and never changes it. It is read by assistive
    /// technology before this view; mark a decorative one with
    /// ``View/accessibilityHidden(_:)``. For a plain surface, ``View/background(_:)`` with a
    /// ``BackgroundStyle`` adds no element.
    ///
    /// - Parameters:
    ///   - alignment: Where the background sits in this view's box. The default is the center.
    ///   - content: The background.
    public func background<Background: View>(
        alignment: Alignment = .center, @ViewBuilder content: () -> Background
    ) -> some View {
        Layered(base: self, layer: content(), alignment: alignment, isBackground: true)
    }

    /// Fills this view's box with a color from the design system.
    ///
    /// The style sets the text color that goes with it, so text inside is legible. It is a class
    /// on the view's first elements, and adds no element of its own; to back several views as
    /// one, put them in a stack first.
    public func background(_ style: BackgroundStyle) -> ModifiedContent<
        Self, BackgroundStyleModifier
    > {
        modifier(BackgroundStyleModifier(style: style))
    }
}

/// A background color from the design system, for ``View/background(_:)``.
///
/// Each style comes with the text color that is checked against it.
public struct BackgroundStyle: Hashable, Sendable {
    package enum Name: String, Sendable {
        case surface, elevated, control, selection, accent, destructive
        case category1 = "category-1"
        case category2 = "category-2"
        case category3 = "category-3"
        case category4 = "category-4"
        case category5 = "category-5"
        case category6 = "category-6"

        /// The name of the category colour for `index`, wrapping around the six colours.
        package init(categoryIndex index: Int) {
            switch ((index % 6) + 6) % 6 {
            case 0: self = .category1
            case 1: self = .category2
            case 2: self = .category3
            case 3: self = .category4
            case 4: self = .category5
            default: self = .category6
            }
        }
    }

    package let name: Name

    package init(_ name: Name) {
        self.name = name
    }

    /// The color of panels and sidebars.
    public static let surface = BackgroundStyle(.surface)
    /// The color of raised content such as sheets and menus.
    public static let elevated = BackgroundStyle(.elevated)
    /// The color of buttons and other controls.
    public static let control = BackgroundStyle(.control)
    /// The color of selected rows.
    public static let selection = BackgroundStyle(.selection)
    /// The accent color, with text that reads on it.
    public static let accent = BackgroundStyle(.accent)
    /// The destructive color, with text that reads on it.
    public static let destructive = BackgroundStyle(.destructive)

    /// One of six soft background colors for tags and pills that show a color per category,
    /// with the text color that is checked against it.
    ///
    /// Any integer maps onto the six colors by wrapping: 0 gives the first, 1 the second, and
    /// so on to 5 for the sixth, then 6 gives the first again. Negative numbers wrap too, so -1
    /// gives the sixth. Pass a category's index or any stable number for it.
    /// - Parameter index: The category's number, of any size and sign.
    public static func category(_ index: Int) -> BackgroundStyle {
        BackgroundStyle(Name(categoryIndex: index))
    }
}

/// Fills the modified view's box. Apply it with ``View/background(_:)``.
public struct BackgroundStyleModifier: ViewModifier, Equatable {
    package let style: BackgroundStyle

    package init(style: BackgroundStyle) {
        self.style = style
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// A view with another drawn above or below it, in its box.
package struct Layered<Base: View, Layer: View>: View {
    package let base: Base
    package let layer: Layer
    package let alignment: Alignment
    package let isBackground: Bool

    package init(base: Base, layer: Layer, alignment: Alignment, isBackground: Bool) {
        self.base = base
        self.layer = layer
        self.alignment = alignment
        self.isBackground = isBackground
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}

/// A ``Layered`` view of any content types.
@MainActor
package protocol LayeredProtocol {
    /// The base and the layer, in document order.
    var layeredContent: any View { get }
}

extension Layered: LayeredProtocol {
    package var layeredContent: any View {
        let box = LayerBox(layer: layer, alignment: alignment, isBackground: isBackground)
        if isBackground {
            return TupleView(box, base)
        }
        return TupleView(base, box)
    }
}

/// The element that holds a background or an overlay, as large as the base view's box.
package struct LayerBox<Content: View>: View {
    package let layer: Content
    package let alignment: Alignment
    package let isBackground: Bool

    package init(layer: Content, alignment: Alignment, isBackground: Bool) {
        self.layer = layer
        self.alignment = alignment
        self.isBackground = isBackground
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}

/// A ``LayerBox`` of any content type.
@MainActor
package protocol LayerBoxProtocol {
    var layerAlignment: Alignment { get }
    var layerIsBackground: Bool { get }
    var layerContent: any View { get }
}

extension LayerBox: LayerBoxProtocol {
    package var layerAlignment: Alignment { alignment }
    package var layerIsBackground: Bool { isBackground }
    package var layerContent: any View { layer }
}
