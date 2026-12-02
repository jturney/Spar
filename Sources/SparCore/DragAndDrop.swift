// Drag and drop between views in one window. The page runs the drag; the payload stays in Swift.

extension View {
    /// Lets the user drag this view, carrying `payload` to a matching
    /// ``View/dropDestination(for:action:isTargeted:)`` in the same window.
    ///
    /// `payload` is read when a drag starts, so it is the value of that moment. It can be any
    /// value: it never leaves Swift, so it needs to be neither `Codable` nor `Sendable`. A drop
    /// destination takes it when it accepts the payload's type.
    ///
    /// A mouse or pen starts a drag once the pointer moves a few points with the button held; a
    /// finger, after a press and hold, so a touch screen still scrolls. The keyboard does the
    /// same move: the view takes the focus, Space or Enter picks it up, the arrow keys or Tab
    /// choose among the places that take it, Enter drops it and Escape cancels. Each place is
    /// named by its ``View/accessibilityLabel(_:)``, or else its text, so give a drop
    /// destination a label when its text doesn't say what it is.
    ///
    /// The keyboard path is for other content: a draggable control (a button, a field, a link,
    /// or a view with a control's role) keeps Space and Enter for its own action, so the
    /// keyboard can't pick it up. An app that wants every move reachable without dragging should
    /// also offer the move as a command, such as a "Move to…" menu or button. That is what
    /// WCAG 2.2's success criterion 2.5.7, Dragging Movements, asks for, and what native apps do.
    ///
    /// The view must render exactly one element.
    public func draggable<Payload>(
        _ payload: @autoclosure @escaping @MainActor () -> Payload
    ) -> some View {
        modifier(DraggableModifier(token: dragTypeToken(Payload.self), payload: { payload() }))
    }

    /// Accepts drops of `Payload` values from ``View/draggable(_:)`` views in the same window.
    ///
    /// While a drag of a `Payload` is over the view, the page highlights it and
    /// `isTargeted(true)` is called; `isTargeted(false)` follows when the drag leaves it or ends.
    /// A drag of another type of value neither highlights the view nor reaches `action`.
    ///
    /// ```swift
    /// VStack {
    ///     ForEach(todo) { card in CardRow(card: card).draggable(card) }
    /// }
    /// .dropDestination(for: Card.self) { cards, _ in
    ///     move(cards, to: .todo)
    ///     return true
    /// }
    /// ```
    ///
    /// The view must render exactly one element.
    ///
    /// - Parameters:
    ///   - type: The type of value this view takes.
    ///   - action: Called with the dropped values, one today, and where the drop landed, from
    ///     the view's top-left corner. Return whether the drop was accepted. The page has
    ///     finished the drag by the time this runs, so the result is for the app's own use.
    ///   - isTargeted: Called with `true` when a matching drag comes over the view and with
    ///     `false` when it leaves or ends.
    public func dropDestination<Payload>(
        for type: Payload.Type = Payload.self,
        action: @escaping @MainActor ([Payload], Point) -> Bool,
        isTargeted: @escaping @MainActor (Bool) -> Void = { _ in }
    ) -> some View {
        modifier(
            DropDestinationModifier(
                token: dragTypeToken(Payload.self),
                accept: { payloads, point in
                    let typed = payloads.compactMap { $0 as? Payload }
                    guard typed.count == payloads.count else { return nil }
                    return action(typed, point)
                },
                isTargeted: isTargeted))
    }
}

/// The token the page matches a drag to its drop destinations by: the payload type's
/// module-qualified name. It is opaque to the page, which only compares two of them.
package func dragTypeToken<Payload>(_ type: Payload.Type) -> String {
    _typeName(type, qualified: true)
}

/// Makes the modified view draggable. Apply it with ``View/draggable(_:)``.
package struct DraggableModifier: ViewModifier {
    /// The payload type's token.
    package let token: String
    /// Reads the payload when a drag starts.
    package let payload: @MainActor () -> Any

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// Makes the modified view a drop destination. Apply it with
/// ``View/dropDestination(for:action:isTargeted:)``.
package struct DropDestinationModifier: ViewModifier {
    /// The token of the payload type it takes.
    package let token: String
    /// Hands the dropped values to the app's action, or returns `nil` when one of them is not
    /// of the type it takes.
    package let accept: @MainActor ([Any], Point) -> Bool?
    /// Called when a matching drag comes over the view and when it leaves or ends.
    package let isTargeted: @MainActor (Bool) -> Void

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}
