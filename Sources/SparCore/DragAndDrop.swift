// Drag and drop between views in one window. The page runs the drag; the payload stays in Swift.

extension View {
    /// Lets the user drag this view, carrying `payload` to a matching
    /// ``View/dropDestination(for:action:validate:isTargeted:onDropState:)`` in the same window.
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
    /// A destination can also refuse a value of its type by what it is, such as a full bin or a
    /// card that is already there. `validate` decides as the drag starts, and the page shows the
    /// refusal at once: the view is dimmed, the pointer over it says no, and its reason is read
    /// out to the keyboard and to assistive technologies. Releasing on a refusing destination
    /// ends the drag without a drop. `onDropState` follows every drag of the type, so the view
    /// can show its own state too:
    ///
    /// ```swift
    /// BinView(bin: bin, state: state)
    ///     .dropDestination(for: Card.self) { cards, _ in
    ///         move(cards, to: bin)
    ///         return true
    ///     } validate: { card in
    ///         bin.isFull ? .refuse(reason: "\(bin.name) is full") : .accept
    ///     } onDropState: { newState in
    ///         state = newState
    ///     }
    /// ```
    ///
    /// The view must render exactly one element.
    ///
    /// - Parameters:
    ///   - type: The type of value this view takes.
    ///   - action: Called with the dropped values, one today, and where the drop landed, from
    ///     the view's top-left corner. Return whether the drop was accepted. The page has
    ///     finished the drag by the time this runs, so the result is for the app's own use.
    ///     It is never called with a value that `validate` refuses.
    ///   - validate: Decides whether the view takes the dragged value, with a reason when it
    ///     doesn't. It is called when a drag of the type starts, when the view appears or
    ///     renders again during one, and once more before `action`. Until the page hears its
    ///     answer, the view takes the drag as any destination would; the check before `action`
    ///     still refuses a drop that came first. It accepts every value by default.
    ///   - isTargeted: Called with `true` when a matching drag comes over the view and with
    ///     `false` when it leaves or ends. A refusing destination is targeted too.
    ///   - onDropState: Called with the view's ``DropState`` whenever it changes: as a drag of
    ///     the type starts, whether or not it is over the view, as it comes over the view and
    ///     leaves, when the verdict changes, and when the drag ends. It is also called with
    ///     ``DropState/idle`` when the view goes away during a drag.
    public func dropDestination<Payload>(
        for type: Payload.Type = Payload.self,
        action: @escaping @MainActor ([Payload], Point) -> Bool,
        validate: @escaping @MainActor (Payload) -> DropVerdict = { _ in .accept },
        isTargeted: @escaping @MainActor (Bool) -> Void = { _ in },
        onDropState: @escaping @MainActor (DropState) -> Void = { _ in }
    ) -> some View {
        modifier(
            DropDestinationModifier(
                token: dragTypeToken(Payload.self),
                accept: { payloads, point in
                    let typed = payloads.compactMap { $0 as? Payload }
                    guard typed.count == payloads.count else { return nil }
                    return action(typed, point)
                },
                validate: { payload in
                    guard let typed = payload as? Payload else { return nil }
                    return validate(typed)
                },
                isTargeted: isTargeted,
                onDropState: onDropState))
    }
}

/// Whether a drop destination takes a dragged value. Return it from the `validate` closure of
/// ``View/dropDestination(for:action:validate:isTargeted:onDropState:)``.
public enum DropVerdict: Equatable, Sendable {
    /// The destination takes the value.
    case accept
    /// The destination refuses the value. The page reads `reason` out with the destination's
    /// name, so write it as a short sentence a person would say, such as "The bin is full".
    case refuse(reason: String)
}

/// Where a drop destination stands in the drag in progress, which
/// ``View/dropDestination(for:action:validate:isTargeted:onDropState:)`` reports.
public enum DropState: Equatable, Sendable {
    /// No drag of the destination's type is running.
    case idle
    /// A drag of the destination's type is running and the destination takes its value.
    /// `isTargeted` says whether the drag is over it.
    case accepting(isTargeted: Bool)
    /// A drag of the destination's type is running and the destination refuses its value, for
    /// `reason`. `isTargeted` says whether the drag is over it.
    case refusing(reason: String, isTargeted: Bool)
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
/// ``View/dropDestination(for:action:validate:isTargeted:onDropState:)``.
package struct DropDestinationModifier: ViewModifier {
    /// The token of the payload type it takes.
    package let token: String
    /// Hands the dropped values to the app's action, or returns `nil` when one of them is not
    /// of the type it takes.
    package let accept: @MainActor ([Any], Point) -> Bool?
    /// The app's verdict on a dragged value, or `nil` when it is not of the type it takes.
    package let validate: @MainActor (Any) -> DropVerdict?
    /// Called when a matching drag comes over the view and when it leaves or ends.
    package let isTargeted: @MainActor (Bool) -> Void
    /// Called with the view's state in the drag whenever it changes.
    package let onDropState: @MainActor (DropState) -> Void

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}
