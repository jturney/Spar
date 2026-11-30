extension View {
    /// Gives this view a context menu: a menu the page opens at the pointer on a right click,
    /// and at the view on Shift+F10 or the Menu key.
    ///
    /// The items are what a ``Menu`` reads: ``Button``, ``Toggle`` and ``Divider``, through any
    /// structure. `.disabled(_:)` greys an item out, `role: .destructive` draws it in the
    /// destructive color, and `.keyboardShortcut(_:modifiers:)` shows a shortcut that the menu
    /// does not register: a context menu is one of many on a page, so the shortcut belongs to
    /// a command elsewhere.
    ///
    /// ```swift
    /// Text(note.title)
    ///     .contextMenu {
    ///         Button("Rename") { rename(note) }
    ///         Divider()
    ///         Button("Delete", role: .destructive) { delete(note) }
    ///     }
    /// ```
    ///
    /// The innermost view with a context menu wins; a view inside it with none shows its
    /// parent's. Text fields and other editable text keep the system's editing menu instead.
    /// Nested menus are not supported.
    public func contextMenu<Items: View>(
        @ViewBuilder menuItems: () -> Items
    ) -> ContextMenuView<Self, Items> {
        ContextMenuView(content: self, items: menuItems())
    }
}

/// A view with a context menu. Create one with ``View/contextMenu(menuItems:)``.
public struct ContextMenuView<Content: View, Items: View>: View {
    /// The view the menu belongs to.
    package let content: Content
    /// The menu's items.
    package let items: Items

    package init(content: Content, items: Items) {
        self.content = content
        self.items = items
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A ``ContextMenuView``, as the runtime reads it.
@MainActor
package protocol ContextMenuProtocol {
    var contextContent: any View { get }
    var contextItems: any View { get }
}

extension ContextMenuView: ContextMenuProtocol {
    package var contextContent: any View { content }
    package var contextItems: any View { items }
}
