import SparCore

// The fields' values are Foundation's `Decimal`, so apps get it with the fields: from
// FoundationEssentials in Wasm, which keeps the rest of Foundation, and ICU's megabytes, out of
// the binary; from all of Foundation elsewhere, Linux included.
#if os(WASI)
    @_exported import FoundationEssentials
#else
    @_exported import Foundation
#endif

/// A field for an amount of money in one currency, formatted as the user types.
///
/// ```swift
/// CurrencyField("Monthly budget", value: $budget, currency: "USD")
///     .validate { $0 == nil ? "Enter a budget" : nil }
/// ```
///
/// The value is an exact `Decimal`, `nil` when the field is empty. The currency's code sets its
/// symbol and how many decimals it takes: two for USD, none for JPY.
public struct CurrencyField: View {
    private let label: String
    @Binding private var value: Decimal?
    private let currency: String
    private var allowsNegative = false
    private var rule: (@MainActor (Decimal?) -> String?)?

    /// Creates a currency field.
    ///
    /// - Parameters:
    ///   - label: The field's label.
    ///   - value: The amount, `nil` when the field is empty.
    ///   - currency: The ISO 4217 currency code, such as `USD`.
    public init(_ label: String, value: Binding<Decimal?>, currency: String) {
        self.label = label
        _value = value
        self.currency = currency
    }

    /// Checks the value with a rule that returns a message when it's wrong, `nil` when it's fine.
    public func validate(_ rule: @escaping @MainActor (Decimal?) -> String?) -> Self {
        var copy = self
        copy.rule = rule
        return copy
    }

    /// Lets the user type a negative amount. Off by default.
    public func allowsNegative(_ allows: Bool = true) -> Self {
        var copy = self
        copy.allowsNegative = allows
        return copy
    }

    /// The field.
    public var body: some View {
        FieldBody(value: $value, rule: rule, canonical: { $0.map { "\($0)" } ?? "" }) { input in
            NumberInput(
                format: "currency", currency: currency, decimals: nil, label: label,
                value: input.text, locale: input.locale, message: input.message,
                allowsNegative: allowsNegative,
                onInput: { input.report(Decimal(string: $0)) }, onLeave: input.leave)
        }
    }
}

/// A field for a percentage, formatted as the user types.
///
/// The value is the fraction the percentage stands for, as an exact `Decimal`: `5.25%` is
/// `0.0525`. It's `nil` when the field is empty.
public struct PercentField: View {
    private let label: String
    @Binding private var value: Decimal?
    private var decimals = 2
    private var allowsNegative = false
    private var rule: (@MainActor (Decimal?) -> String?)?

    /// Creates a percent field.
    ///
    /// - Parameters:
    ///   - label: The field's label.
    ///   - value: The fraction, `nil` when the field is empty.
    public init(_ label: String, value: Binding<Decimal?>) {
        self.label = label
        _value = value
    }

    /// Checks the value with a rule that returns a message when it's wrong, `nil` when it's fine.
    public func validate(_ rule: @escaping @MainActor (Decimal?) -> String?) -> Self {
        var copy = self
        copy.rule = rule
        return copy
    }

    /// How many decimals the percentage may have: 2 by default, so `5.25%`.
    public func decimals(_ decimals: Int) -> Self {
        var copy = self
        copy.decimals = max(0, decimals)
        return copy
    }

    /// Lets the user type a negative percentage. Off by default.
    public func allowsNegative(_ allows: Bool = true) -> Self {
        var copy = self
        copy.allowsNegative = allows
        return copy
    }

    /// The field.
    public var body: some View {
        FieldBody(value: $value, rule: rule, canonical: { $0.map { "\($0)" } ?? "" }) { input in
            NumberInput(
                format: "percent", currency: nil, decimals: decimals, label: label,
                value: input.text, locale: input.locale, message: input.message,
                allowsNegative: allowsNegative,
                onInput: { input.report(Decimal(string: $0)) }, onLeave: input.leave)
        }
    }
}

/// A field for a day on the calendar, with the browser's date picker.
public struct DateField: View {
    private let label: String
    @Binding private var value: CalendarDate?
    private var rule: (@MainActor (CalendarDate?) -> String?)?

    /// Creates a date field.
    ///
    /// - Parameters:
    ///   - label: The field's label.
    ///   - value: The date, `nil` when the field is empty.
    public init(_ label: String, value: Binding<CalendarDate?>) {
        self.label = label
        _value = value
    }

    /// Checks the value with a rule that returns a message when it's wrong, `nil` when it's fine.
    public func validate(_ rule: @escaping @MainActor (CalendarDate?) -> String?) -> Self {
        var copy = self
        copy.rule = rule
        return copy
    }

    /// The field.
    public var body: some View {
        FieldBody(value: $value, rule: rule, canonical: { $0?.iso ?? "" }) { input in
            DateInput(
                label: label, value: input.text, message: input.message,
                onInput: { input.report(CalendarDate(iso: $0)) }, onLeave: input.leave)
        }
    }
}

/// What a field's body gives its element: the text to show, the message, and the callbacks.
struct FieldInput<Value: Equatable> {
    let text: String
    let message: String?
    let locale: String?
    let report: @MainActor (Value?) -> Void
    let leave: @MainActor () -> Void
}

/// The part every field shares: the echo guard, the touched state, the message rule and the
/// report of the field's validity to its form. A field's body gives it the binding, the rule,
/// how the value is written for the page, and the element to draw from a ``FieldInput``.
struct FieldBody<Value: Equatable, Content: View>: View {
    @Binding var value: Value?
    let rule: (@MainActor (Value?) -> String?)?
    let canonical: (Value?) -> String
    /// Brings the value into bounds when the user leaves the field; `nil` for no bounds.
    var normalize: ((Value?) -> Value?)?
    let content: (FieldInput<Value>) -> Content
    @State private var echo = EchoGuard<Value?>()
    @State private var touched = false
    @State private var field = FieldID()
    @Environment(\.formLocale) private var locale
    @Environment(\.formShowsAllMessages) private var showsAllMessages

    init(
        value: Binding<Value?>, rule: (@MainActor (Value?) -> String?)?,
        canonical: @escaping (Value?) -> String,
        normalize: ((Value?) -> Value?)? = nil,
        @ViewBuilder content: @escaping (FieldInput<Value>) -> Content
    ) {
        _value = value
        self.rule = rule
        self.canonical = canonical
        self.normalize = normalize
        self.content = content
    }

    var body: some View {
        let error = rule?(value)
        let binding = $value
        let echo = echo
        let touched = $touched
        let normalize = normalize
        ReportsValidity(
            field: field, error: error,
            content: content(
                FieldInput(
                    text: echo.text(for: value, canonical: canonical),
                    message: touched.wrappedValue || showsAllMessages ? error : nil,
                    locale: locale,
                    report: { parsed in
                        echo.reported(parsed)
                        binding.wrappedValue = parsed
                    },
                    leave: {
                        touched.wrappedValue = true
                        if let normalize {
                            let bounded = normalize(binding.wrappedValue)
                            if bounded != binding.wrappedValue {
                                binding.wrappedValue = bounded
                            }
                        }
                    })))
    }
}

/// Keeps a field from sending the page back its own edits.
///
/// The page formats as the user types and reports each edit; the binding's new value then
/// re-renders the field. Sending that value back could overwrite text typed since, so the field
/// sends a value only when the app changed it: when it differs from the last one the user typed.
/// It's a cache the field's body reads and updates, not state: changing it re-renders nothing.
@MainActor
final class EchoGuard<Value: Equatable> {
    private var reported: Value?
    private var hasReported = false
    private var sent = ""

    /// The value to give the page: the last one sent, if `value` is the user's own edit.
    func text(for value: Value, canonical: (Value) -> String) -> String {
        if hasReported, reported == value {
            return sent
        }
        hasReported = false
        sent = canonical(value)
        return sent
    }

    /// Notes a value the user typed.
    func reported(_ value: Value) {
        reported = value
        hasReported = true
    }
}

/// A currency, percent or decimal field's element.
struct NumberInput: PluginElement {
    static let kind = "forms/number"
    let format: String
    let currency: String?
    let decimals: Int?
    let label: String
    let value: String
    let locale: String?
    let message: String?
    let allowsNegative: Bool
    /// A decimal field's fewest fraction digits, shown once the value is finished.
    var minDecimals: Int?
    /// Whether a decimal field groups thousands; `nil` for the other formats.
    var grouping: Bool?
    /// The canonical step of a decimal field's Up and Down keys.
    var step: String?
    let onInput: @MainActor (String) -> Void
    let onLeave: @MainActor () -> Void

    func describe(into element: inout PluginElementDescription) {
        element.attributes["min-decimals"] = minDecimals.map { .int($0) } ?? .null
        element.attributes["grouping"] = grouping.map { .string($0 ? "true" : "false") } ?? .null
        element.attributes["step"] = step.map { .string($0) } ?? .null
        element.attributes["format"] = .string(format)
        element.attributes["currency"] = currency.map { .string($0) } ?? .null
        element.attributes["decimals"] = decimals.map { .int($0) } ?? .null
        element.attributes["label"] = .string(label)
        element.attributes["locale"] = locale.map { .string($0) } ?? .null
        element.attributes["message"] = message.map { .string($0) } ?? .null
        element.attributes["negative"] = .bool(allowsNegative)
        element.properties["value"] = .string(value)
        let onInput = onInput
        let onLeave = onLeave
        element.actions["input"] = { event in onInput(event.value ?? "") }
        element.actions["focusout"] = { _ in onLeave() }
    }
}

/// A date field's element.
struct DateInput: PluginElement {
    static let kind = "forms/date"
    let label: String
    let value: String
    let message: String?
    let onInput: @MainActor (String) -> Void
    let onLeave: @MainActor () -> Void

    func describe(into element: inout PluginElementDescription) {
        element.attributes["label"] = .string(label)
        element.attributes["message"] = message.map { .string($0) } ?? .null
        element.properties["value"] = .string(value)
        let onInput = onInput
        let onLeave = onLeave
        element.actions["input"] = { event in onInput(event.value ?? "") }
        element.actions["focusout"] = { _ in onLeave() }
    }
}
