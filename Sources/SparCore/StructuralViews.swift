/// A view with no content.
public struct EmptyView: View {
    /// Creates an empty view.
    public init() {}

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// Several views side by side, each keeping its own type and position.
///
/// ``ViewBuilder`` makes one for a block with more than one view. The position of each element
/// is part of its identity.
public struct TupleView<each Content: View>: View {
    /// The views, in order.
    package let content: (repeat each Content)

    /// Creates a tuple of views.
    public init(_ content: repeat each Content) {
        self.content = (repeat each content)
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// One of two views, chosen by an `if`-`else` or `switch`.
///
/// Both branches stay in the type, so switching branches changes identity in a way the runtime
/// can see: one subtree is unmounted and the other mounted.
public struct ConditionalView<TrueContent: View, FalseContent: View>: View {
    package enum Storage {
        case trueContent(TrueContent)
        case falseContent(FalseContent)
    }

    package let storage: Storage

    package init(storage: Storage) {
        self.storage = storage
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension Optional: View where Wrapped: View {
    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}
