import SparCore

// Sorting uses Foundation's types, so apps get them with the table: from FoundationEssentials in
// Wasm, which keeps the rest of Foundation, and ICU's megabytes, out of the binary; from all of
// Foundation elsewhere, Linux included, where FoundationEssentials alone lacks
// `KeyPathComparator`.
#if os(WASI)
    @_exported import FoundationEssentials
#else
    @_exported import Foundation
#endif

/// Rows of data in columns, with sorting, selection and keyboard navigation, that renders only
/// the rows in view.
///
/// ```swift
/// Table(transactions, selection: $selected, sortOrder: $sortOrder) {
///     TableColumn("Date", value: \.date)
///     TableColumn("Payee", value: \.payee)
///     TableColumn("Amount", value: \.cents) { Text(dollars($0.cents)) }
///         .numeric()
/// }
/// ```
///
/// The table shows `rows` in `sortOrder`, sorting them itself. The sort is stable: rows that
/// compare equal keep the order they have in `rows`. Selection is by row id, so it follows a row
/// wherever a sort moves it. Every row is the same height, the `--spar-table-row-height` token
/// unless `tableRowHeight(_:)` sets one, and only the rows in view, with a margin, are rendered. The table fills the space it's offered and
/// scrolls inside it.
public struct Table<Row: Identifiable>: View {
    private let rows: [Row]
    private let columns: [TableColumn<Row>]
    private let selection: TableSelection<Row.ID>
    @Binding private var sortOrder: [KeyPathComparator<Row>]
    @Environment(\.tableRowHeight) private var rowHeight

    /// Creates a table whose user can select one row.
    ///
    /// - Parameters:
    ///   - rows: The rows, in any order.
    ///   - selection: The selected row's id, `nil` when none is.
    ///   - sortOrder: The order to show the rows in, first comparator first; clicking a
    ///     column's header changes it.
    ///   - columns: The columns, left to right.
    public init(
        _ rows: [Row], selection: Binding<Row.ID?>,
        sortOrder: Binding<[KeyPathComparator<Row>]> = .constant([]),
        @TableColumnBuilder<Row> columns: () -> [TableColumn<Row>]
    ) {
        self.rows = rows
        self.columns = columns()
        self.selection = .single(selection)
        _sortOrder = sortOrder
    }

    /// Creates a table whose user can select several rows.
    ///
    /// - Parameters:
    ///   - rows: The rows, in any order.
    ///   - selection: The selected rows' ids.
    ///   - sortOrder: The order to show the rows in, first comparator first; clicking a
    ///     column's header changes it.
    ///   - columns: The columns, left to right.
    public init(
        _ rows: [Row], selection: Binding<Set<Row.ID>>,
        sortOrder: Binding<[KeyPathComparator<Row>]> = .constant([]),
        @TableColumnBuilder<Row> columns: () -> [TableColumn<Row>]
    ) {
        self.rows = rows
        self.columns = columns()
        self.selection = .multiple(selection)
        _sortOrder = sortOrder
    }

    /// Creates a table without selection.
    ///
    /// - Parameters:
    ///   - rows: The rows, in any order.
    ///   - sortOrder: The order to show the rows in, first comparator first; clicking a
    ///     column's header changes it.
    ///   - columns: The columns, left to right.
    public init(
        _ rows: [Row], sortOrder: Binding<[KeyPathComparator<Row>]> = .constant([]),
        @TableColumnBuilder<Row> columns: () -> [TableColumn<Row>]
    ) {
        self.rows = rows
        self.columns = columns()
        self.selection = .none
        _sortOrder = sortOrder
    }

    /// The grid, with the rows sorted. Sorting happens here, and scrolling happens in the grid,
    /// so scrolling never sorts again.
    public var body: some View {
        TableGrid(
            rows: Self.sorted(rows, by: sortOrder), columns: columns, selection: selection,
            sortOrder: $sortOrder, rowHeight: rowHeight.map { max(1, $0) })
    }

    /// The rows in order, by each comparator in turn, then by their order in `rows`: a stable
    /// sort, whatever the sort algorithm.
    static func sorted(_ rows: [Row], by order: [KeyPathComparator<Row>]) -> [Row] {
        guard !order.isEmpty else { return rows }
        let indices = rows.indices.sorted { left, right in
            for comparator in order {
                switch comparator.compare(rows[left], rows[right]) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: continue
                }
            }
            return left < right
        }
        return indices.map { rows[$0] }
    }
}

/// How a table's rows are selected.
@MainActor
enum TableSelection<ID: Hashable> {
    case none
    case single(Binding<ID?>)
    case multiple(Binding<Set<ID>>)

    func contains(_ id: ID) -> Bool {
        switch self {
        case .none: false
        case .single(let selected): selected.wrappedValue == id
        case .multiple(let selected): selected.wrappedValue.contains(id)
        }
    }

    var isMultiple: Bool {
        if case .multiple = self { true } else { false }
    }
}

/// A column of a ``Table``: its title, the view for each row's cell, and how it sorts.
public struct TableColumn<Row> {
    let title: String
    let cell: @MainActor (Row) -> any View
    /// Makes the comparator a click on the header sorts by, in an order.
    let comparator: ((SortOrder) -> KeyPathComparator<Row>)?
    /// The key path the column sorts by, to find it in a sort order.
    let keyPath: PartialKeyPath<Row>?
    var isNumeric = false
    var track = "minmax(80px, 1fr)"

    /// A column that shows and sorts by a value, as text.
    public init<Value: Comparable>(_ title: String, value: any KeyPath<Row, Value> & Sendable) {
        self.init(title, value: value) { row in Text("\(row[keyPath: value])") }
    }

    /// A column that sorts by a value and shows each row with a view of its own.
    public init<Value: Comparable, Content: View>(
        _ title: String, value: any KeyPath<Row, Value> & Sendable,
        @ViewBuilder content: @escaping @MainActor (Row) -> Content
    ) {
        self.title = title
        cell = { content($0) }
        comparator = { order in KeyPathComparator(value, order: order) }
        keyPath = value
    }

    /// A column that shows each row with a view of its own, and doesn't sort.
    public init<Content: View>(
        _ title: String, @ViewBuilder content: @escaping @MainActor (Row) -> Content
    ) {
        self.title = title
        cell = { content($0) }
        comparator = nil
        keyPath = nil
    }

    /// Shows numbers: right-aligned, with every digit the same width, so they line up.
    public func numeric(_ isNumeric: Bool = true) -> Self {
        var copy = self
        copy.isNumeric = isNumeric
        return copy
    }

    /// Sets the column's width in points: `ideal` alone is a fixed width; otherwise the column
    /// takes its share of the room between `min` and `max`.
    public func width(min: Double? = nil, ideal: Double? = nil, max: Double? = nil) -> Self {
        var copy = self
        if let ideal, min == nil, max == nil {
            copy.track = "\(Self.points(ideal))"
        } else {
            let low = Self.points(min ?? 0)
            let high = max.map(Self.points) ?? (ideal.map(Self.points) ?? "1fr")
            copy.track = "minmax(\(low), \(high))"
        }
        return copy
    }

    /// Sets a fixed width in points.
    public func width(_ width: Double) -> Self {
        self.width(ideal: width)
    }

    private static func points(_ value: Double) -> String {
        let clamped = Swift.max(0, value.isFinite ? value : 0)
        return clamped.rounded() == clamped ? "\(Int(clamped))px" : "\(clamped)px"
    }
}

/// Builds a table's columns.
@resultBuilder
public enum TableColumnBuilder<Row> {
    /// The columns, in order.
    public static func buildBlock(_ columns: TableColumn<Row>...) -> [TableColumn<Row>] {
        columns
    }

    /// Columns built in a loop or an `if`.
    public static func buildArray(_ groups: [[TableColumn<Row>]]) -> [TableColumn<Row>] {
        groups.flatMap { $0 }
    }

    /// One column.
    public static func buildExpression(_ column: TableColumn<Row>) -> [TableColumn<Row>] {
        [column]
    }

    /// Columns.
    public static func buildBlock(_ groups: [TableColumn<Row>]...) -> [TableColumn<Row>] {
        groups.flatMap { $0 }
    }

    /// A column shown only sometimes.
    public static func buildOptional(_ columns: [TableColumn<Row>]?) -> [TableColumn<Row>] {
        columns ?? []
    }

    /// One of two sets of columns.
    public static func buildEither(first columns: [TableColumn<Row>]) -> [TableColumn<Row>] {
        columns
    }

    /// One of two sets of columns.
    public static func buildEither(second columns: [TableColumn<Row>]) -> [TableColumn<Row>] {
        columns
    }
}

private struct TableRowHeightKey: EnvironmentKey {
    static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    /// The height of every row of the tables inside, in points; `nil`, the default, is the
    /// `--spar-table-row-height` token.
    public var tableRowHeight: Double? {
        get { self[TableRowHeightKey.self] }
        set { self[TableRowHeightKey.self] = newValue }
    }
}

extension View {
    /// Sets the height of every row of the tables inside, in points. A table renders only the
    /// rows in view by knowing where each one is, so all its rows are this height; a cell's
    /// content taller than that is clipped.
    public func tableRowHeight(_ height: Double?) -> some View {
        environment(\.tableRowHeight, height)
    }
}
