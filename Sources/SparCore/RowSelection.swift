// How the rows of a list or table are selected: one place that turns the page's request into a
// new selection, shared by `List` and `Table`.

/// How a collection of rows is selected, by the rows' ids.
@MainActor
package enum RowSelection<ID: Hashable> {
    case none
    case single(Binding<ID?>)
    case multiple(Binding<Set<ID>>)

    /// Whether the row with this id is selected.
    package func contains(_ id: ID) -> Bool {
        switch self {
        case .none: false
        case .single(let selected): selected.wrappedValue == id
        case .multiple(let selected): selected.wrappedValue.contains(id)
        }
    }

    /// Whether the rows can be selected at all.
    package var isSelectable: Bool {
        if case .none = self { false } else { true }
    }

    /// Whether several rows can be selected.
    package var isMultiple: Bool {
        if case .multiple = self { true } else { false }
    }

    /// Applies a click or key on a row, in the mode the page asked for.
    ///
    /// - `replace` selects only the row.
    /// - `toggle` adds the row or removes it. With one row selectable, it deselects the row
    ///   when it is the selected one.
    /// - `extend` selects the rows from the anchor to the row; with no anchor, or one that is
    ///   not among the rows, only the row.
    /// - `all` selects every row, when several can be selected, and does nothing otherwise.
    ///
    /// Any other mode is `replace`. Every mode but `all` and a successful `extend` makes the row
    /// the anchor that the next `extend` starts from.
    ///
    /// - Parameters:
    ///   - id: The row's id.
    ///   - mode: The mode, as the page named it.
    ///   - ids: The ids of all the rows, in the order they are shown.
    ///   - anchor: Where the row a later `extend` starts from is kept.
    package func select(
        _ id: ID, mode: String, in ids: [ID], anchor: Binding<ID?>
    ) {
        switch self {
        case .none:
            return
        case .single(let selected):
            if mode == "all" {
                return
            }
            selected.wrappedValue = mode == "toggle" && selected.wrappedValue == id ? nil : id
        case .multiple(let selected):
            switch mode {
            case "all":
                selected.wrappedValue = Set(ids)
                return
            case "toggle":
                if selected.wrappedValue.contains(id) {
                    selected.wrappedValue.remove(id)
                } else {
                    selected.wrappedValue.insert(id)
                }
            case "extend":
                guard let from = anchor.wrappedValue,
                    let start = ids.firstIndex(of: from),
                    let end = ids.firstIndex(of: id)
                else {
                    selected.wrappedValue = [id]
                    break
                }
                selected.wrappedValue = Set(ids[min(start, end)...max(start, end)])
                return
            default:
                selected.wrappedValue = [id]
            }
        }
        anchor.wrappedValue = id
    }
}

/// A range of rows the page reported, `first,end`, or `nil` for text that is not one.
package func parseRowRange(_ value: String) -> Range<Int>? {
    let parts = value.split(separator: ",")
    guard parts.count == 2, let first = Int(parts[0]), let end = Int(parts[1]), first >= 0,
        end >= first
    else { return nil }
    return first..<end
}
