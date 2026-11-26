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
    @State private var echo = EchoGuard<Decimal?>()
    @State private var touched = false
    @State private var field = FieldID()
    @Environment(\.formLocale) private var locale
    @Environment(\.formShowsAllMessages) private var showsAllMessages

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
        let error = rule?(value)
        let binding = $value
        let echo = echo
        let touched = $touched
        ReportsValidity(
            field: field, error: error,
            content: NumberInput(
                format: "currency", currency: currency, decimals: nil, label: label,
                value: echo.text(for: value) { $0.map { "\($0)" } ?? "" }, locale: locale,
                message: touched.wrappedValue || showsAllMessages ? error : nil,
                allowsNegative: allowsNegative,
                onInput: { text in
                    let parsed = Decimal(string: text)
                    echo.reported(parsed)
                    binding.wrappedValue = parsed
                },
                onLeave: { touched.wrappedValue = true }))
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
    @State private var echo = EchoGuard<Decimal?>()
    @State private var touched = false
    @State private var field = FieldID()
    @Environment(\.formLocale) private var locale
    @Environment(\.formShowsAllMessages) private var showsAllMessages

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
        let error = rule?(value)
        let binding = $value
        let echo = echo
        let touched = $touched
        ReportsValidity(
            field: field, error: error,
            content: NumberInput(
                format: "percent", currency: nil, decimals: decimals, label: label,
                value: echo.text(for: value) { $0.map { "\($0)" } ?? "" }, locale: locale,
                message: touched.wrappedValue || showsAllMessages ? error : nil,
                allowsNegative: allowsNegative,
                onInput: { text in
                    let parsed = Decimal(string: text)
                    echo.reported(parsed)
                    binding.wrappedValue = parsed
                },
                onLeave: { touched.wrappedValue = true }))
    }
}

/// A field for a day on the calendar, with the browser's date picker.
public struct DateField: View {
    private let label: String
    @Binding private var value: CalendarDate?
    private var rule: (@MainActor (CalendarDate?) -> String?)?
    @State private var echo = EchoGuard<CalendarDate?>()
    @State private var touched = false
    @State private var field = FieldID()
    @Environment(\.formShowsAllMessages) private var showsAllMessages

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
        let error = rule?(value)
        let binding = $value
        let echo = echo
        let touched = $touched
        ReportsValidity(
            field: field, error: error,
            content: DateInput(
                label: label, value: echo.text(for: value) { $0?.iso ?? "" },
                message: touched.wrappedValue || showsAllMessages ? error : nil,
                onInput: { text in
                    let parsed = CalendarDate(iso: text)
                    echo.reported(parsed)
                    binding.wrappedValue = parsed
                },
                onLeave: { touched.wrappedValue = true }))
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

/// A currency or percent field's element.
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
    let onInput: @MainActor (String) -> Void
    let onLeave: @MainActor () -> Void

    func describe(into element: inout PluginElementDescription) {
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
