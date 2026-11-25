import SparCore

/// A table's grid, given its rows in order: the header, and the rows in the range the page
/// reported, between spacers the page sizes. It owns the range, so a scroll re-renders only
/// the grid, never the sort above it.
struct TableGrid<Row: Identifiable>: View {
    let rows: [Row]
    let columns: [TableColumn<Row>]
    let selection: TableSelection<Row.ID>
    @Binding var sortOrder: [KeyPathComparator<Row>]
    let rowHeight: Double?
    /// The rows rendered: the ones in view, and a margin.
    @State private var range = 0..<TableGrid.initialRows
    /// The row a Shift-click extends the selection from.
    @State private var anchor: Row.ID?

    /// How many rows render before the page has said which are in view.
    static var initialRows: Int { 60 }

    var body: some View {
        let shown = range.clamped(to: 0..<rows.count)
        let range = $range
        TableElement(
            rowCount: rows.count, columnCount: columns.count,
            tracks: columns.map(\.track).joined(separator: " "), rowHeight: rowHeight,
            isMultiselectable: selection.isMultiple,
            onRange: { value in
                if let reported = Self.parseRange(value), reported != range.wrappedValue {
                    range.wrappedValue = reported
                }
            },
            content: GridContent(
                header: header,
                rows: BodyElement(
                    first: shown.lowerBound, end: shown.upperBound, count: rows.count,
                    content: RowsContent(rows: rows, shown: shown, cells: cells(for:index:)))))
    }

    private var header: some View {
        RowElement(
            index: 1, isHeader: true, selected: nil, onSelect: nil,
            content: ForEach(columns.indices, id: \.self) { index in
                header(for: index)
            })
    }

    private func header(for index: Int) -> HeaderCellElement {
        let column = columns[index]
        let sort = sortState(of: column)
        let binding = $sortOrder
        var onActivate: (@MainActor () -> Void)?
        if let comparator = column.comparator {
            onActivate = {
                binding.wrappedValue = Self.toggled(binding.wrappedValue, by: column, comparator)
            }
        }
        return HeaderCellElement(
            title: column.title, columnIndex: index + 1, sort: sort, isNumeric: column.isNumeric,
            onActivate: onActivate)
    }

    /// `ascending`, `descending` or `none` for a sortable column; `nil` for one that isn't.
    private func sortState(of column: TableColumn<Row>) -> String? {
        guard column.comparator != nil else { return nil }
        guard let first = sortOrder.first, first.keyPath == column.keyPath else { return "none" }
        return first.order == .forward ? "ascending" : "descending"
    }

    /// The sort order after a click on a column's header: the column first, reversed if it was
    /// first already, and the rest of the order after it.
    static func toggled(
        _ order: [KeyPathComparator<Row>], by column: TableColumn<Row>,
        _ comparator: (SortOrder) -> KeyPathComparator<Row>
    ) -> [KeyPathComparator<Row>] {
        var rest = order.filter { $0.keyPath != column.keyPath }
        if let first = order.first, first.keyPath == column.keyPath {
            rest.insert(comparator(first.order == .forward ? .reverse : .forward), at: 0)
        } else {
            rest.insert(comparator(.forward), at: 0)
        }
        return rest
    }

    private func cells(for row: Row, index: Int) -> RowElement<RowCells<Row>> {
        let id = row.id
        let selection = selection
        let rows = rows
        let anchor = $anchor
        return RowElement(
            index: index + 2, isHeader: false,
            selected: {
                if case .none = selection { return nil }
                return selection.contains(id)
            }(),
            onSelect: {
                if case .none = selection { return nil }
                return { mode in
                    Self.select(id, mode: mode, in: rows, selection: selection, anchor: anchor)
                }
            }(),
            content: RowCells(row: row, columns: columns))
    }

    /// Applies a click or key on a row: `replace` selects only it, `toggle` adds or removes
    /// it, and `extend` selects the rows from the anchor to it.
    static func select(
        _ id: Row.ID, mode: String, in rows: [Row], selection: TableSelection<Row.ID>,
        anchor: Binding<Row.ID?>
    ) {
        switch selection {
        case .none:
            return
        case .single(let selected):
            selected.wrappedValue = mode == "toggle" && selected.wrappedValue == id ? nil : id
        case .multiple(let selected):
            switch mode {
            case "toggle":
                if selected.wrappedValue.contains(id) {
                    selected.wrappedValue.remove(id)
                } else {
                    selected.wrappedValue.insert(id)
                }
            case "extend":
                guard let from = anchor.wrappedValue,
                    let start = rows.firstIndex(where: { $0.id == from }),
                    let end = rows.firstIndex(where: { $0.id == id })
                else {
                    selected.wrappedValue = [id]
                    break
                }
                selected.wrappedValue = Set(rows[min(start, end)...max(start, end)].map(\.id))
                return
            default:
                selected.wrappedValue = [id]
            }
        }
        anchor.wrappedValue = id
    }

    /// A range the page reported, `first,end`.
    static func parseRange(_ value: String) -> Range<Int>? {
        let parts = value.split(separator: ",")
        guard parts.count == 2, let first = Int(parts[0]), let end = Int(parts[1]), first >= 0,
            end >= first
        else { return nil }
        return first..<end
    }
}

/// The header row, then the body.
struct GridContent<Header: View, Rows: View>: View {
    let header: Header
    let rows: Rows

    var body: some View {
        header
        rows
    }
}

/// The rendered rows, each keyed by its id, so a row keeps its element when a sort moves it.
struct RowsContent<Row: Identifiable, Content: View>: View {
    let rows: [Row]
    let shown: Range<Int>
    let cells: @MainActor (Row, Int) -> Content

    var body: some View {
        // A window onto the rows: a jump or a sort can replace every row in it at once.
        ForEach(shown.map { IndexedRow(row: rows[$0], index: $0) }, id: \.id) { indexed in
            cells(indexed.row, indexed.index)
        }
        .replacingItemsFreely()
    }
}

/// A row with its place in the sorted rows.
struct IndexedRow<Row: Identifiable>: Identifiable {
    let row: Row
    let index: Int
    var id: Row.ID { row.id }
}

/// A row's cells, one per column.
struct RowCells<Row>: View {
    let row: Row
    let columns: [TableColumn<Row>]

    var body: some View {
        ForEach(columns.indices, id: \.self) { index in
            CellElement(
                columnIndex: index + 1, isNumeric: columns[index].isNumeric,
                content: columns[index].cell(row))
        }
    }
}
