/// A point in a view's bounds, as fractions of its width and height.
///
/// `(0, 0)` is the top leading corner and `(1, 1)` the bottom trailing one.
public struct UnitPoint: Hashable, Sendable {
    /// The fraction of the width, from the leading edge.
    public var x: Double
    /// The fraction of the height, from the top edge.
    public var y: Double

    /// Creates a point from its fractions.
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// The center of the bounds.
    public static let center = UnitPoint(x: 0.5, y: 0.5)
    /// The middle of the leading edge.
    public static let leading = UnitPoint(x: 0, y: 0.5)
    /// The middle of the trailing edge.
    public static let trailing = UnitPoint(x: 1, y: 0.5)
    /// The middle of the top edge.
    public static let top = UnitPoint(x: 0.5, y: 0)
    /// The middle of the bottom edge.
    public static let bottom = UnitPoint(x: 0.5, y: 1)
    /// The top leading corner.
    public static let topLeading = UnitPoint(x: 0, y: 0)
    /// The top trailing corner.
    public static let topTrailing = UnitPoint(x: 1, y: 0)
    /// The bottom leading corner.
    public static let bottomLeading = UnitPoint(x: 0, y: 1)
    /// The bottom trailing corner.
    public static let bottomTrailing = UnitPoint(x: 1, y: 1)
    /// The top leading corner, `(0, 0)`.
    public static let zero = UnitPoint(x: 0, y: 0)
}

extension View {
    /// Keeps `id` at the id of the view at the scroll view's anchor, and scrolls to a view when
    /// the app sets it.
    ///
    /// ```swift
    /// @State private var section: Section.ID?
    ///
    /// ScrollView {
    ///     ForEach(sections) { SectionView(section: $0) }
    /// }
    /// .scrollPosition(id: $section)
    /// ```
    ///
    /// Apply it to a ``ScrollView``. The targets are the views inside it with an
    /// ``View/id(_:)`` of type `ID`, and the ids of a `ForEach` of that type; a view inside a
    /// scroll view of its own is not a target of this one. Nothing else marks a target, so
    /// unlike SwiftUI no `scrollTargetLayout()` is needed.
    ///
    /// The binding holds the target at the anchor line: the one whose frame contains the line,
    /// else the last target before it, else `nil`. The line is across the scroll view at
    /// `anchor`, along the axis it scrolls (vertically if it scrolls both); the default is its
    /// top, or its leading edge for a horizontal one. The page works it out while the user
    /// scrolls, with no round trip per scroll event, and tells Swift only when the target at the
    /// anchor changes, at most once a frame, and once after the view is first shown. A target
    /// added or removed, and a resize of the scroll view, are watched too.
    ///
    /// Setting the binding scrolls to that target, as ``ScrollViewProxy/scrollTo(_:anchor:)``
    /// does, after the frame being built, so a view that is new in it can be the target. The
    /// target goes to the start, the center or the end of the scroll view, whichever is closest
    /// to `anchor`. An id that matches no target is reported as a warning once, and nothing
    /// scrolls. A value the page reported never scrolls back, and setting the binding to `nil`
    /// scrolls nowhere.
    ///
    /// - Parameters:
    ///   - id: The id of the target at the anchor.
    ///   - anchor: The place in the scroll view that the target is chosen at, and scrolled to.
    ///     `nil` is the top, or the leading edge.
    public func scrollPosition<ID: Hashable>(
        id: Binding<ID?>, anchor: UnitPoint? = nil
    ) -> some View {
        modifier(ScrollPositionModifier(id: id, anchor: anchor))
    }
}

/// Reports the view at a scroll view's anchor, and scrolls to one. Apply it with
/// ``View/scrollPosition(id:anchor:)``.
package struct ScrollPositionModifier<ID: Hashable>: ViewModifier, ScrollPositionProtocol {
    /// The id of the target at the anchor.
    package let id: Binding<ID?>
    /// The anchor, or `nil` for the top or leading edge.
    package let anchor: UnitPoint?

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }

    package var current: AnyHashable? { id.wrappedValue.map { AnyHashable($0) } }

    package var anchorPoint: UnitPoint { anchor ?? .zero }

    package func accepts(_ identity: AnyHashable) -> Bool { identity.base is ID }

    package func report(_ identity: AnyHashable?) {
        if let identity {
            guard let value = identity.base as? ID else { return }
            id.wrappedValue = value
        } else {
            id.wrappedValue = nil
        }
    }
}

/// A ``ScrollPositionModifier`` of any id type.
@MainActor
package protocol ScrollPositionProtocol {
    /// The id the binding holds now.
    var current: AnyHashable? { get }
    /// The anchor, `(0, 0)` by default.
    var anchorPoint: UnitPoint { get }
    /// Whether an `.id` or `ForEach` id is of the binding's type, so it is a target.
    func accepts(_ identity: AnyHashable) -> Bool
    /// Writes the id the page reported, or `nil`, to the binding.
    func report(_ identity: AnyHashable?)
}
