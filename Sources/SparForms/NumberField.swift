import SparCore

/// A number a ``NumberField`` can hold.
///
/// `Int`, `Int64` and `Decimal` conform. `Double` doesn't, on purpose: the fields' values are
/// exact, so what the user typed is what the app gets.
public protocol NumberFieldValue: NumericTextConvertible, Sendable {
    /// Whether the type holds whole numbers only, so the field takes no decimals.
    static var isWhole: Bool { get }
}

extension Int: NumberFieldValue {
    /// Whether the type holds whole numbers only.
    public static var isWhole: Bool { true }
}

extension Int64: NumberFieldValue {
    /// Whether the type holds whole numbers only.
    public static var isWhole: Bool { true }
}

extension Decimal: NumberFieldValue {
    /// Whether the type holds whole numbers only.
    public static var isWhole: Bool { false }
}

/// A field for a plain number, formatted as the user types.
///
/// ```swift
/// NumberField("Quantity", value: $quantity, in: 1...99)
///     .validate { $0 == nil ? "Enter a quantity" : nil }
/// NumberField("Weight", value: $weight, in: 0...500).decimals(1...3).step(0.5)
/// ```
///
/// The value is exact, `nil` when the field is empty. It takes `Int` and `Int64`, which are whole
/// numbers, and `Decimal`.
///
/// The range does not stop the user typing: typing `5` on the way to `50` with a minimum of 10
/// would otherwise be refused. When the user leaves the field, a value outside the range is
/// brought to the nearest bound and the field shows it. A range that starts at zero or above
/// leaves out the minus key; any other range, and no range, allows negative numbers.
public struct NumberField<Value: NumberFieldValue>: View {
    private let label: String
    @Binding private var value: Value?
    private let range: ClosedRange<Value>?
    private var digits = 0...2
    private var groups = true
    private var stepSize: Value?
    private var rule: (@MainActor (Value?) -> String?)?

    /// Creates a number field.
    ///
    /// - Parameters:
    ///   - label: The field's label.
    ///   - value: The number, `nil` when the field is empty.
    ///   - range: The values the field keeps: one outside it is brought in when the user leaves
    ///     the field. `nil` for no bounds.
    public init(_ label: String, value: Binding<Value?>, in range: ClosedRange<Value>? = nil) {
        self.label = label
        _value = value
        self.range = range
    }

    /// Checks the value with a rule that returns a message when it's wrong, `nil` when it's fine.
    public func validate(_ rule: @escaping @MainActor (Value?) -> String?) -> Self {
        var copy = self
        copy.rule = rule
        return copy
    }

    /// How many digits may follow the decimal separator: at most the range's upper bound, and a
    /// finished value shows at least its lower bound, so `2...2` always shows cents.
    ///
    /// The default is `0...2`. A field of whole numbers has no decimals and ignores this.
    public func decimals(_ digits: ClosedRange<Int>) -> Self {
        var copy = self
        let lower = max(0, digits.lowerBound)
        copy.digits = lower...max(lower, digits.upperBound)
        return copy
    }

    /// Whether the field groups thousands with the locale's separator. On by default.
    public func grouping(_ on: Bool = true) -> Self {
        var copy = self
        copy.groups = on
        return copy
    }

    /// Makes the Up and Down arrow keys add and subtract `step`. A step that is not above zero is
    /// ignored. There are no buttons: put a `Stepper` beside the field for those.
    public func step(_ step: Value) -> Self {
        var copy = self
        copy.stepSize = step > .zero ? step : nil
        return copy
    }

    private var allowsNegative: Bool {
        guard let range else { return true }
        return range.lowerBound < .zero
    }

    /// The field.
    public var body: some View {
        let range = range
        let digits = Value.isWhole ? 0...0 : digits
        let allowsNegative = allowsNegative
        let groups = groups
        let stepText = stepSize?.numericText
        FieldBody(
            value: $value, rule: rule, canonical: { $0?.numericText ?? "" },
            normalize: range.map { range in
                { value in value.map { min(max($0, range.lowerBound), range.upperBound) } }
            }
        ) { input in
            NumberInput(
                format: "decimal", currency: nil, decimals: digits.upperBound, label: label,
                value: input.text, locale: input.locale, message: input.message,
                allowsNegative: allowsNegative, minDecimals: digits.lowerBound,
                grouping: groups, step: stepText,
                onInput: { input.report(Value(numericText: $0)) }, onLeave: input.leave)
        }
    }
}
