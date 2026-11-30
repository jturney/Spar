/// Gives the modified view an explicit identity. Apply it with ``View/id(_:)``.
public struct IdentityModifier: ViewModifier {
    /// The identity value, type-erased.
    package let identity: AnyHashable

    package init(identity: AnyHashable) {
        self.identity = identity
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Gives this view an explicit identity, replacing the one its position in the view tree
    /// gives it.
    ///
    /// While the value stays equal, the view updates in place and keeps its `@State`. When it
    /// changes to an unequal value, the view and everything below it are removed and mounted
    /// again from scratch, with fresh state and new elements, as if it were a different view.
    /// Use that to reset a screen when the thing it shows changes:
    ///
    /// ```swift
    /// EditorView(document: document)
    ///     .id(document.id)
    /// ```
    public func id<ID: Hashable>(_ id: ID) -> ModifiedContent<Self, IdentityModifier> {
        modifier(IdentityModifier(identity: AnyHashable(id)))
    }
}
