// What a view does when it is tapped or clicked: a pointer or a finger, never the keyboard.

extension View {
    /// Calls `action` when the user taps or clicks this view `count` times in a row.
    ///
    /// ```swift
    /// NoteCard(note: note)
    ///     .onTapGesture { selection = note.id }
    /// ```
    ///
    /// The page decides what is a tap, with no round trip: a click with the primary button, or a
    /// tap of a finger, whose click count is `count`. A double tap is the second click of a
    /// double click, so a view with both a double and a single tap hears a single tap first.
    ///
    /// - A click that starts on a control inside the view runs that control and not this
    ///   action: a button, a link, a field, a menu, a picker, a toggle, a disclosure group, any
    ///   element with a control's role, and any view inside with its own tap or click handler.
    ///   So a card stays tappable while its own buttons and menus keep working.
    /// - The click that ends a drag of ``View/draggable(_:)`` is not a tap.
    /// - Like SwiftUI, it is for a pointer and a finger only: the keyboard can't reach it and
    ///   assistive technology isn't told of it, and it doesn't change the cursor. Offer the same
    ///   action as a ``Button`` too, such as a button inside the view or a command in a menu, so
    ///   that everyone can reach it.
    ///
    /// The view must render exactly one element. A count below 1 is ignored with a warning.
    ///
    /// - Parameters:
    ///   - count: The number of taps or clicks in a row that call `action`. The default is 1.
    ///   - action: What to do.
    public func onTapGesture(
        count: Int = 1, perform action: @escaping @MainActor () -> Void
    ) -> some View {
        modifier(TapGestureModifier(count: count, action: action))
    }
}

/// Calls an action when the modified view is tapped. Apply it with
/// ``View/onTapGesture(count:perform:)``.
package struct TapGestureModifier: ViewModifier {
    /// The number of taps or clicks in a row that call `action`.
    package let count: Int
    /// What to do.
    package let action: @MainActor () -> Void

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}
