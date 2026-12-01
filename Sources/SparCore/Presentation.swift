// Modal presentations: sheets, alerts and confirmation dialogs, each shown while a binding says
// so. The runtime renders them as the page's <dialog>, opened with showModal().

/// The purpose of a button, which sets how it looks and what Escape does in an alert.
public enum ButtonRole: Hashable, Sendable {
    /// Backs out without doing anything. In an alert or confirmation dialog, Escape runs it.
    case cancel
    /// Deletes or discards something, drawn in the destructive color: a solid fill, or, in a
    /// bordered or borderless button style, destructive text on the style's background.
    case destructive
}

/// Closes the sheet a view is in, from ``EnvironmentValues/dismiss``.
///
/// ```swift
/// @Environment(\.dismiss) private var dismiss
/// Button("Done") { dismiss() }
/// ```
///
/// Outside a sheet it reports a warning and does nothing.
@MainActor
public struct DismissAction {
    package let handler: @MainActor () -> Void

    package init(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    /// Closes the sheet.
    public func callAsFunction() {
        handler()
    }
}

private struct DismissKey: EnvironmentKey {
    static var defaultValue: DismissAction {
        DismissAction { print("[Spar] warning: dismiss was called outside a sheet; ignoring it") }
    }
}

/// What a presented sheet's content tells the sheet, such as whether Escape may close it.
@MainActor
package final class PresentationContext {
    package var isDismissDisabled = false

    package init() {}
}

private struct PresentationContextKey: EnvironmentKey {
    static var defaultValue: PresentationContext? { nil }
}

extension EnvironmentValues {
    /// Closes the sheet a view is in; see ``DismissAction``.
    public var dismiss: DismissAction {
        get { self[DismissKey.self] }
        set { self[DismissKey.self] = newValue }
    }

    /// The sheet a view is in, if any.
    package var presentationContext: PresentationContext? {
        get { self[PresentationContextKey.self] }
        set { self[PresentationContextKey.self] = newValue }
    }
}

// MARK: The dialog

/// A modal dialog: a sheet, or an alert or confirmation dialog. Package-internal; the
/// presentation modifiers make them while their binding says so.
package struct PresentationDialog<Content: View>: View {
    package enum Kind: Sendable {
        case sheet, alert
    }

    package let kind: Kind
    /// The accessible name, for an alert its title.
    package let label: String?
    /// What Escape does.
    package let onCancel: @MainActor () -> Void
    package let content: Content

    package init(
        kind: Kind, label: String?, onCancel: @escaping @MainActor () -> Void, content: Content
    ) {
        self.kind = kind
        self.label = label
        self.onCancel = onCancel
        self.content = content
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}

/// A sheet's dialog, with the context its content writes to and a `dismiss` that closes it.
private struct SheetPresentation<Content: View>: View {
    let dismiss: @MainActor () -> Void
    let content: Content
    @State private var context = PresentationContext()

    var body: some View {
        let context = context
        let dismiss = dismiss
        PresentationDialog(
            kind: .sheet, label: nil,
            onCancel: {
                if !context.isDismissDisabled {
                    dismiss()
                }
            },
            content: content.environment(\.dismiss, DismissAction(handler: dismiss))
                .environment(\.presentationContext, context))
    }
}

/// Shows a sheet while `isPresented` is true, and runs `onDismiss` when it closes.
public struct SheetModifier<SheetContent: View>: ViewModifier {
    let isPresented: Binding<Bool>
    let onDismiss: (@MainActor () -> Void)?
    let sheet: @MainActor () -> SheetContent

    /// The content, and the sheet's dialog beside it while presented.
    public func body(content: Content) -> some View {
        let isPresented = isPresented
        let onDismiss = onDismiss
        content.onChange(of: isPresented.wrappedValue) {
            if !isPresented.wrappedValue {
                onDismiss?()
            }
        }
        if isPresented.wrappedValue {
            SheetPresentation(dismiss: { isPresented.wrappedValue = false }, content: sheet())
        }
    }
}

/// Holds back Escape from closing the sheet this view is in while `isDisabled` is true.
private struct DismissDisabler<Content: View>: View {
    let isDisabled: Bool
    let content: Content
    @Environment(\.presentationContext) private var context

    var body: some View {
        let context = context
        let isDisabled = isDisabled
        content
            .onChange(of: isDisabled, initial: true) { context?.isDismissDisabled = isDisabled }
            .onDisappear { context?.isDismissDisabled = false }
    }
}

extension Binding {
    /// Whether an optional value is there; setting it to `false` clears the value.
    @MainActor
    package func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        let item = self
        return Binding<Bool>(
            get: { item.wrappedValue != nil },
            set: { isPresented in
                if !isPresented {
                    item.wrappedValue = nil
                }
            })
    }
}

extension View {
    /// Presents a sheet while `isPresented` is true.
    ///
    /// The sheet's content mounts when it opens and unmounts when it closes, so its state lasts
    /// one presentation. Escape closes it, unless its content says
    /// ``interactiveDismissDisabled(_:)``; inside, ``EnvironmentValues/dismiss`` closes it.
    ///
    /// - Parameters:
    ///   - isPresented: Whether the sheet is shown; the sheet sets it to `false` when it closes.
    ///   - onDismiss: Runs after the sheet closes.
    ///   - content: The sheet's content.
    public func sheet<Content: View>(
        isPresented: Binding<Bool>, onDismiss: (@MainActor () -> Void)? = nil,
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) -> ModifiedContent<Self, SheetModifier<Content>> {
        modifier(SheetModifier(isPresented: isPresented, onDismiss: onDismiss, sheet: content))
    }

    /// Presents a sheet for an item while it isn't `nil`.
    ///
    /// The content is identified by the item's `id`, so a different item while the sheet is
    /// shown replaces the content, with fresh state, without closing the sheet. `onDismiss` runs
    /// only when the sheet closes.
    ///
    /// - Parameters:
    ///   - item: The item to show; the sheet sets it to `nil` when it closes.
    ///   - onDismiss: Runs after the sheet closes.
    ///   - content: The sheet's content for an item.
    public func sheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>, onDismiss: (@MainActor () -> Void)? = nil,
        @ViewBuilder content: @escaping @MainActor (Item) -> Content
    ) -> some View {
        sheet(isPresented: item.isPresent(), onDismiss: onDismiss) {
            if let shown = item.wrappedValue {
                ForEach(CollectionOfOne(shown)) { content($0) }
            }
        }
    }

    /// Stops Escape from closing the sheet this view is in while `isDisabled` is true, for
    /// example while a form has unsaved changes. ``EnvironmentValues/dismiss`` still closes it.
    public func interactiveDismissDisabled(_ isDisabled: Bool = true) -> some View {
        DismissDisabler(isDisabled: isDisabled, content: self)
    }
}

// MARK: Alerts and confirmation dialogs

/// One button of an alert or confirmation dialog. Package-internal: the alert makes them from
/// the ``Button``s it is given, so each one also closes the alert.
package struct AlertButton: View {
    package let label: any View
    package let role: ButtonRole?
    package let action: @MainActor () -> Void
    /// Whether this is the button Return activates: it has the focus when the alert opens.
    package let isDefault: Bool

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}

/// The buttons in an alert's actions, in order. Anything else reports a warning.
@MainActor
private func buttons(in view: any View) -> [(
    label: any View, role: ButtonRole?, action: @MainActor () -> Void
)] {
    if let button = view as? any ButtonProtocol {
        return [(button.labelView, button.buttonRole, button.buttonAction)]
    }
    if let tuple = view as? any TupleViewProtocol {
        return tuple.childViews.flatMap { buttons(in: $0) }
    }
    if let optional = view as? any OptionalViewProtocol {
        return optional.wrappedView.map { buttons(in: $0) } ?? []
    }
    if let conditional = view as? any ConditionalViewProtocol {
        return buttons(in: conditional.activeBranch.view)
    }
    if let forEach = view as? any ForEachProtocol {
        return forEach.identifiedViews.flatMap { buttons(in: $0.view) }
    }
    if view is EmptyView {
        return []
    }
    print(
        "[Spar] warning: an alert's actions hold \(type(of: view)), which isn't a Button; ignoring it"
    )
    return []
}

/// An alert's or confirmation dialog's dialog: the title, the message, and the buttons, with
/// cancel buttons first. Escape runs the cancel button, if there is one, and closes it.
private struct AlertPresentation<Message: View>: View {
    let title: String
    let actions: any View
    let message: Message?
    /// The button added when there's none: OK for an alert, Cancel for a confirmation dialog.
    let fallback: (title: String, role: ButtonRole?)
    let dismiss: @MainActor () -> Void

    var body: some View {
        let dismiss = dismiss
        var given = buttons(in: actions)
        if given.isEmpty || (fallback.role == .cancel && !given.contains { $0.role == .cancel }) {
            given.append((Text(fallback.title), fallback.role, {}))
        }
        let ordered = given.filter { $0.role == .cancel } + given.filter { $0.role != .cancel }
        // Return activates the last button that isn't cancel, unless it's destructive; then the
        // cancel button, so Return never destroys anything.
        let last = ordered.lastIndex { $0.role != .cancel }
        let defaultIndex =
            last.flatMap { ordered[$0].role == .destructive ? nil : $0 }
            ?? ordered.firstIndex { $0.role == .cancel }
        let alertButtons = ordered.enumerated().map { index, button in
            AlertButton(
                label: button.label, role: button.role,
                action: {
                    button.action()
                    dismiss()
                }, isDefault: index == defaultIndex)
        }
        let cancel = ordered.first { $0.role == .cancel }?.action
        return PresentationDialog(
            kind: .alert, label: title,
            onCancel: {
                cancel?()
                dismiss()
            },
            content: VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    if let message {
                        message
                    }
                }
                HStack {
                    Spacer()
                    ForEach(Array(alertButtons.enumerated()), id: \.offset) { $0.element }
                }
            })
    }
}

extension View {
    /// Presents an alert while `isPresented` is true.
    ///
    /// The actions are ``Button``s. Any of them closes the alert after its action runs; a
    /// ``ButtonRole/cancel`` button also runs on Escape. With no buttons, the alert has OK.
    ///
    /// - Parameters:
    ///   - title: The alert's title, also its accessible name.
    ///   - isPresented: Whether the alert is shown; it sets this to `false` when it closes.
    ///   - actions: The alert's buttons.
    ///   - message: Text under the title.
    public func alert<Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> Actions,
        @ViewBuilder message: () -> Message
    ) -> some View {
        presentingAlert(
            title, isPresented: isPresented, actions: actions(), message: message(),
            fallback: ("OK", nil))
    }

    /// Presents an alert with a title and buttons only, while `isPresented` is true.
    public func alert<Actions: View>(
        _ title: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> Actions
    ) -> some View {
        presentingAlert(
            title, isPresented: isPresented, actions: actions(), message: EmptyView?.none,
            fallback: ("OK", nil))
    }

    /// Presents an alert about an item while it isn't `nil`, such as an error.
    public func alert<Item, Actions: View, Message: View>(
        _ title: String, item: Binding<Item?>,
        @ViewBuilder actions: @escaping @MainActor (Item) -> Actions,
        @ViewBuilder message: @escaping @MainActor (Item) -> Message
    ) -> some View {
        presentingAlert(
            title, isPresented: item.isPresent(),
            actions: item.wrappedValue.map(actions), message: item.wrappedValue.map(message),
            fallback: ("OK", nil))
    }

    /// Presents a confirmation dialog while `isPresented` is true: a question with a choice of
    /// actions. It always has a ``ButtonRole/cancel`` button, Cancel if the actions have none,
    /// which Escape runs.
    public func confirmationDialog<Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> Actions,
        @ViewBuilder message: () -> Message
    ) -> some View {
        presentingAlert(
            title, isPresented: isPresented, actions: actions(), message: message(),
            fallback: ("Cancel", .cancel))
    }

    /// Presents a confirmation dialog with a title and buttons only, while `isPresented` is true.
    public func confirmationDialog<Actions: View>(
        _ title: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> Actions
    ) -> some View {
        presentingAlert(
            title, isPresented: isPresented, actions: actions(), message: EmptyView?.none,
            fallback: ("Cancel", .cancel))
    }

    /// Presents a confirmation dialog about an item while it isn't `nil`.
    public func confirmationDialog<Item, Actions: View, Message: View>(
        _ title: String, item: Binding<Item?>,
        @ViewBuilder actions: @escaping @MainActor (Item) -> Actions,
        @ViewBuilder message: @escaping @MainActor (Item) -> Message
    ) -> some View {
        presentingAlert(
            title, isPresented: item.isPresent(),
            actions: item.wrappedValue.map(actions), message: item.wrappedValue.map(message),
            fallback: ("Cancel", .cancel))
    }

    private func presentingAlert<Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>, actions: Actions, message: Message?,
        fallback: (title: String, role: ButtonRole?)
    ) -> some View {
        AlertHost(
            content: self, title: title, isPresented: isPresented, actions: actions,
            message: message, fallback: fallback)
    }
}

/// The view an alert modifier makes: the content, and the alert beside it while presented.
private struct AlertHost<Content: View, Actions: View, Message: View>: View {
    let content: Content
    let title: String
    let isPresented: Binding<Bool>
    let actions: Actions
    let message: Message?
    let fallback: (title: String, role: ButtonRole?)

    var body: some View {
        let isPresented = isPresented
        content
        if isPresented.wrappedValue {
            AlertPresentation(
                title: title, actions: actions, message: message, fallback: fallback,
                dismiss: { isPresented.wrappedValue = false })
        }
    }
}
