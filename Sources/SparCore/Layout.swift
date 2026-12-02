/// Where a view sits inside a larger frame, on both axes.
public struct Alignment: Hashable, Sendable {
    /// The horizontal part.
    public var horizontal: HorizontalAlignment
    /// The vertical part.
    public var vertical: VerticalAlignment

    /// Creates an alignment from its two parts.
    public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// The top leading corner.
    public static let topLeading = Alignment(horizontal: .leading, vertical: .top)
    /// The middle of the top edge.
    public static let top = Alignment(horizontal: .center, vertical: .top)
    /// The top trailing corner.
    public static let topTrailing = Alignment(horizontal: .trailing, vertical: .top)
    /// The middle of the leading edge.
    public static let leading = Alignment(horizontal: .leading, vertical: .center)
    /// The center.
    public static let center = Alignment(horizontal: .center, vertical: .center)
    /// The middle of the trailing edge.
    public static let trailing = Alignment(horizontal: .trailing, vertical: .center)
    /// The bottom leading corner.
    public static let bottomLeading = Alignment(horizontal: .leading, vertical: .bottom)
    /// The middle of the bottom edge.
    public static let bottom = Alignment(horizontal: .center, vertical: .bottom)
    /// The bottom trailing corner.
    public static let bottomTrailing = Alignment(horizontal: .trailing, vertical: .bottom)
}

/// An edge of a view. Leading and trailing follow the reading direction.
public enum Edge: Hashable, Sendable, CaseIterable {
    /// The top edge.
    case top
    /// The edge where lines start: left in left-to-right text.
    case leading
    /// The bottom edge.
    case bottom
    /// The edge where lines end: right in left-to-right text.
    case trailing

    /// A set of edges.
    public struct Set: OptionSet, Hashable, Sendable {
        /// The edges as bits.
        public let rawValue: UInt8

        /// Creates a set from its bits.
        public init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        /// The top edge.
        public static let top = Set(rawValue: 1 << 0)
        /// The leading edge.
        public static let leading = Set(rawValue: 1 << 1)
        /// The bottom edge.
        public static let bottom = Set(rawValue: 1 << 2)
        /// The trailing edge.
        public static let trailing = Set(rawValue: 1 << 3)
        /// The leading and trailing edges.
        public static let horizontal: Set = [.leading, .trailing]
        /// The top and bottom edges.
        public static let vertical: Set = [.top, .bottom]
        /// Every edge.
        public static let all: Set = [.horizontal, .vertical]

        /// Whether the set holds an edge.
        public func contains(_ edge: Edge) -> Bool {
            switch edge {
            case .top: contains(Set.top)
            case .leading: contains(Set.leading)
            case .bottom: contains(Set.bottom)
            case .trailing: contains(Set.trailing)
            }
        }
    }
}

/// Adds space around the modified view. Apply it with ``View/padding(_:_:)``.
public struct PaddingModifier: ViewModifier, Equatable {
    /// The edges that get space.
    package let edges: Edge.Set
    /// The space in points, or `nil` for the design system's default.
    package let length: Double?

    package init(edges: Edge.Set, length: Double?) {
        self.edges = edges
        self.length = length
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Sizes the modified view and places it inside that size. Apply it with
/// ``View/frame(width:height:alignment:)`` or
/// ``View/frame(minWidth:maxWidth:minHeight:maxHeight:alignment:)``.
public struct FrameModifier: ViewModifier, Equatable {
    package var width: Double?
    package var height: Double?
    package var minWidth: Double?
    package var maxWidth: Double?
    package var minHeight: Double?
    package var maxHeight: Double?
    package var alignment: Alignment

    package init(
        width: Double? = nil, height: Double? = nil, minWidth: Double? = nil,
        maxWidth: Double? = nil, minHeight: Double? = nil, maxHeight: Double? = nil,
        alignment: Alignment = .center
    ) {
        self.width = width
        self.height = height
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.minHeight = minHeight
        self.maxHeight = maxHeight
        self.alignment = alignment
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Makes the modified view its ideal size along the chosen axes, whatever it is offered. Apply
/// it with ``View/fixedSize()`` or ``View/fixedSize(horizontal:vertical:)``.
public struct FixedSizeModifier: ViewModifier, Equatable {
    /// Whether the view is its ideal width.
    package let horizontal: Bool
    /// Whether the view is its ideal height.
    package let vertical: Bool

    package init(horizontal: Bool, vertical: Bool) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Adds the design system's default space on every edge.
    public func padding() -> ModifiedContent<Self, PaddingModifier> {
        modifier(PaddingModifier(edges: .all, length: nil))
    }

    /// Adds `length` points of space on every edge.
    public func padding(_ length: Double) -> ModifiedContent<Self, PaddingModifier> {
        modifier(PaddingModifier(edges: .all, length: length))
    }

    /// Adds space on some edges: `length` points, or the design system's default when `nil`.
    ///
    /// ```swift
    /// Text("Total").padding(.horizontal, 12)
    /// ```
    public func padding(
        _ edges: Edge.Set, _ length: Double? = nil
    ) -> ModifiedContent<Self, PaddingModifier> {
        modifier(PaddingModifier(edges: edges, length: length))
    }

    /// Gives the view a fixed width, height or both, and places it inside with `alignment`.
    ///
    /// An axis left `nil` is as large as the view on that axis. A view larger than the frame
    /// overflows it equally on both sides; it isn't clipped.
    public func frame(
        width: Double? = nil, height: Double? = nil, alignment: Alignment = .center
    ) -> ModifiedContent<Self, FrameModifier> {
        modifier(FrameModifier(width: width, height: height, alignment: alignment))
    }

    /// Limits the view's size, and places it inside with `alignment`.
    ///
    /// A maximum makes the frame fill the space it's offered, up to that maximum; pass
    /// `.infinity` to fill all of it. A minimum alone makes the frame as large as the view, but
    /// no smaller than the minimum.
    ///
    /// ```swift
    /// Button("Save") { save() }
    ///     .frame(maxWidth: .infinity)
    /// ```
    public func frame(
        minWidth: Double? = nil, maxWidth: Double? = nil, minHeight: Double? = nil,
        maxHeight: Double? = nil, alignment: Alignment = .center
    ) -> ModifiedContent<Self, FrameModifier> {
        modifier(
            FrameModifier(
                minWidth: minWidth, maxWidth: maxWidth, minHeight: minHeight,
                maxHeight: maxHeight, alignment: alignment))
    }

    /// Makes the view its ideal size on both axes, whatever it is offered.
    ///
    /// A `Text` stays on its one line and keeps its full height; a view that would give up width
    /// in a row that is too narrow, or fill the space it is offered, does neither. Its siblings
    /// absorb the difference, and if it doesn't fit it overflows, as content larger than a frame
    /// does. Unlike SwiftUI, a `Button` beside it keeps its own width instead of giving some up,
    /// so a row that is too narrow overflows.
    ///
    /// ```swift
    /// HStack {
    ///     Text(status).fixedSize()
    ///     Text(note)
    /// }
    /// ```
    public func fixedSize() -> ModifiedContent<Self, FixedSizeModifier> {
        modifier(FixedSizeModifier(horizontal: true, vertical: true))
    }

    /// Makes the view its ideal size on the chosen axes, whatever it is offered.
    ///
    /// An axis left `false` is laid out as without the modifier: `fixedSize(horizontal: true,
    /// vertical: false)` keeps a `Text` on one line and lets it be as tall as its line needs,
    /// and `fixedSize(horizontal: false, vertical: true)` lets it wrap to the width it is offered
    /// and keeps all of its lines however short the space.
    public func fixedSize(
        horizontal: Bool, vertical: Bool
    ) -> ModifiedContent<Self, FixedSizeModifier> {
        modifier(FixedSizeModifier(horizontal: horizontal, vertical: vertical))
    }
}
