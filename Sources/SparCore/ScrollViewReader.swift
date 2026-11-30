/// Where ``ScrollViewProxy/scrollTo(_:anchor:)`` puts its target in the scroll view.
public enum ScrollAnchor: Sendable {
    /// Scrolls as little as needed to show the target, and not at all if it is already in view.
    case nearest
    /// Puts the target at the leading edge of the scroll view, the top for a vertical one.
    case top
    /// Centers the target in the scroll view.
    case center
    /// Puts the target at the trailing edge of the scroll view, the bottom for a vertical one.
    case bottom

    /// The alignment name the `scrollIntoView` call takes.
    package var alignment: String {
        switch self {
        case .nearest: "nearest"
        case .top: "start"
        case .center: "center"
        case .bottom: "end"
        }
    }
}

/// Scrolls the scroll views below a ``ScrollViewReader``, from its content.
///
/// Targets are the ids of a `ForEach` and the values given to ``View/id(_:)``.
@MainActor
public struct ScrollViewProxy {
    package let scroll: @MainActor (AnyHashable, ScrollAnchor) -> Void

    package init(scroll: @escaping @MainActor (AnyHashable, ScrollAnchor) -> Void) {
        self.scroll = scroll
    }

    /// Scrolls the nearest scroll view above the view with this id so that the view is at
    /// `anchor`, after the frame being built, so a view that is new in it can be a target.
    ///
    /// The id is looked for below the ``ScrollViewReader`` this proxy came from, among a
    /// `ForEach`'s ids and the values given to ``View/id(_:)``, in order of appearance. An id
    /// that matches nothing is reported as a warning once, and nothing scrolls. Only that one
    /// scroll view moves; the page, and any scroll view around it, stay where they are. The
    /// scroll does not animate.
    ///
    /// - Parameters:
    ///   - id: The id of the view to scroll to.
    ///   - anchor: Where in the scroll view to put it.
    public func scrollTo<ID: Hashable>(_ id: ID, anchor: ScrollAnchor = .nearest) {
        scroll(AnyHashable(id), anchor)
    }
}

/// A view that gives its content a ``ScrollViewProxy`` to scroll the scroll views inside it.
///
/// ```swift
/// ScrollViewReader { proxy in
///     VStack {
///         Button("Jump to the end") { proxy.scrollTo("last", anchor: .bottom) }
///         ScrollView {
///             ForEach(rows) { Text($0.name) }
///             Text("The end").id("last")
///         }
///     }
/// }
/// ```
///
/// The reader adds no element of its own.
public struct ScrollViewReader<Content: View>: View {
    package let content: @MainActor (ScrollViewProxy) -> Content

    /// Creates a reader.
    ///
    /// - Parameter content: Builds the content from the proxy. It runs again whenever the reader
    ///   updates.
    public init(@ViewBuilder content: @escaping @MainActor (ScrollViewProxy) -> Content) {
        self.content = content
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A ``ScrollViewReader`` of any content type.
@MainActor
package protocol ScrollViewReaderProtocol {
    func readerContent(proxy: ScrollViewProxy) -> any View
}

extension ScrollViewReader: ScrollViewReaderProtocol {
    package func readerContent(proxy: ScrollViewProxy) -> any View { content(proxy) }
}
