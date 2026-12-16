// Measurement: views built from the size the page gives them.

/// A width and a height, in points (CSS pixels).
public struct Size: Hashable, Sendable {
    /// The width.
    public var width: Double
    /// The height.
    public var height: Double

    /// A size of zero by zero.
    public static let zero = Size(width: 0, height: 0)

    /// Creates a size.
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// A position, in points (CSS pixels), measured from a view's top-leading corner.
///
/// A drop's position in ``View/dropDestination(for:action:validate:isTargeted:onDropState:)``
/// is one: `x` grows to the right and `y` downward, from the top-left corner of the view that
/// took the drop.
public struct Point: Hashable, Sendable {
    /// The horizontal distance.
    public var x: Double
    /// The vertical distance.
    public var y: Double

    /// The corner itself.
    public static let zero = Point(x: 0, y: 0)

    /// Creates a point.
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A view built from its own size: the space it's offered, measured by the page.
///
/// ```swift
/// SizeReader { size in
///     Chart(points, width: size.width, height: size.height)
/// }
/// ```
///
/// The reader fills the space it's offered along both axes, like a flexible frame, so its size
/// never depends on what it holds. That's what keeps it from looping: it mounts empty at its
/// full size, and once the page reports that size, its content is built from it, in one more
/// update. Each later change of size rebuilds the content once. The size is the reader's
/// content box, inside any padding. On a hidden screen of a navigation stack, the reader keeps
/// its last size.
public struct SizeReader<Content: View>: View {
    private let content: @MainActor (Size) -> Content
    @State private var size: Size?

    /// Creates a view built from its size.
    ///
    /// - Parameter content: Builds the content for the reader's size.
    public init(@ViewBuilder content: @escaping @MainActor (Size) -> Content) {
        self.content = content
    }

    /// The measured box, holding the content once its size is known.
    public var body: some View {
        let size = $size
        MeasuredBox(
            onResize: { measured in
                if size.wrappedValue != measured {
                    size.wrappedValue = measured
                }
            },
            content: self.size.map(content))
    }
}

/// The element a ``SizeReader`` measures. Package-internal.
package struct MeasuredBox<Content: View>: View {
    package let onResize: @MainActor (Size) -> Void
    package let content: Content?

    package init(onResize: @escaping @MainActor (Size) -> Void, content: Content?) {
        self.onResize = onResize
        self.content = content
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}
