/// The kinds of field whose submission an ``View/onSubmit(of:_:)`` action responds to.
///
/// ```swift
/// Form { ... }
///     .onSubmit(of: [.text, .search]) { runQuery() }
/// ```
public struct SubmitTriggers: OptionSet, Sendable {
    /// The bits of the set.
    public let rawValue: Int

    /// Creates a set from its bits.
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// The user pressed Return in a ``TextField`` or a ``SecureField``.
    public static let text = SubmitTriggers(rawValue: 1 << 0)
    /// The user pressed Return in a ``SearchField``, including the one that
    /// ``View/searchable(text:placement:prompt:debounce:onSubmit:)`` adds.
    public static let search = SubmitTriggers(rawValue: 1 << 1)
}

extension View {
    /// Runs an action when the user submits a text field inside this view.
    ///
    /// The action applies to the fields in the modified view, however deep, as in SwiftUI.
    /// Return in a single-line ``TextField`` or ``SecureField`` submits it, unless the key
    /// belongs to text composition (an input method choosing a character) or a modifier key is
    /// held. A ``TextEditor`` keeps Return for new lines and never submits. A field with no
    /// matching action keeps Return as it always did.
    ///
    /// The text the user typed is in the field's binding before the action runs, also on a
    /// server, so the action can read it.
    ///
    /// ```swift
    /// TextField("Tag", text: $tag)
    ///     .onSubmit { addTag(tag) }
    /// ```
    ///
    /// The modifier can be used more than once, on the field or on a container. When several
    /// apply to one field, all of them run, from the one nearest the field out to the
    /// outermost, in one turn of the event loop. A ``SearchField`` created with an `onSubmit`
    /// of its own runs that one first.
    ///
    /// - Parameters:
    ///   - triggers: The kinds of field that run the action. The default is ``SubmitTriggers/text``.
    ///   - action: What to do.
    public func onSubmit(
        of triggers: SubmitTriggers = .text, _ action: @escaping @MainActor () -> Void
    ) -> some View {
        modifier(SubmitModifier(triggers: triggers, action: action))
    }
}

/// Runs an action when a field below is submitted. Apply it with
/// ``View/onSubmit(of:_:)``.
package struct SubmitModifier: ViewModifier {
    /// The kinds of field that run the action.
    package let triggers: SubmitTriggers
    /// What to do.
    package let action: @MainActor () -> Void

    /// Built-in modifiers have no body.
    package func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// A submit action a field below hears, as the modifiers above it passed it down.
package struct SubmitAction {
    /// The kinds of field that run the action.
    package let triggers: SubmitTriggers
    /// What to do.
    package let action: @MainActor () -> Void

    package init(triggers: SubmitTriggers, action: @escaping @MainActor () -> Void) {
        self.triggers = triggers
        self.action = action
    }
}
