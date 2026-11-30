// Popovers: a view's content shown beside it while a binding says so. The runtime renders one
// as an element with the page's `popover` attribute, right after the view it points at, and the
// page opens, places and light-dismisses it ("Popovers" in docs/protocol.md).

extension View {
    /// Presents a popover beside this view while `isPresented` is true.
    ///
    /// The popover is not modal: the rest of the page stays live. A click outside it or Escape
    /// closes it, which sets `isPresented` to `false`; the focus moves into it when it opens and
    /// back to where it was when it closes. Like a sheet's, its content mounts when it opens and
    /// unmounts when it closes, so its state lasts one presentation, and
    /// ``EnvironmentValues/dismiss`` closes it.
    ///
    /// ```swift
    /// Button("Filters") { showing = true }
    ///     .popover(isPresented: $showing) { FilterForm() }
    /// ```
    ///
    /// The popover points at the view it modifies. A view that renders several elements is
    /// pointed at by its last one, so wrap such a view in a stack.
    ///
    /// - Parameters:
    ///   - isPresented: Whether the popover is shown; it sets this to `false` when it closes.
    ///   - edge: The side of the view the popover appears on, so `.bottom` is below. It is a
    ///     preference: the popover flips to the opposite side when there is no room, and then
    ///     stays inside the window.
    ///   - showsArrow: Whether an arrow points from the popover to the view.
    ///   - content: The popover's content.
    public func popover<Content: View>(
        isPresented: Binding<Bool>, edge: Edge = .bottom, showsArrow: Bool = true,
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) -> ModifiedContent<Self, PopoverModifier<Content>> {
        modifier(
            PopoverModifier(
                isPresented: isPresented, edge: edge, showsArrow: showsArrow, popover: content))
    }

    /// Presents a popover for an item beside this view while it isn't `nil`.
    ///
    /// The content is identified by the item's `id`, so a different item while the popover is
    /// shown replaces the content, with fresh state, without closing the popover.
    ///
    /// - Parameters:
    ///   - item: The item to show; the popover sets it to `nil` when it closes.
    ///   - edge: The side of the view the popover appears on; see
    ///     ``popover(isPresented:edge:showsArrow:content:)``.
    ///   - showsArrow: Whether an arrow points from the popover to the view.
    ///   - content: The popover's content for an item.
    public func popover<Item: Identifiable, Content: View>(
        item: Binding<Item?>, edge: Edge = .bottom, showsArrow: Bool = true,
        @ViewBuilder content: @escaping @MainActor (Item) -> Content
    ) -> some View {
        popover(isPresented: item.isPresent(), edge: edge, showsArrow: showsArrow) {
            if let shown = item.wrappedValue {
                ForEach(CollectionOfOne(shown)) { content($0) }
            }
        }
    }
}

/// Shows a popover beside the modified view while `isPresented` is true.
public struct PopoverModifier<PopoverContent: View>: ViewModifier {
    let isPresented: Binding<Bool>
    let edge: Edge
    let showsArrow: Bool
    let popover: @MainActor () -> PopoverContent

    package init(
        isPresented: Binding<Bool>, edge: Edge, showsArrow: Bool,
        popover: @escaping @MainActor () -> PopoverContent
    ) {
        self.isPresented = isPresented
        self.edge = edge
        self.showsArrow = showsArrow
        self.popover = popover
    }

    /// The content, and the popover right after it while presented.
    public func body(content: Content) -> some View {
        let isPresented = isPresented
        PopoverAnchor(
            content: content,
            popover: isPresented.wrappedValue
                ? PopoverPresentation(
                    dismiss: { isPresented.wrappedValue = false }, edge: edge,
                    showsArrow: showsArrow, content: popover())
                : nil)
    }
}

/// The view a popover points at, and the popover right after it while presented. It takes no
/// box of its own, so the content sits in its stack as it would alone.
public struct PopoverAnchor<Content: View, Popover: View>: View {
    package let content: Content
    package let popover: Popover?

    package init(content: Content, popover: Popover?) {
        self.content = content
        self.popover = popover
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A ``PopoverAnchor``, as the runtime reads it.
@MainActor
package protocol PopoverAnchorProtocol {
    /// The content, then the popover while there is one.
    var anchorParts: any View { get }
}

extension PopoverAnchor: PopoverAnchorProtocol {
    package var anchorParts: any View { PopoverAnchorParts(content: content, popover: popover) }
}

/// The anchor's two parts. The popover's place is fixed, so the content keeps its state as the
/// popover comes and goes.
private struct PopoverAnchorParts<Content: View, Popover: View>: View {
    let content: Content
    let popover: Popover?

    var body: some View {
        content
        if let popover {
            popover
        }
    }
}

/// A presented popover: its element, with a `dismiss` that closes it for the content inside.
private struct PopoverPresentation<Content: View>: View {
    let dismiss: @MainActor () -> Void
    let edge: Edge
    let showsArrow: Bool
    let content: Content

    var body: some View {
        PopoverElement(
            edge: edge, onDismiss: dismiss,
            content: PopoverParts(
                showsArrow: showsArrow,
                content: content.environment(\.dismiss, DismissAction(handler: dismiss))))
    }
}

/// A popover's arrow, then its content.
private struct PopoverParts<Content: View>: View {
    let showsArrow: Bool
    let content: Content

    var body: some View {
        if showsArrow {
            PopoverArrow()
        }
        content
    }
}

/// The element of a presented popover.
package struct PopoverElement<Content: View>: View {
    let edge: Edge
    let onDismiss: @MainActor () -> Void
    let content: Content

    package init(edge: Edge, onDismiss: @escaping @MainActor () -> Void, content: Content) {
        self.edge = edge
        self.onDismiss = onDismiss
        self.content = content
    }

    package var body: Never { primitiveBody(of: Self.self) }
}

/// The arrow that points from a popover to its anchor.
package struct PopoverArrow: View {
    package init() {}

    package var body: Never { primitiveBody(of: Self.self) }
}

/// A ``PopoverElement`` of any content type.
@MainActor
package protocol PopoverElementProtocol {
    /// The side of the anchor the popover prefers: `top`, `bottom`, `leading` or `trailing`.
    var popoverSide: String { get }
    var dismissAction: @MainActor () -> Void { get }
    var popoverContent: any View { get }
}

extension PopoverElement: PopoverElementProtocol {
    package var popoverSide: String {
        switch edge {
        case .top: "top"
        case .bottom: "bottom"
        case .leading: "leading"
        case .trailing: "trailing"
        }
    }
    package var dismissAction: @MainActor () -> Void { onDismiss }
    package var popoverContent: any View { content }
}
