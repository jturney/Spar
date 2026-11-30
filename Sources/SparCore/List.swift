// List: a single column of rows, for sidebars, pickers of records and settings.

// MARK: Style

/// How a list is drawn. Apply it with ``View/listStyle(_:)``.
public struct ListStyle: Hashable, Sendable {
    /// The style's name, which is also the class suffix; empty for the default.
    package let name: String

    private init(_ name: String) {
        self.name = name
    }

    /// The default: the sidebar style inside a split view's sidebar column, the plain style
    /// anywhere else.
    public static let automatic = ListStyle("")
    /// Rows the full width of the list, with a divider between them.
    public static let plain = ListStyle("plain")
    /// Rounded rows with a gap between them and no dividers, on a clear background so a window's
    /// vibrancy shows through.
    public static let sidebar = ListStyle("sidebar")
}

/// Sets how the lists in the modified view are drawn. Apply it with ``View/listStyle(_:)``.
public struct ListStyleModifier: ViewModifier, Equatable {
    package let style: ListStyle

    package init(style: ListStyle) {
        self.style = style
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension ListStyleModifier: BuiltinModifier {}

extension View {
    /// Sets how the lists in this view are drawn; the nearest style wins.
    ///
    /// ```swift
    /// List(stations, selection: $station) { Text($0.name) }
    ///     .listStyle(.sidebar)
    /// ```
    public func listStyle(_ style: ListStyle) -> ModifiedContent<Self, ListStyleModifier> {
        modifier(ListStyleModifier(style: style))
    }
}

// MARK: Sections

/// A titled group of the rows of a list that selects its rows.
///
/// ```swift
/// List(
///     sections: [ListSection("Pinned", pinned), ListSection("Recent", recent)],
///     selection: $selected
/// ) { Text($0.name) }
/// ```
///
/// A section is a value, not a view, so the selection stays typed: every row of every section
/// is an element of the one type, selected by its id. A list that selects nothing groups its
/// rows with ``Section`` views instead.
public struct ListSection<Element: Identifiable>: Identifiable {
    /// The section's title, which is also its accessible name.
    public let title: String
    /// The section's rows.
    public let elements: [Element]

    /// Creates a section.
    ///
    /// - Parameters:
    ///   - title: The section's title. Titles identify sections, so two sections of one list
    ///     should not share one.
    ///   - elements: The rows.
    public init(_ title: String, _ elements: [Element]) {
        self.title = title
        self.elements = elements
    }

    /// The section's title.
    public var id: String { title }
}

// MARK: Row height

private struct ListRowHeightKey: EnvironmentKey {
    static let defaultValue: Double? = nil
}

extension EnvironmentValues {
    /// The height of every row of the lists inside, in points; `nil`, the default, lets each row
    /// be as tall as its content.
    public var listRowHeight: Double? {
        get { self[ListRowHeightKey.self] }
        set { self[ListRowHeightKey.self] = newValue }
    }
}

extension View {
    /// Gives every row of the lists in this view one height, in points.
    ///
    /// A list whose rows are all one height can render only the rows in view, as a ``Table``
    /// does: the page knows where every row is without measuring, and asks for the rows it
    /// needs as the list scrolls. Content taller than the row is clipped. Only a list of data
    /// with no sections is rendered this way; any other list renders every row.
    ///
    /// In development builds, a list of over 500 rows with no row height is reported.
    public func listRowHeight(_ points: Double) -> ModifiedContent<
        Self, EnvironmentModifier<Double?>
    > {
        environment(\.listRowHeight, points)
    }
}

// MARK: What a list is made of

/// How the rows of a list are selected, with the row's id and the selection's type erased.
@MainActor
package struct ListSelection {
    /// Whether several rows can be selected.
    package var isMultiple: Bool
    /// Whether the row at an index is selected.
    package var isSelected: @MainActor (Int) -> Bool
    /// Applies the page's request to select the row at an index, in a mode; `anchor` holds the
    /// row a later `extend` starts from.
    package var select: @MainActor (Int, String, Binding<AnyHashable?>) -> Void
}

/// The rows of a list of data, as the list renders them.
@MainActor
package struct ListData {
    /// How many rows there are, in every section.
    package var count: Int
    /// The identity of the row at an index.
    package var id: @MainActor (Int) -> AnyHashable
    /// The view of the row at an index.
    package var row: @MainActor (Int) -> any View
    /// The sections, each with the range of rows it holds; empty when the rows are not grouped.
    package var sections: [(title: String, rows: Range<Int>)]
    /// How the rows are selected, or `nil` when they cannot be.
    package var selection: ListSelection?
}

/// What a list is made of.
@MainActor
package enum ListSource {
    /// Views the list reads its rows from, as a ``ViewBuilder`` made them.
    case content(any View)
    /// Rows of data.
    case data(ListData)
}

// MARK: List

/// A single column of rows.
///
/// A list of data shows one row per element:
///
/// ```swift
/// List(stations, selection: $station) { station in
///     Label(station.name, icon: .house)
/// }
/// .listStyle(.sidebar)
/// ```
///
/// Selection is by the data's own id. A `Binding<ID?>` selects one row and a
/// `Binding<Set<ID>>` several. There are no tags: the row's identity and the selection are the
/// one `ID` type, so a mismatch is a compile error where SwiftUI selects nothing and says
/// nothing. A selection holding ids no longer in the data is left alone, so a filter that hides
/// the selected row does not lose it; the row is just not shown selected.
///
/// A list of views has no selection. Each top-level view of its content, through tuples,
/// conditionals and ``ForEach``, is a row, and a ``Section`` groups rows under a title:
///
/// ```swift
/// List {
///     Section("Pinned") {
///         Text("Inbox")
///         Text("Today")
///     }
///     ForEach(folders) { folder in Text(folder.name) }
/// }
/// ```
///
/// A row is one view; a custom view that is several rows is still one row. Rows of a list that
/// selects hold text, icons, badges and images: a ``Button``, ``Toggle`` or ``TextField`` in one
/// is reported, since a click on it and the row's own selection would fight. A row with controls
/// belongs in a list with no selection.
///
/// Every row is as tall as its content, and every row is rendered. ``View/listRowHeight(_:)``
/// gives all rows one height, which lets a list render only the rows in view.
///
/// The keyboard works as in a native list: the arrow keys, Home, End, Page Up and Page Down move
/// the focus (and, with one row selectable, the selection), Space selects, and a letter moves to
/// the next row that starts with it. A right click acts on the row under the pointer and leaves
/// the selection alone.
public struct List<SelectionValue: Hashable, Content: View>: View {
    package let source: ListSource

    package init(source: ListSource) {
        self.source = source
    }

    /// The list's rows.
    public var body: some View {
        ListBody(source: source)
    }
}

extension List where SelectionValue == Never {
    /// Creates a list from views, each top-level view a row. It has no selection.
    ///
    /// - Parameter content: The rows, and ``Section`` views that group them.
    public init(@ViewBuilder content: () -> Content) {
        self.init(source: .content(content()))
    }
}

/// The rows of a collection of identifiable elements, with a selection over their ids.
@MainActor
private func listData<Data: RandomAccessCollection, Row: View>(
    _ data: Data, selection: RowSelection<Data.Element.ID>,
    rowContent: @escaping @MainActor (Data.Element) -> Row
) -> ListData where Data.Element: Identifiable {
    let element: @MainActor (Int) -> Data.Element = {
        data[data.index(data.startIndex, offsetBy: $0)]
    }
    return ListData(
        count: data.count, id: { AnyHashable(element($0).id) }, row: { rowContent(element($0)) },
        sections: [], selection: listSelection(selection, count: data.count) { element($0).id })
}

/// The elements of every section as one run of rows, with the range of each section.
@MainActor
private func listData<Element: Identifiable, Row: View>(
    sections: [ListSection<Element>], selection: RowSelection<Element.ID>,
    rowContent: @escaping @MainActor (Element) -> Row
) -> ListData {
    var elements: [Element] = []
    var ranges: [(title: String, rows: Range<Int>)] = []
    for section in sections {
        ranges.append((section.title, elements.count..<(elements.count + section.elements.count)))
        elements += section.elements
    }
    let all = elements
    return ListData(
        count: all.count, id: { AnyHashable(all[$0].id) }, row: { rowContent(all[$0]) },
        sections: ranges, selection: listSelection(selection, count: all.count) { all[$0].id })
}

/// A selection with the id's type erased, or `nil` for rows that can't be selected.
@MainActor
private func listSelection<ID: Hashable>(
    _ selection: RowSelection<ID>, count: Int, id: @escaping @MainActor (Int) -> ID
) -> ListSelection? {
    guard selection.isSelectable else { return nil }
    return ListSelection(
        isMultiple: selection.isMultiple,
        isSelected: { selection.contains(id($0)) },
        select: { index, mode, anchor in
            let typed = Binding<ID?>(
                get: { anchor.wrappedValue as? ID },
                set: { anchor.wrappedValue = $0.map { AnyHashable($0) } })
            selection.select(id(index), mode: mode, in: (0..<count).map(id), anchor: typed)
        })
}

extension List where SelectionValue == Never, Content == EmptyView {
    /// Creates a list with one row per element of some data. It has no selection.
    ///
    /// - Parameters:
    ///   - data: The elements, each identified by its `id`.
    ///   - rowContent: Builds the row for one element.
    public init<Data: RandomAccessCollection, Row: View>(
        _ data: Data, @ViewBuilder rowContent: @escaping @MainActor (Data.Element) -> Row
    ) where Data.Element: Identifiable {
        self.init(source: .data(listData(data, selection: .none, rowContent: rowContent)))
    }
}

extension List where Content == EmptyView {
    /// Creates a list that selects one row, with one row per element of some data.
    ///
    /// - Parameters:
    ///   - data: The elements, each identified by its `id`.
    ///   - selection: The selected row's id, `nil` when none is.
    ///   - rowContent: Builds the row for one element.
    public init<Data: RandomAccessCollection, Row: View>(
        _ data: Data, selection: Binding<SelectionValue?>,
        @ViewBuilder rowContent: @escaping @MainActor (Data.Element) -> Row
    ) where Data.Element: Identifiable, Data.Element.ID == SelectionValue {
        self.init(
            source: .data(listData(data, selection: .single(selection), rowContent: rowContent)))
    }

    /// Creates a list that selects several rows, with one row per element of some data.
    ///
    /// - Parameters:
    ///   - data: The elements, each identified by its `id`.
    ///   - selection: The selected rows' ids.
    ///   - rowContent: Builds the row for one element.
    public init<Data: RandomAccessCollection, Row: View>(
        _ data: Data, selection: Binding<Set<SelectionValue>>,
        @ViewBuilder rowContent: @escaping @MainActor (Data.Element) -> Row
    ) where Data.Element: Identifiable, Data.Element.ID == SelectionValue {
        self.init(
            source: .data(listData(data, selection: .multiple(selection), rowContent: rowContent)))
    }

    /// Creates a list of titled sections that selects one row.
    ///
    /// - Parameters:
    ///   - sections: The sections, in order. Row ids should be unique across all of them.
    ///   - selection: The selected row's id, `nil` when none is.
    ///   - rowContent: Builds the row for one element.
    public init<Element: Identifiable, Row: View>(
        sections: [ListSection<Element>], selection: Binding<SelectionValue?>,
        @ViewBuilder rowContent: @escaping @MainActor (Element) -> Row
    ) where Element.ID == SelectionValue {
        self.init(
            source: .data(
                listData(sections: sections, selection: .single(selection), rowContent: rowContent)
            ))
    }

    /// Creates a list of titled sections that selects several rows.
    ///
    /// - Parameters:
    ///   - sections: The sections, in order. Row ids should be unique across all of them.
    ///   - selection: The selected rows' ids.
    ///   - rowContent: Builds the row for one element.
    public init<Element: Identifiable, Row: View>(
        sections: [ListSection<Element>], selection: Binding<Set<SelectionValue>>,
        @ViewBuilder rowContent: @escaping @MainActor (Element) -> Row
    ) where Element.ID == SelectionValue {
        self.init(
            source: .data(
                listData(
                    sections: sections, selection: .multiple(selection), rowContent: rowContent)))
    }
}

// MARK: Parts

/// One element of a list: its root, a row, or a part of a section.
package struct ListPart: View {
    package enum Kind {
        /// The list itself.
        case root(ListRoot)
        /// A titled group of rows; the title names the group.
        case section(title: String?)
        /// A section's header, drawn above its rows.
        case sectionHeader
        /// A section's footer, drawn below its rows.
        case sectionFooter
        /// A row.
        case row(ListRow)
        /// The rows of a windowed list: rows `first` up to `end` of `count`, which the page
        /// offsets to where they would be if every row were rendered.
        case window(first: Int, end: Int, count: Int)
    }

    package let kind: Kind
    package let content: any View

    package init(_ kind: Kind, content: any View) {
        self.kind = kind
        self.content = content
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}

extension ListPart {
    /// A row around `content`. A `.transition` outermost on the content moves to the row's
    /// element, since the row, not its content, enters and leaves with the data.
    @MainActor
    package static func row(_ row: ListRow, content: any View) -> ListPart {
        var row = row
        var content = content
        while let modified = content as? any ModifiedContentProtocol,
            let transition = modified.viewModifier as? TransitionModifier
        {
            row.transition = transition.transition.attributeValue
            content = modified.contentView
        }
        return ListPart(.row(row), content: content)
    }
}

/// What the list's own element says.
package struct ListRoot {
    /// Whether rows can be selected, which makes the list a listbox rather than a list.
    package var isSelectable: Bool
    /// Whether several rows can be selected.
    package var isMultiple: Bool
    /// The one height of every row when the list renders only the rows in view; `nil` when it
    /// renders them all.
    package var rowHeight: Double?
    /// Receives the rows the page asks for, `first,end`, of a windowed list.
    package var onRange: (@MainActor (String) -> Void)?
    /// How many rows the list holds, for the development check on long lists.
    package var rowCount = 0
    /// Whether a row height was given that the list cannot use, as with sections.
    package var ignoresRowHeight = false

    package init(
        isSelectable: Bool, isMultiple: Bool, rowHeight: Double? = nil,
        onRange: (@MainActor (String) -> Void)? = nil, rowCount: Int = 0,
        ignoresRowHeight: Bool = false
    ) {
        self.isSelectable = isSelectable
        self.isMultiple = isMultiple
        self.rowHeight = rowHeight
        self.onRange = onRange
        self.rowCount = rowCount
        self.ignoresRowHeight = ignoresRowHeight
    }
}

/// What a row's element says.
package struct ListRow {
    /// Whether the row is selected, or `nil` when the list has no selection.
    package var selected: Bool?
    /// Asks for the row to be selected, in a mode; `nil` when the list has no selection.
    package var onSelect: (@MainActor (String) -> Void)?
    /// The `data-spar-transition` of the row's enter and exit, from a `.transition` on the row's
    /// view, which lands on the row's element so the whole row plays it.
    package var transition: String?
    /// The row's 1-based place among all the rows, and how many there are, when the list
    /// renders only some of them.
    package var position: (index: Int, of: Int)?

    package init(
        selected: Bool?, onSelect: (@MainActor (String) -> Void)?,
        position: (index: Int, of: Int)? = nil
    ) {
        self.selected = selected
        self.onSelect = onSelect
        self.position = position
    }
}

/// A row of a list of views, or a section of them.
private struct ListEntry {
    var id: AnyHashable
    var view: any View
}

/// The entries of the views a list was made of: each top-level view, through tuples,
/// conditionals and `ForEach`, with a path of where it is as its identity.
@MainActor
private func listEntries(of view: any View, path: [AnyHashable]) -> [ListEntry] {
    if let optional = view as? any OptionalViewProtocol {
        guard let wrapped = optional.wrappedView else { return [] }
        return listEntries(of: wrapped, path: path + ["some"])
    }
    if view is EmptyView {
        return []
    }
    if let tuple = view as? any TupleViewProtocol {
        return tuple.childViews.enumerated().flatMap { index, child in
            listEntries(of: child, path: path + [index])
        }
    }
    if let conditional = view as? any ConditionalViewProtocol {
        let branch = conditional.activeBranch
        return listEntries(of: branch.view, path: path + [branch.isTrue])
    }
    if let forEach = view as? any ForEachProtocol {
        var seen = Set<AnyHashable>()
        return forEach.identifiedViews.flatMap { item -> [ListEntry] in
            guard seen.insert(item.id).inserted else { return [] }
            return listEntries(of: item.view, path: path + [item.id])
        }
    }
    return [ListEntry(id: AnyHashable(path), view: view)]
}

/// How many rows a windowed list renders before the page has said which are in view.
private let listInitialRows = 60

/// A list's rows: the part of a list that changes as the page scrolls or the selection moves.
private struct ListBody: View {
    let source: ListSource
    @State private var anchor: AnyHashable?
    /// The rows rendered, in a windowed list: the ones in view, and a margin.
    @State private var range = 0..<listInitialRows
    @Environment(\.listRowHeight) private var rowHeight

    var body: some View {
        switch source {
        case .content(let content):
            ListPart(
                .root(
                    ListRoot(
                        isSelectable: false, isMultiple: false, ignoresRowHeight: rowHeight != nil)),
                content: ListContentRows(entries: listEntries(of: content, path: [])))
        case .data(let data):
            dataList(data)
        }
    }

    private func dataList(_ data: ListData) -> ListPart {
        // Only rows that are all one height and not grouped can be found without measuring.
        let height = data.sections.isEmpty ? rowHeight.map { max(1, $0) } : nil
        let range = $range
        var onRange: (@MainActor (String) -> Void)?
        var window: Range<Int>?
        if height != nil {
            onRange = { value in
                if let reported = parseRowRange(value), reported != range.wrappedValue {
                    range.wrappedValue = reported
                }
            }
            window = self.range.clamped(to: 0..<data.count)
        }
        let root = ListRoot(
            isSelectable: data.selection != nil,
            isMultiple: data.selection?.isMultiple ?? false, rowHeight: height, onRange: onRange,
            rowCount: data.count, ignoresRowHeight: rowHeight != nil && height == nil)
        return ListPart(
            .root(root), content: ListDataRows(data: data, anchor: $anchor, window: window))
    }
}

/// The rows of a list of views: each entry is a row, or a ``Section`` of rows.
private struct ListContentRows: View {
    let entries: [ListEntry]

    var body: some View {
        ForEach(entries, id: \.id) { entry in
            if let section = entry.view as? any SectionProtocol {
                ListPart(
                    .section(title: section.sectionTitle),
                    content: ListSectionRows(section: section))
            } else {
                ListPart.row(ListRow(selected: nil, onSelect: nil), content: entry.view)
            }
        }
    }
}

/// A ``Section`` in a list of views: its header, its rows and its footer.
private struct ListSectionRows: View {
    let section: any SectionProtocol

    var body: some View {
        if !(section.sectionHeader is EmptyView) {
            ListPart(.sectionHeader, content: section.sectionHeader)
        }
        ForEach(listEntries(of: section.sectionContent, path: []), id: \.id) { entry in
            ListPart.row(ListRow(selected: nil, onSelect: nil), content: entry.view)
        }
        if !(section.sectionFooter is EmptyView) {
            ListPart(.sectionFooter, content: section.sectionFooter)
        }
    }
}

/// The rows of a list of data, in sections or not.
private struct ListDataRows: View {
    let data: ListData
    @Binding var anchor: AnyHashable?
    /// The rows to render, when the list is windowed.
    let window: Range<Int>?

    var body: some View {
        if let window {
            ListPart(
                .window(first: window.lowerBound, end: window.upperBound, count: data.count),
                content: ListDataRange(data: data, rows: window, anchor: $anchor, isWindowed: true))
        } else if data.sections.isEmpty {
            rows(in: 0..<data.count)
        } else {
            ForEach(data.sections, id: \.title) { section in
                ListPart(
                    .section(title: section.title),
                    content: ListDataSection(
                        data: data, title: section.title, rows: section.rows, anchor: $anchor))
            }
        }
    }

    private func rows(in range: Range<Int>) -> some View {
        ListDataRange(data: data, rows: range, anchor: $anchor)
    }
}

/// One section of a list of data: its title as a header, and its rows.
private struct ListDataSection: View {
    let data: ListData
    let title: String
    let rows: Range<Int>
    @Binding var anchor: AnyHashable?

    var body: some View {
        ListPart(.sectionHeader, content: Text(title))
        ListDataRange(data: data, rows: rows, anchor: $anchor)
    }
}

/// A run of a list of data's rows, each keyed by its id.
private struct ListDataRange: View {
    let data: ListData
    let rows: Range<Int>
    @Binding var anchor: AnyHashable?
    var isWindowed = false

    var body: some View {
        let each = ForEach(Array(rows).map { IndexedListRow(index: $0, id: data.id($0)) }, id: \.id)
        {
            entry in
            ListPart.row(row(at: entry.index), content: data.row(entry.index))
        }
        // A window onto the rows: a jump can replace every row in it at once.
        if isWindowed {
            each.replacingItemsFreely()
        } else {
            each
        }
    }

    private func row(at index: Int) -> ListRow {
        let position = isWindowed ? (index + 1, data.count) : nil
        guard let selection = data.selection else {
            return ListRow(selected: nil, onSelect: nil, position: position)
        }
        let anchor = $anchor
        return ListRow(
            selected: selection.isSelected(index),
            onSelect: { mode in selection.select(index, mode, anchor) }, position: position)
    }
}

/// A row of a list of data with its place in the rows.
private struct IndexedListRow {
    let index: Int
    let id: AnyHashable
}
