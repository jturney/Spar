import SparCore

// The grid's plugin elements. Each carries its role and position for assistive technology;
// the renderer in Renderer/src/plugins/datagrid.ts lays them out, sizes the spacers, reports the
// range in view, and moves the focus between cells.

/// The grid: the scrolling element, `role="grid"`.
struct TableElement<Content: View>: PluginElement {
    static var kind: String { "datagrid/table" }
    let rowCount: Int
    let columnCount: Int
    let tracks: String
    let rowHeight: Double?
    let isMultiselectable: Bool
    let onRange: @MainActor (String) -> Void
    let content: Content

    func describe(into element: inout PluginElementDescription) {
        element.attributes["role"] = .string("grid")
        // The header row counts as a row.
        element.attributes["aria-rowcount"] = .int(rowCount + 1)
        element.attributes["aria-colcount"] = .int(columnCount)
        element.attributes["aria-multiselectable"] = isMultiselectable ? .string("true") : .null
        element.attributes["columns"] = .string(tracks)
        element.attributes["row-height"] = rowHeight.map { .double($0) } ?? .null
        let onRange = onRange
        element.actions["spar-range"] = { event in onRange(event.value ?? "") }
        element.content = content
        element.fillsWidth = true
        element.fillsHeight = true
    }
}

/// The rows' group: the rows from `first` to `end` of `count`, which the renderer offsets so
/// each sits where it would if every row were there.
struct BodyElement<Content: View>: PluginElement {
    static var kind: String { "datagrid/body" }
    let first: Int
    let end: Int
    let count: Int
    let content: Content

    func describe(into element: inout PluginElementDescription) {
        element.attributes["role"] = .string("rowgroup")
        element.attributes["first"] = .int(first)
        element.attributes["end"] = .int(end)
        element.attributes["count"] = .int(count)
        element.content = content
    }
}

/// A row, `role="row"`, at its 1-based place among all the rows, the header's included.
struct RowElement<Content: View>: PluginElement {
    static var kind: String { "datagrid/row" }
    let index: Int
    let isHeader: Bool
    /// Whether the row is selected, or `nil` when the table has no selection.
    let selected: Bool?
    let onSelect: (@MainActor (String) -> Void)?
    let content: Content

    func describe(into element: inout PluginElementDescription) {
        element.attributes["role"] = .string("row")
        element.attributes["aria-rowindex"] = .int(index)
        element.attributes["aria-selected"] =
            selected.map { .string($0 ? "true" : "false") } ?? .null
        element.attributes["header"] = .bool(isHeader)
        if let onSelect {
            element.actions["spar-select"] = { event in onSelect(event.value ?? "replace") }
        }
        element.content = content
    }
}

/// A column's header, `role="columnheader"`; activating a sortable one sorts by it.
struct HeaderCellElement: PluginElement {
    static var kind: String { "datagrid/header" }
    let title: String
    let columnIndex: Int
    /// `ascending`, `descending` or `none` for a sortable column; `nil` for one that isn't.
    let sort: String?
    let isNumeric: Bool
    let onActivate: (@MainActor () -> Void)?

    func describe(into element: inout PluginElementDescription) {
        element.attributes["role"] = .string("columnheader")
        element.attributes["aria-colindex"] = .int(columnIndex)
        element.attributes["aria-sort"] = sort.map { .string($0) } ?? .null
        element.attributes["sortable"] = .bool(onActivate != nil)
        element.attributes["numeric"] = .bool(isNumeric)
        if let onActivate {
            element.actions["click"] = { _ in onActivate() }
        }
        element.content = Text(title)
    }
}

/// A cell, `role="gridcell"`, holding the column's view of its row.
struct CellElement: PluginElement {
    static var kind: String { "datagrid/cell" }
    let columnIndex: Int
    let isNumeric: Bool
    let content: any View

    func describe(into element: inout PluginElementDescription) {
        element.attributes["role"] = .string("gridcell")
        element.attributes["aria-colindex"] = .int(columnIndex)
        element.attributes["numeric"] = .bool(isNumeric)
        element.content = content
    }
}
