/// An axis along which a view lays out or scrolls.
public enum Axis: Hashable, Sendable {
    /// Left to right (in a left-to-right language).
    case horizontal
    /// Top to bottom.
    case vertical

    /// A set of axes, for ``ScrollView``.
    public struct Set: OptionSet, Hashable, Sendable {
        /// The axes as bits: horizontal is the lowest, vertical the next.
        public let rawValue: UInt8

        /// Creates a set from its bits.
        public init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        /// The horizontal axis.
        public static let horizontal = Set(rawValue: 1 << 0)
        /// The vertical axis.
        public static let vertical = Set(rawValue: 1 << 1)
    }
}

/// A region that scrolls its content along one or both axes.
///
/// The content is laid out like the root: a column with the default spacing, at the top leading
/// corner. Across a scroll axis it is laid out at the scroll view's size, and what is wider (or
/// taller) is clipped, not scrolled. Along a scroll axis the content is as large as it needs
/// to be, so a `Spacer` or an infinite frame in it is only as large as its minimum.
///
/// A scroll view is flexible along each axis it scrolls, and is the one view that shrinks below
/// its content's size there: in a parent with room for it, it takes what its siblings leave and
/// scrolls the rest; in a parent that is as large as its content, it is as large as its content
/// and nothing scrolls. Across a scroll axis it is flexible if its content is.
///
/// The region takes keyboard focus, so the arrow, page and space keys scroll it. Give it
/// ``View/accessibilityLabel(_:)`` to make it a named region.
public struct ScrollView<Content: View>: View {
    package let axes: Axis.Set
    package let content: Content

    /// Creates a scroll view.
    ///
    /// - Parameters:
    ///   - axes: The axes to scroll along. An empty set is reported as a warning and treated as
    ///     `.vertical`.
    ///   - content: The content to scroll.
    public init(_ axes: Axis.Set = .vertical, @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.content = content()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// The element inside a ``ScrollView`` that lays out its content.
package struct ScrollContent<Content: View>: View {
    package let axes: Axis.Set
    package let content: Content

    package init(axes: Axis.Set, content: Content) {
        self.axes = axes
        self.content = content
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}

/// A ``ScrollView`` of any content type.
@MainActor
package protocol ScrollViewProtocol {
    var scrollAxes: Axis.Set { get }
    var scrollContent: any View { get }
}

extension ScrollView: ScrollViewProtocol {
    package var scrollAxes: Axis.Set { axes }
    package var scrollContent: any View {
        ScrollContent(axes: axes.isEmpty ? .vertical : axes, content: content)
    }
}

/// A ``ScrollContent`` of any content type.
@MainActor
package protocol ScrollContentProtocol {
    var contentAxes: Axis.Set { get }
    var contentView: any View { get }
}

extension ScrollContent: ScrollContentProtocol {
    package var contentAxes: Axis.Set { axes }
    package var contentView: any View { content }
}
