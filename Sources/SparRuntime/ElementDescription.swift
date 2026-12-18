import SparCore
import SparProtocol

/// Everything the renderer needs to know about one primitive's element, as plain data.
///
/// The runtime emits a new element from a description, and diffs two descriptions of the same
/// element to emit only the ops for what changed.
struct ElementDescription: Equatable {
    var kind: String
    var classes: [String] = []
    var attributes: [String: PatchBatchBuilder.Value] = [:]
    var styles: [String: PatchBatchBuilder.Value] = [:]
    /// The content of the one text node the element owns, if any.
    var text: String?
    /// The value of a text input.
    var inputValue: String?
    /// Whether a ``FocusState`` wants this control focused. Not sent as such: the runtime calls
    /// `focus` or `blur` when it changes.
    var wantsFocus = false
    /// Whether the control's value is Swift's to correct after every edit, so the element is
    /// rendered again after one: the binding may hold a different value from the one the page
    /// reported, which no state change would otherwise say.
    var correctsEdits = false
    /// Whether the element's value is a secret, which is never sent to the page: `inputValue`
    /// is the empty string, to clear it, or `nil`.
    var isSecret = false
    /// A digest of the secret the binding holds, so the runtime can tell text the user typed
    /// from text the app set. A digest, not the text, so no copy of the secret is kept here.
    var secretDigest: Int?
    /// The document a PDF viewer shows, sent to the page in chunks when it changes.
    var pdf: PDFContent?
    /// Whether this is a popover's element, which the page opens with `showPopover`.
    var isPopover: Bool { attributes["popover"] != nil && classes.contains("spar-popover") }
}

/// What a handler does with an event.
typealias EventAction = @MainActor (EventPayload) -> Void

/// The axes along which a view takes all the space it is offered, those along which it gives up
/// size to its siblings because a scroll view inside it can, and whether it can be narrower than
/// its content on one line.
struct Fill: OptionSet, Hashable {
    let rawValue: UInt8

    static let horizontal = Fill(rawValue: 1 << 0)
    static let vertical = Fill(rawValue: 1 << 1)
    /// A scroll view along the horizontal axis is inside, so this view may be narrower than its
    /// content: the scroll view shrinks and nothing else does.
    static let shrinksHorizontally = Fill(rawValue: 1 << 2)
    /// The same along the vertical axis.
    static let shrinksVertically = Fill(rawValue: 1 << 3)
    /// Along a row, this view can be narrower than its content on one line: a `Text`, a menu
    /// `Picker`, or a container with one inside. There is no vertical counterpart.
    static let compressesHorizontally = Fill(rawValue: 1 << 4)

    /// The shrink axes that go with the flexible ones in `self`.
    var shrinking: Fill {
        var result: Fill = []
        if contains(.horizontal) { result.insert(.shrinksHorizontally) }
        if contains(.vertical) { result.insert(.shrinksVertically) }
        return result
    }

    /// The classes that tell the layout CSS.
    var classes: [String] {
        (contains(.horizontal) ? ["spar-fill-h"] : [])
            + (contains(.vertical) ? ["spar-fill-v"] : [])
            + (contains(.shrinksHorizontally) ? ["spar-shrink-h"] : [])
            + (contains(.shrinksVertically) ? ["spar-shrink-v"] : [])
            + (contains(.compressesHorizontally) ? ["spar-compress-h"] : [])
    }
}

/// How an element's flexibility follows from the elements inside it. See `docs/layout.md`.
enum LayoutRule: Equatable {
    /// Flexible along exactly these axes, whatever it holds.
    case fixed(Fill)
    /// Flexible along its parent stack's axis; the stack accounts for that.
    case spacer
    /// Flexible across its parent stack's axis, as a line spanning the stack; the stack accounts
    /// for that.
    case divider
    /// Flexible where a child is; a `Spacer` child counts along the stack's axis only.
    case stack(StackAxis)
    /// Flexible where its content is, except along `blocks`, and always along `forces`. The
    /// same holds for compressibility: `blocks` may include `.compressesHorizontally`, which
    /// stops it passing through, and `forces` may include it.
    case wrapper(forces: Fill, blocks: Fill)
    /// A grid: flexible along an axis where a column or row of its cells is, which the runtime
    /// also sends as the grid's tracks.
    case grid(GridLayout)
    /// A grid's row, which owns no box: its children are the grid's cells.
    case gridRow
}

/// What the runtime needs to know about a grid to work out its tracks and place its cells.
struct GridLayout: Equatable {
    /// How a cell is placed horizontally in a column that `columnAlignments` does not name.
    var alignment: HorizontalAlignment
    /// The alignment of each column from the first.
    var columnAlignments: [HorizontalAlignment]
}

/// A primitive rendered as one element, with its handlers and the view inside it, if any.
struct ElementRendering {
    var description: ElementDescription
    var actions: [String: EventAction] = [:]
    var content: (any View)?
    var layout: LayoutRule = .fixed([])
    /// Whether this element takes the focus binding from the context, so views inside it don't.
    var takesFocus = false
    /// The shortcut that clicks this element, for a button.
    var shortcut: KeyboardShortcut?
    /// Problems the element's view has, which the graph reports once each.
    var warnings: [String] = []
    /// Where the attributes of built-in modifiers above this element go.
    var attributeTarget = AttributeTarget.element
    /// The axes along which the element offers its content no bound: a scroll view's content
    /// along its scroll axes. See "Unbounded axes" in `docs/layout.md`.
    var unboundsContent: Fill = []
    /// The axes along which the element offers its content a bound again, whatever is around
    /// it: a frame with a finite size or maximum, or a box that has its own size.
    var boundsContent: Fill = []
}

/// Where the attributes a built-in modifier sets, such as a label or a spoken value, land when
/// the first element below it is a wrapper around the control they describe.
enum AttributeTarget {
    /// On the element itself.
    case element
    /// On the element's content instead: the next element down that takes them.
    case content
    /// Nowhere: the element only decorates the control.
    case none
}

/// The rendering with the `data-spar-transition` a `.transition` above it sets, if any.
func withTransition(_ rendering: ElementRendering, _ transition: String?) -> ElementRendering {
    guard let transition else { return rendering }
    var rendering = rendering
    rendering.description.attributes["data-spar-transition"] = .string(transition)
    return rendering
}
