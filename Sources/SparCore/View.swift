/// A piece of user interface, described as a value.
///
/// A composite view describes its content in ``body``. Primitive views such as ``Text`` and
/// ``VStack`` have a body of type `Never`; the runtime renders them directly.
///
/// ```swift
/// struct Greeting: View {
///     let name: String
///
///     var body: some View {
///         Text("Hello, \(name)").font(.title)
///     }
/// }
/// ```
@MainActor
public protocol View {
    /// The type of view this view's content is made of.
    associatedtype Body: View

    /// The content of the view, rebuilt whenever state it reads changes.
    @ViewBuilder var body: Body { get }
}

extension Never: View {
    /// `Never` has no values, so this is never called.
    public var body: Never { self }
}

/// Stops with a clear message when code asks a primitive view for its body.
///
/// The runtime renders primitive views directly and never evaluates their bodies, so reaching
/// this is a bug in the caller, not a recoverable condition.
package func primitiveBody<V>(of type: V.Type) -> Never {
    preconditionFailure("\(V.self) is a primitive view; its body is never evaluated")
}
