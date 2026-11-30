extension View {
    /// Puts a toolbar at the top of this view.
    ///
    /// The bar is part of the page, in the place the modifier is: a row above the view's content
    /// that stays at the top while the column that holds it scrolls. Nothing is hoisted to the
    /// window, so the items keep this view's `@State` and environment, and a toolbar on a screen
    /// of a ``NavigationStack`` goes away with the screen. To get a bar at the top of a column of a
    /// ``NavigationSplitView``, put the modifier on that column's content, not on the split view.
    ///
    /// ```swift
    /// NoteList(notes: notes)
    ///     .toolbar {
    ///         ToolbarItem(placement: .navigation) {
    ///             Button { goBack() } label: { Label("Back", icon: .arrowLeft).labelStyle(.iconOnly) }
    ///                 .help("Back")
    ///         }
    ///         ToolbarItem(placement: .principal) { Text("Notes").font(.headline) }
    ///         ToolbarItem(placement: .primaryAction) {
    ///             Button { add() } label: { Label("New note", icon: .plus).labelStyle(.iconOnly) }
    ///                 .help("New note")
    ///         }
    ///     }
    /// ```
    ///
    /// The items are ``ToolbarItem`` and ``ToolbarItemGroup`` views, through any structure
    /// (`if`, `ForEach`); a view that is neither is an item with the ``ToolbarItemPlacement/automatic``
    /// placement. A view that wraps a `ToolbarItem` in its own body, or puts a modifier on one,
    /// counts as that plain view. Buttons in the bar are borderless unless they say otherwise, and
    /// every control in it is a Tab stop; the arrow keys, Home and End also move among the buttons.
    ///
    /// ``View/navigationTitle(_:)`` is not drawn in the bar: the title is the window's or the tab's.
    /// To show a title in the bar, make it a `.principal` item. There is no automatic back button or
    /// sidebar toggle, and no overflow menu: every item stays in the bar.
    public func toolbar<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> ToolbarView<Self, Content> {
        ToolbarView(base: self, items: content())
    }
}

/// A view with a toolbar at its top. Create one with ``View/toolbar(content:)``.
public struct ToolbarView<Base: View, Items: View>: View {
    private let base: Base
    private let items: Items

    package init(base: Base, items: Items) {
        self.base = base
        self.items = items
    }

    /// The bar, then the view, in a stack with no space between them.
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ToolbarBar(items: items)
            base
        }
        .modifier(ToolbarFrameModifier())
    }
}

/// Where a ``ToolbarItem`` sits in the bar.
///
/// Only the placements that mean something in a desktop window exist. A sheet's buttons are
/// ordinary views in the sheet's content.
public struct ToolbarItemPlacement: Hashable, Sendable {
    package let name: String

    private init(_ name: String) {
        self.name = name
    }

    /// Where the bar puts an item that doesn't say: the trailing end.
    public static let automatic = ToolbarItemPlacement("automatic")
    /// The leading end: navigation controls, such as a back button.
    public static let navigation = ToolbarItemPlacement("navigation")
    /// The middle, which takes the space the other items leave: a title or a segmented control.
    public static let principal = ToolbarItemPlacement("principal")
    /// The trailing end: the actions the view is mostly for.
    public static let primaryAction = ToolbarItemPlacement("primaryAction")
    /// The trailing end, before the primary actions.
    public static let secondaryAction = ToolbarItemPlacement("secondaryAction")
}

/// A view in a toolbar, in a place. Use it in the closure of ``View/toolbar(content:)``.
///
/// Items of one placement keep the order they have in the closure. A `ToolbarItem` is an ordinary
/// view, so its content has its own state and environment. Used anywhere but a toolbar's
/// closure, it is just its content.
public struct ToolbarItem<Content: View>: View {
    package let placement: ToolbarItemPlacement
    package let content: Content

    /// Creates an item.
    ///
    /// - Parameters:
    ///   - placement: Where the item sits in the bar.
    ///   - content: The item's views, side by side.
    public init(
        placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content
    ) {
        self.placement = placement
        self.content = content()
    }

    /// The content.
    public var body: some View { content }
}

/// Several views in a toolbar, in one place. It places its content as ``ToolbarItem`` does, and
/// is its own type for the call sites that read better with a group.
public struct ToolbarItemGroup<Content: View>: View {
    package let placement: ToolbarItemPlacement
    package let content: Content

    /// Creates a group of items.
    ///
    /// - Parameters:
    ///   - placement: Where the items sit in the bar.
    ///   - content: The views, side by side.
    public init(
        placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content
    ) {
        self.placement = placement
        self.content = content()
    }

    /// The content.
    public var body: some View { content }
}

/// A toolbar's bar. The runtime reads its items into clusters.
package struct ToolbarBar<Items: View>: View {
    package let items: Items

    package init(items: Items) {
        self.items = items
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}

/// Marks the stack that holds a bar and the view below it.
package struct ToolbarFrameModifier: ViewModifier, Equatable {
    package init() {}

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// A ``ToolbarBar`` of any item type.
@MainActor
package protocol ToolbarBarProtocol {
    var barItems: any View { get }
}

extension ToolbarBar: ToolbarBarProtocol {
    package var barItems: any View { items }
}

/// A ``ToolbarItem`` or ``ToolbarItemGroup`` of any content type.
@MainActor
package protocol ToolbarItemProtocol {
    var itemPlacement: ToolbarItemPlacement { get }
    var itemContent: any View { get }
}

extension ToolbarItem: ToolbarItemProtocol {
    package var itemPlacement: ToolbarItemPlacement { placement }
    package var itemContent: any View { content }
}

extension ToolbarItemGroup: ToolbarItemProtocol {
    package var itemPlacement: ToolbarItemPlacement { placement }
    package var itemContent: any View { content }
}
