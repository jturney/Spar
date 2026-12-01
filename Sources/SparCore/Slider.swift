// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

// MARK: Number text

/// A number that travels to and from the page as plain decimal text.
///
/// `Int`, `Double`, `Float` and `Decimal` conform, and so do the other standard integers.
/// The page reports a control's value as the text of a decimal number, and the runtime reads it
/// with ``init(numericText:)``, so a `Decimal` is never passed through a `Double`.
///
/// `Decimal` does not conform to `LosslessStringConvertible` in Foundation, so this protocol
/// stands in for it. A type that is already `LosslessStringConvertible` conforms by adding
/// the protocol to its declaration and nothing else.
public protocol NumericTextConvertible: Numeric, Comparable {
    /// Reads a plain decimal number such as `-12`, `0.25` or `3.5e2`, or returns `nil`.
    ///
    /// The runtime has already checked the text's form: a sign, digits, a point and an exponent
    /// only. The result is the number the text writes, and a number out of the type's range may
    /// be `nil`.
    init?(numericText: String)

    /// The number as plain decimal text, with no exponent and no trailing zeros.
    var numericText: String { get }
}

extension NumericTextConvertible where Self: LosslessStringConvertible {
    /// Reads the text with the type's own parser.
    public init?(numericText: String) {
        self.init(numericText)
    }

    /// The type's description, written with no exponent and no trailing zeros.
    public var numericText: String {
        plainDecimalText(description)
    }
}

extension Int: NumericTextConvertible {}
extension Int8: NumericTextConvertible {}
extension Int16: NumericTextConvertible {}
extension Int32: NumericTextConvertible {}
extension Int64: NumericTextConvertible {}
extension UInt: NumericTextConvertible {}
extension UInt8: NumericTextConvertible {}
extension UInt16: NumericTextConvertible {}
extension UInt32: NumericTextConvertible {}
extension UInt64: NumericTextConvertible {}
extension Double: NumericTextConvertible {}
extension Float: NumericTextConvertible {}

extension Decimal: NumericTextConvertible {
    /// Reads the text as a decimal number in the POSIX locale, so the point is the separator.
    public init?(numericText: String) {
        // The locale is `nil`, so the point is always the decimal separator.
        guard let value = Decimal(string: numericText, locale: nil) else { return nil }
        self = value
    }

    /// The decimal's description, written with no exponent and no trailing zeros.
    public var numericText: String {
        plainDecimalText(description)
    }
}

/// Whether text is a plain decimal number: an optional sign, digits with an optional fraction,
/// and an optional exponent. It rejects what `Double("0x10")`, `Double("nan")` and a prefix
/// parse such as `Decimal("1,5")` would accept.
package func isPlainNumber(_ text: String) -> Bool {
    var characters = text.utf8[...]
    func skipSign() {
        if let first = characters.first, first == UInt8(ascii: "-") || first == UInt8(ascii: "+") {
            characters = characters.dropFirst()
        }
    }
    func skipDigits() -> Int {
        let digits = characters.prefix { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
        characters = characters.dropFirst(digits.count)
        return digits.count
    }
    skipSign()
    var count = skipDigits()
    if characters.first == UInt8(ascii: ".") {
        characters = characters.dropFirst()
        count += skipDigits()
    }
    guard count > 0 else { return false }
    if let first = characters.first, first == UInt8(ascii: "e") || first == UInt8(ascii: "E") {
        characters = characters.dropFirst()
        skipSign()
        guard skipDigits() > 0 else { return false }
    }
    return characters.isEmpty
}

/// Text that writes a number with no exponent and no trailing zeros: `1e-05` is `0.00001`,
/// and `50.0` is `50`.
package func plainDecimalText(_ text: String) -> String {
    var mantissa = Substring(text)
    var exponent = 0
    if let marker = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
        mantissa = text[..<marker]
        exponent =
            Int(String(text[text.index(after: marker)...].filter { $0 != "+" })) ?? 0
    }
    var sign = ""
    if mantissa.hasPrefix("-") {
        sign = "-"
        mantissa = mantissa.dropFirst()
    } else if mantissa.hasPrefix("+") {
        mantissa = mantissa.dropFirst()
    }
    let parts = mantissa.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
    var digits = String(parts.first ?? "")
    var fraction = parts.count > 1 ? String(parts[1]) : ""
    if exponent > 0 {
        let moved = min(exponent, fraction.count)
        digits += fraction.prefix(moved)
        fraction.removeFirst(moved)
        digits += String(repeating: "0", count: exponent - moved)
    } else if exponent < 0 {
        let moved = min(-exponent, digits.count)
        fraction = String(digits.suffix(moved)) + fraction
        digits.removeLast(moved)
        fraction = String(repeating: "0", count: -exponent - moved) + fraction
    }
    while fraction.hasSuffix("0") { fraction.removeLast() }
    while digits.count > 1, digits.hasPrefix("0") { digits.removeFirst() }
    if digits.isEmpty { digits = "0" }
    let isZero = digits == "0" && fraction.isEmpty
    return (isZero ? "" : sign) + digits + (fraction.isEmpty ? "" : "." + fraction)
}

extension NumericTextConvertible {
    /// The number as a `Double`, for estimates only; `nil` if it isn't finite.
    fileprivate var estimate: Double? {
        guard let value = Double(numericText), value.isFinite else { return nil }
        return value
    }

    /// Reads decimal text, or `nil` if it isn't a plain number or is out of this type's range.
    package init?(plainText text: String) {
        guard isPlainNumber(text), let value = Self(numericText: text) else { return nil }
        self = value
    }
}

/// The value brought into `range` and onto the grid that `step` makes from its lower bound.
///
/// The grid point nearest the value wins, the upper one on a tie, and a point past the upper
/// bound never does. A step that isn't positive leaves the value only clamped. Only `Double`
/// estimates choose the point to try, so the exact comparisons are in the value's own type.
package func snapped<Value: NumericTextConvertible>(
    _ value: Value, in range: ClosedRange<Value>, step: Value?
) -> Value {
    let clamped = min(max(value, range.lowerBound), range.upperBound)
    guard let step, step > .zero, let stepSize = step.estimate,
        let lowest = range.lowerBound.estimate, let highest = range.upperBound.estimate,
        let position = clamped.estimate
    else { return clamped }
    let steps = ((position - lowest) / stepSize).rounded(.down)
    guard steps.isFinite, steps >= 0, steps < 1e15, var count = Int(exactly: steps) else {
        return clamped
    }
    // A floating-point value is rounded to the decimal places its bounds and step have, so
    // `3 * 0.1` is `0.3` and not `0.30000000000000004`.
    let places = max(fractionDigits(of: step), fractionDigits(of: range.lowerBound))
    func point(_ count: Int) -> Value? {
        Value(exactly: count).map { tidied(range.lowerBound + $0 * step, places: places) }
    }
    guard var lower = point(count) else { return clamped }
    // The estimate may be a step off in either direction; a few corrections settle it.
    for _ in 0..<3 where lower > clamped && count > 0 {
        count -= 1
        guard let next = point(count) else { return clamped }
        lower = next
    }
    for _ in 0..<3 {
        guard lowest + Double(count + 1) * stepSize <= highest + stepSize / 2,
            let next = point(count + 1), next <= clamped
        else { break }
        count += 1
        lower = next
    }
    guard lowest + Double(count + 1) * stepSize <= highest + stepSize / 2,
        let upper = point(count + 1), upper <= range.upperBound,
        upper - clamped <= clamped - lower
    else { return lower }
    return upper
}

/// The digits after the decimal point in a number's text.
private func fractionDigits<Value: NumericTextConvertible>(of value: Value) -> Int {
    let text = value.numericText
    guard let point = text.firstIndex(of: ".") else { return 0 }
    return text.distance(from: point, to: text.endIndex) - 1
}

/// A floating-point value rounded to `places` decimal places, and any other value as it is.
private func tidied<Value: NumericTextConvertible>(_ value: Value, places: Int) -> Value {
    guard Value.self is Double.Type || Value.self is Float.Type, places <= 15,
        let estimate = value.estimate
    else { return value }
    var scale = 1.0
    for _ in 0..<places { scale *= 10 }
    let rounded = (estimate * scale).rounded() / scale
    return Value(numericText: rounded.numericText) ?? value
}

// MARK: Slider

/// A control that picks a number in a range by dragging a thumb along a track, or with the
/// arrow, Home, End and Page keys.
///
/// The page owns the thumb: it moves as the pointer does, with no wait for Swift. The binding
/// is written for each report, at most one a frame, and a last write comes before
/// `onEditingChanged(false)`. Dependent views update at most once a frame. Over a slow
/// connection the values arrive late and in order; a readout derived from the value lags the
/// thumb by the round trip.
///
/// The value is brought into `range` and onto the step's grid before it reaches the binding. A
/// binding that holds a value outside the range, or off the grid, shows the nearest value on
/// the track and is left as it is until the user moves the thumb.
///
/// `Value` is any ``NumericTextConvertible`` number. The page reports the number's decimal
/// text and Swift reads it with `Value`'s own parser, so a `Decimal` slider never passes
/// through a `Double`.
///
/// The title names the slider for assistive technology and is not drawn; put a `Text` beside
/// it for a visible caption. Give it a spoken value with ``View/accessibilityValue(_:)``, which
/// reaches the slider's own element, with or without minimum and maximum labels.
///
/// If the slider leaves the screen during a drag, `onEditingChanged(false)` is not guaranteed.
public struct Slider<Value: NumericTextConvertible, Minimum: View, Maximum: View>: View {
    package let title: String
    package let value: Binding<Value>
    package let range: ClosedRange<Value>
    package let step: Value?
    package let onEditingChanged: @MainActor (Bool) -> Void
    package let minimumLabel: Minimum
    package let maximumLabel: Maximum

    /// Creates a slider with a view at each end of the track.
    ///
    /// - Parameters:
    ///   - title: What the slider changes. It names the control and is not drawn.
    ///   - value: The number the slider reads and writes.
    ///   - range: The values the thumb can take.
    ///   - step: The distance between values, or `nil` for any value. An integer slider
    ///     steps by 1 whatever this says. A step that isn't positive, or is larger than the
    ///     range, is reported and ignored.
    ///   - onEditingChanged: Called with `true` when the user starts to move the thumb and
    ///     with `false` when they stop.
    ///   - minimumValueLabel: A view before the track.
    ///   - maximumValueLabel: A view after the track.
    public init(
        _ title: String, value: Binding<Value>, in range: ClosedRange<Value>, step: Value? = nil,
        onEditingChanged: @escaping @MainActor (Bool) -> Void = { _ in },
        @ViewBuilder minimumValueLabel: () -> Minimum,
        @ViewBuilder maximumValueLabel: () -> Maximum
    ) {
        self.title = title
        self.value = value
        self.range = range
        self.step = step
        self.onEditingChanged = onEditingChanged
        self.minimumLabel = minimumValueLabel()
        self.maximumLabel = maximumValueLabel()
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension Slider where Minimum == EmptyView, Maximum == EmptyView {
    /// Creates a slider with no labels at its ends.
    ///
    /// - Parameters:
    ///   - title: What the slider changes. It names the control and is not drawn.
    ///   - value: The number the slider reads and writes.
    ///   - range: The values the thumb can take.
    ///   - step: The distance between values, or `nil` for any value.
    ///   - onEditingChanged: Called with `true` when the user starts to move the thumb and
    ///     with `false` when they stop.
    public init(
        _ title: String, value: Binding<Value>, in range: ClosedRange<Value>, step: Value? = nil,
        onEditingChanged: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.init(
            title, value: value, in: range, step: step, onEditingChanged: onEditingChanged,
            minimumValueLabel: { EmptyView() }, maximumValueLabel: { EmptyView() })
    }
}

/// What the runtime needs of a ``Slider`` of any value type.
@MainActor
package protocol SliderProtocol {
    var sliderTitle: String { get }
    /// The labels at the ends, or `nil` for an `EmptyView`.
    var minimumLabelView: (any View)? { get }
    var maximumLabelView: (any View)? { get }
    /// The `min`, `max`, `step` and `value` attributes, and what is wrong with the arguments.
    var sliderState: SliderState { get }
    /// Reads a value the page reported. Returns `false`, writing nothing, if it isn't a number.
    func receive(text: String) -> Bool
    func editingChanged(_ isEditing: Bool)
}

/// What a slider sends the page: the track's bounds, the step, and the thumb's value as text.
package struct SliderState: Sendable {
    package var minimum: String
    package var maximum: String
    /// `any` for a continuous slider.
    package var step: String
    package var value: String
    package var warnings: [String] = []
}

extension Slider: SliderProtocol {
    package var sliderTitle: String { title }

    package var minimumLabelView: (any View)? {
        minimumLabel is EmptyView ? nil : minimumLabel
    }

    package var maximumLabelView: (any View)? {
        maximumLabel is EmptyView ? nil : maximumLabel
    }

    /// The step the slider uses, or `nil` for a continuous one, and what is wrong with the
    /// step given.
    private var effectiveStep: (step: Value?, warning: String?) {
        let integer = Value.self is any BinaryInteger.Type
        guard let step else {
            return (integer ? Value(exactly: 1) : nil, nil)
        }
        guard step > .zero, let stepSize = step.estimate, let low = range.lowerBound.estimate,
            let high = range.upperBound.estimate, stepSize <= high - low
        else {
            return (
                integer ? Value(exactly: 1) : nil,
                "Slider \"\(title)\" has a step that is not positive or is larger than its range; ignoring it"
            )
        }
        return (step, nil)
    }

    package var sliderState: SliderState {
        var warnings: [String] = []
        let (step, warning) = effectiveStep
        if let warning { warnings.append(warning) }
        let shown = snapped(value.wrappedValue, in: range, step: step)
        return SliderState(
            minimum: range.lowerBound.numericText, maximum: range.upperBound.numericText,
            step: step?.numericText ?? "any", value: shown.numericText, warnings: warnings)
    }

    package func receive(text: String) -> Bool {
        guard let parsed = Value(plainText: text) else { return false }
        let next = snapped(parsed, in: range, step: effectiveStep.step)
        // Written even when it equals the binding's value, so the app sees every report.
        value.wrappedValue = next
        return true
    }

    package func editingChanged(_ isEditing: Bool) {
        onEditingChanged(isEditing)
    }
}

/// One of the pieces of a slider that has labels at its ends: the label at one end, or the
/// slider's own element between them.
package struct SliderPart: View {
    package enum Kind: Sendable { case minimum, maximum, control }

    package let kind: Kind
    /// The slider, for its control.
    package let slider: (any SliderProtocol)?
    /// The label's view.
    package let label: (any View)?

    package init(kind: Kind, slider: (any SliderProtocol)?, label: (any View)?) {
        self.kind = kind
        self.slider = slider
        self.label = label
    }

    package var body: Never { primitiveBody(of: Self.self) }
}
