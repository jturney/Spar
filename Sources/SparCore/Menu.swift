/// A button that opens a list of commands.
///
/// Its content is commands, as in a menu bar: a ``Button`` is a command, a ``Toggle`` a command
/// with a checkmark, and a ``Divider`` a separator. `.disabled(_:)` greys a command out, and
/// `.keyboardShortcut(_:modifiers:)` gives it a shortcut, shown in the menu and working while
/// the view is on screen.
///
/// ```swift
/// Menu("Sort") {
///     Button("By Name") { model.sort = .name }
///     Button("By Date") { model.sort = .date }
///     Divider()
///     Toggle("Descending", isOn: $model.descending)
/// }
/// ```
///
/// The page opens the menu below its button, and the keyboard moves through it: the arrow keys,
/// Home and End, a letter for the next command starting with it, Enter or Space to choose, and
/// Escape to close.
public struct Menu<Label: View, Content: View>: View {
    /// What the menu's button shows.
    package let label: Label
    /// The commands.
    package let content: Content

    /// Creates a menu with a custom label.
    ///
    /// - Parameters:
    ///   - content: The commands.
    ///   - label: What the menu's button shows.
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content()
        self.label = label()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension Menu where Label == Text {
    /// Creates a menu whose button shows a title.
    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }
}

/// A ``Menu``, as the runtime reads it.
@MainActor
package protocol MenuProtocol {
    var menuLabel: any View { get }
    var menuContent: any View { get }
}

extension Menu: MenuProtocol {
    package var menuLabel: any View { label }
    package var menuContent: any View { content }
}
