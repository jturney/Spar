import Observation
import SparCore

/// A group of fields that reports whether every field's rule passes.
///
/// ```swift
/// Form(isValid: $canSave, showsAllMessages: triedToSave) {
///     CurrencyField("Monthly budget", value: $budget, currency: "USD")
///         .validate { $0 == nil ? "Enter a budget" : nil }
/// }
/// ```
///
/// Each field shows its message once the user has edited it and moved on, so an empty form
/// doesn't open covered in errors; `showsAllMessages` shows every message, as after the user
/// tries to save. `isValid` is written after the update in which validity changed, never
/// while views render.
public struct Form<Content: View>: View {
    @Binding private var isValid: Bool
    private let showsAllMessages: Bool
    private let content: Content
    @State private var context = FormContext()

    /// Creates a form.
    ///
    /// - Parameters:
    ///   - isValid: Set to whether every field inside passes its rule.
    ///   - showsAllMessages: Whether every field shows its message, edited or not.
    ///   - content: The fields, and anything else the form shows.
    public init(
        isValid: Binding<Bool>, showsAllMessages: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        _isValid = isValid
        self.showsAllMessages = showsAllMessages
        self.content = content()
    }

    /// The fields, with the form's context in their environment.
    public var body: some View {
        let context = context
        let isValid = $isValid
        // Each field keeps a line for its message below it, so a small gap separates them.
        VStack(alignment: .leading, spacing: 8) {
            content
        }
        .environment(\.formContext, context)
        .environment(\.formShowsAllMessages, showsAllMessages)
        .onChange(of: context.isValid, initial: true) {
            if isValid.wrappedValue != context.isValid {
                isValid.wrappedValue = context.isValid
            }
        }
    }
}

/// The current error of each field in a form.
@MainActor
@Observable
final class FormContext {
    private var errors: [ObjectIdentifier: String] = [:]

    /// Whether no field has an error.
    var isValid: Bool { errors.isEmpty }

    func set(_ error: String?, for field: FieldID) {
        let key = ObjectIdentifier(field)
        if errors[key] != error {
            errors[key] = error
        }
    }

    func remove(_ field: FieldID) {
        errors[ObjectIdentifier(field)] = nil
    }
}

/// A field's identity in its form, for as long as the field is mounted.
@MainActor
final class FieldID {}

private struct FormContextKey: EnvironmentKey {
    static let defaultValue: FormContext? = nil
}

private struct FormShowsAllMessagesKey: EnvironmentKey {
    static let defaultValue = false
}

private struct FormLocaleKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var formContext: FormContext? {
        get { self[FormContextKey.self] }
        set { self[FormContextKey.self] = newValue }
    }

    var formShowsAllMessages: Bool {
        get { self[FormShowsAllMessagesKey.self] }
        set { self[FormShowsAllMessagesKey.self] = newValue }
    }

    /// The BCP 47 locale fields format and parse for, such as `de-DE`; `nil`, the default, is
    /// the user's.
    public var formLocale: String? {
        get { self[FormLocaleKey.self] }
        set { self[FormLocaleKey.self] = newValue }
    }
}

extension View {
    /// Sets the locale the fields inside format and parse for, such as `de-DE`, instead of the
    /// user's.
    public func formLocale(_ locale: String?) -> some View {
        environment(\.formLocale, locale)
    }
}

/// Reports a field's current error to its form while the field is mounted.
struct ReportsValidity<Content: View>: View {
    let field: FieldID
    let error: String?
    let content: Content
    @Environment(\.formContext) private var context

    var body: some View {
        let context = context
        let field = field
        let error = error
        content
            .onChange(of: error, initial: true) { context?.set(error, for: field) }
            .onDisappear { context?.remove(field) }
    }
}
