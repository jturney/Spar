# DataGrid

`SparDataGrid` is a plugin module (`docs/plugins.md`): `Table`, rows of data in columns with sorting, selection and keyboard navigation, which renders only the rows in view.
An app imports `SparDataGrid` and lists `DataGridPlugin` in `App.plugins`.
`Examples/Ledger` shows 10,000 transactions in one.

## A table

```swift
Table(transactions, selection: $selected, sortOrder: $sortOrder) {
    TableColumn("Date", value: \.date).width(120)
    TableColumn("Payee", value: \.payee)
    TableColumn("Amount", value: \.cents) { Text(dollars($0.cents)) }
        .numeric()
        .width(min: 120, max: 160)
}
```

The API follows SwiftUI's `Table`, so code written for it reads the same.

- Rows are `Identifiable`. `selection` is a `Binding<ID?>` for one row, a `Binding<Set<ID>>` for several, or left out.
  Selection is by id, so it follows a row wherever a sort moves it.
- `TableColumn("Title", value: \.keyPath)` shows the value as text and sorts by it; with a closure, it shows its own view and still sorts by the value.
  `TableColumn("Title") { row in ... }` shows a view and doesn't sort.
- `.numeric()` right-aligns a column and gives its digits one width, so numbers line up.
- `.width(_:)` fixes a column's width in points; `.width(min:ideal:max:)` gives a range, and a column with neither takes an equal share of the room, at least 80 points.
- The table fills the space it's offered and scrolls inside it.
- Text too long for its column ends in an ellipsis, in cells and headers alike; hovering a cell whose text is cut shows all of it, as the cell's title.
  Assistive technology reads the whole text either way, since it's all in the page.

## Sorting

`sortOrder` is a `[KeyPathComparator<Row>]`; clicking a sortable column's header, or Enter or Space on it, sorts by that column, and again reverses it.
The header shows the order with `aria-sort` and an arrow.

The table sorts the rows itself, for display: an app passes them in any order, and code that sorts its data itself, as SwiftUI code does, still works.
The sort is stable: rows that compare equal keep their order in the data, whatever the sort algorithm, since ties are broken by that order.

`KeyPathComparator` is Foundation's on macOS.
In Wasm it's `SparDataGrid`'s own, built on FoundationEssentials' `SortComparator`, with the same initializer and `keyPath` and `order`: Foundation's is in FoundationInternationalization there, which brings ICU and takes a small app from about 1.2 MB to 11.9 MB compressed.
A Wasm app that also imports FoundationInternationalization names this one `SparDataGrid.KeyPathComparator`.

## Rendering only the rows in view

Every row is one height: the `--spar-table-row-height` token, or `.tableRowHeight(_:)` in points.
Content taller than a row is clipped.
With one height, the page knows where every row is without measuring:

- `datagrid/body` is the full height of all the rows, and offsets the rendered ones to where they belong, so the scroll bar is right.
- The page works out the rows in view from the scroll position, and asks Swift for a new range, a `spar-range` event with `first,end`, when the view comes within half a margin of the edge of the rows rendered, or when far more are rendered than needed.
  The margin is a screen of rows on each side, so scrolling costs a round trip every half screen or so.
- The table sorts in its own view and keeps the range in a child, so a scroll re-renders only the rows, never the sort.
- The rows' `ForEach` is marked as a window onto the data, since a jump or a sort can replace every row in it at once, which would otherwise look like unstable ids to the runtime's development checks.

## Keyboard, selection and assistive technology

- The grid is `role="grid"` with `aria-rowcount` and `aria-colcount` for all its rows, the header included, since most rows aren't in the page; each row has `aria-rowindex`, and each cell `aria-colindex`.
  Headers are `columnheader`, cells `gridcell`, the rows' group `rowgroup`; a table that selects several rows is `aria-multiselectable`, and its rows carry `aria-selected`.
- One cell takes the Tab key.
  Arrow keys move the focus between cells, Home and End to the row's ends, Control-Home and Control-End to the grid's corners, and Page Up and Page Down by a screen.
  Moving to a row that isn't rendered scrolls it into view, and the focus lands once Swift has rendered it.
- A click selects a row; with several, Command or Control toggles one and Shift extends from the last row selected, without selecting the text between.
  With one, moving the focus to another row selects it; with several, Space toggles the focused row and Shift with an arrow extends.
- The page sends a selection as a `spar-select` event on the row: `replace`, `toggle` or `extend`.

## Shared with `List`

The selection gestures (which mode a click, Space or a move of the focus asks for, the `spar-select` request, and the Shift-click that selects no text) are `Renderer/src/selection.ts`, and Swift turns a request into a selection in `RowSelection` in `SparCore`; `List` uses both.
The windowing arithmetic (the rows in view, when to ask for a new range, and the scroll position that reveals a row) is `Renderer/src/windowing.ts`, which `List` uses when it is given a row height; `spar-range` and the offset body work the same way there.
`Table` behaves as before.

## The renderer

`Renderer/src/plugins/datagrid.ts` defines `datagrid/table`, which scrolls, reports the range and handles the keyboard and clicks; `datagrid/body`, which offsets the rows; and `datagrid/row`, `datagrid/header` and `datagrid/cell`.
Their layout is in `Renderer/css/components.css`, from tokens: `--spar-color-selection` for selected rows and `--spar-table-row-height`.
