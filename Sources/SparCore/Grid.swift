/// Rows of cells that line up in columns.
///
/// ```swift
/// Grid(alignment: .leading, columnAlignments: [.trailing, .leading]) {
///     GridRow {
///         Text("Name")
///         Text("Ada Lovelace")
///     }
///     GridRow {
///         Text("Email")
///         Text("ada@example.com")
///     }
///     Divider()
///     GridRow {
///         Text("Notes").gridCellColumns(2)
///     }
/// }
/// ```
///
/// Each ``GridRow`` is a row, and each view in it a cell. The grid has as many columns as the
/// row with the most cells, counting a cell with ``View/gridCellColumns(_:)`` as that many. A
/// column is as wide as its widest cell, and a row as tall as its tallest. A column that holds a
/// cell that is flexible along the row shares the space left over with the other flexible
/// columns, and never gets narrower than its content; rows do the same vertically. A row with
/// fewer cells leaves the cells after them empty.
///
/// A view in a grid that is not in a row is a row of its own, one cell across every column: a
/// `Divider` there draws a line across the grid.
///
/// The grid is flexible along an axis when a column or row is, and is otherwise as large as its
/// columns, rows and spacing.
public struct Grid<Content: View>: View {
    package let alignment: Alignment
    package let horizontalSpacing: Double?
    package let verticalSpacing: Double?
    package let columnAlignments: [HorizontalAlignment]
    package let content: Content

    /// Creates a grid.
    ///
    /// - Parameters:
    ///   - alignment: Where each cell sits inside the space its column and row give it. The
    ///     default is the center.
    ///   - horizontalSpacing: The space between columns in points, or `nil` for the design
    ///     system's default.
    ///   - verticalSpacing: The space between rows in points, or `nil` for the design system's
    ///     default.
    ///   - columnAlignments: The horizontal alignment of each column, from the first, instead of
    ///     `alignment`'s. A column not listed uses `alignment`'s. A cell that is flexible along
    ///     the row fills its column whatever the alignment.
    ///   - content: The rows.
    public init(
        alignment: Alignment = .center, horizontalSpacing: Double? = nil,
        verticalSpacing: Double? = nil, columnAlignments: [HorizontalAlignment] = [],
        @ViewBuilder content: () -> Content
    ) {
        self.alignment = alignment
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
        self.columnAlignments = columnAlignments
        self.content = content()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A row of a ``Grid``: each view in it is a cell.
///
/// A row owns no box, so it cannot be given a background or a frame; give the cells those.
public struct GridRow<Content: View>: View {
    package let content: Content

    /// Creates a row of cells.
    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// Makes the modified view's cell span several columns. Apply it with
/// ``View/gridCellColumns(_:)``.
public struct GridCellColumnsModifier: ViewModifier, Equatable {
    package let count: Int

    package init(count: Int) {
        self.count = count
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Makes this view's cell in a ``Grid`` span `count` columns.
    ///
    /// A count below one is reported as a warning and ignored. A cell that spans past the last
    /// column adds columns to the grid.
    public func gridCellColumns(_ count: Int) -> ModifiedContent<Self, GridCellColumnsModifier> {
        modifier(GridCellColumnsModifier(count: count))
    }
}

/// A ``Grid`` of any content type.
@MainActor
package protocol GridProtocol {
    var gridAlignment: Alignment { get }
    var gridHorizontalSpacing: Double? { get }
    var gridVerticalSpacing: Double? { get }
    var gridColumnAlignments: [HorizontalAlignment] { get }
    var gridContent: any View { get }
}

extension Grid: GridProtocol {
    package var gridAlignment: Alignment { alignment }
    package var gridHorizontalSpacing: Double? { horizontalSpacing }
    package var gridVerticalSpacing: Double? { verticalSpacing }
    package var gridColumnAlignments: [HorizontalAlignment] { columnAlignments }
    package var gridContent: any View { content }
}

/// A ``GridRow`` of any content type.
@MainActor
package protocol GridRowProtocol {
    var rowContent: any View { get }
}

extension GridRow: GridRowProtocol {
    package var rowContent: any View { content }
}
