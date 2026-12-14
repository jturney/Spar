import SparCore
import SparProtocol

// FoundationEssentials in Wasm only, as in Chart.swift.
#if os(WASI)
    import FoundationEssentials
#else
    import Foundation
#endif

/// A mark on a chart, whatever its kind: what a chart's content builds.
public struct ChartMark {
    enum Kind: String {
        case line, area, bar, rule
    }

    let type: Kind
    /// Where the mark is: its category, number or date. A horizontal bar's category is here too,
    /// though it's drawn down the y axis.
    let x: (label: String, value: XValue)
    /// What the mark measures, as exact decimal text: a range's end.
    let y: (label: String, value: String)
    /// A range's start, as exact decimal text: an area with one is a band from it to `y`.
    var yStart: (label: String, value: String)?
    var series = ""
    /// A bar that runs along the x axis, with its category on the y axis.
    var isHorizontal = false
    /// A bar that stands beside its series' others rather than stacking on them.
    var isGrouped = false
    /// A rule's label, drawn at its top and read in the table.
    var text: String?
    /// The marker a line draws at its points: nothing unless it asks.
    var symbol: BasicChartSymbolShape?
    /// A line's or rule's stroke: its dashes and its width.
    var stroke: StrokeStyle?
    /// A rule's color, as the text style it names.
    var ruleStyle: ForegroundStyle?

    init<X: ChartXValue, Y: ChartYValue>(
        _ type: Kind, x: PlottableValue<X>, y: PlottableValue<Y>
    ) {
        self.type = type
        self.x = (x.label, x.value.chartX.value)
        self.y = (y.label, y.value.chartY)
    }

    /// A rule across the plot at an x, which measures nothing.
    init<X: ChartXValue>(rule x: PlottableValue<X>) {
        type = .rule
        self.x = (x.label, x.value.chartX.value)
        y = ("", "")
    }
}

/// A point of a line: a chart joins each series' points in x order.
public struct LineMark {
    var mark: ChartMark

    /// Creates a point of a line.
    public init<X: ChartXValue, Y: ChartYValue>(x: PlottableValue<X>, y: PlottableValue<Y>) {
        mark = ChartMark(.line, x: x, y: y)
    }

    /// Puts the point in a series by a value: each series has its own color, dash and entry in
    /// the legend.
    public func foregroundStyle(by series: PlottableValue<String>) -> Self {
        var copy = self
        copy.mark.series = series.value
        return copy
    }

    /// Draws a marker at the point. A line has none unless it asks, as in Swift Charts.
    ///
    /// ```swift
    /// LineMark(x: .value("Year", year.number), y: .value("Balance", year.balance))
    ///     .symbol(.circle)
    /// ```
    ///
    /// A line with more points than its plot has pixels across is drawn from fewer, and only
    /// those get markers.
    public func symbol<Shape: ChartSymbolShape>(_ symbol: Shape) -> Self {
        var copy = self
        copy.mark.symbol = symbol.basicShape
        return copy
    }

    /// Strokes the series' line with a width and a dash pattern in place of the series' own.
    ///
    /// The style of the series' first point that has one applies to its whole line.
    public func lineStyle(_ style: StrokeStyle) -> Self {
        var copy = self
        copy.mark.stroke = style
        return copy
    }
}

/// A shape a chart draws at a point of a line, for ``LineMark/symbol(_:)``.
public protocol ChartSymbolShape: Sendable {
    /// The shape the chart draws.
    var basicShape: BasicChartSymbolShape { get }
}

/// The shapes a line's points can take: a circle or a square.
public struct BasicChartSymbolShape: ChartSymbolShape, Hashable {
    enum Kind: String, Hashable, Sendable {
        case circle, square
    }

    let kind: Kind

    /// This shape.
    public var basicShape: BasicChartSymbolShape { self }
}

extension ChartSymbolShape where Self == BasicChartSymbolShape {
    /// A filled circle.
    public static var circle: BasicChartSymbolShape { BasicChartSymbolShape(kind: .circle) }
    /// A filled square.
    public static var square: BasicChartSymbolShape { BasicChartSymbolShape(kind: .square) }
}

/// How a line is stroked: its width and its dashes, as in SwiftUI, which has more.
///
/// A chart's marks take a stroke style for ``LineMark/lineStyle(_:)`` and ``RuleMark/lineStyle(_:)``.
/// It lives in `SparCharts`, since only charts stroke with it so far.
public struct StrokeStyle: Hashable, Sendable {
    /// The width of the line in points.
    public var lineWidth: Double
    /// The lengths of the dashes and the gaps between them, which repeat; empty for a solid line.
    public var dash: [Double]

    /// Creates a stroke style.
    public init(lineWidth: Double = 1, dash: [Double] = []) {
        self.lineWidth = lineWidth
        self.dash = dash
    }
}

/// How a chart's axis spaces its values, for `chartYScale(type:)`.
public protocol ScaleType: Sendable {}

/// Values spaced evenly along the axis.
public struct LinearScaleType: ScaleType, Hashable {
    /// Creates the linear scale type.
    public init() {}
}

/// Values spaced by their logarithms: equal steps along the axis are equal ratios.
///
/// The axis has ticks at each power of 10, and at 2 and 5 times it where there is room. It does
/// not include zero, and a value at or below zero has no place on it: a line or area breaks
/// there, and a bar is not drawn.
public struct LogScaleType: ScaleType, Hashable {
    /// Creates the logarithmic scale type.
    public init() {}
}

extension ScaleType where Self == LinearScaleType {
    /// Values spaced evenly.
    public static var linear: LinearScaleType { LinearScaleType() }
}

extension ScaleType where Self == LogScaleType {
    /// Values spaced by their logarithms.
    public static var log: LogScaleType { LogScaleType() }
}

/// A point of an area: a chart fills each series from its line to zero, or, for a range, from
/// its start to its end.
public struct AreaMark {
    var mark: ChartMark

    /// Creates a point of an area.
    public init<X: ChartXValue, Y: ChartYValue>(x: PlottableValue<X>, y: PlottableValue<Y>) {
        mark = ChartMark(.area, x: x, y: y)
    }

    /// Creates a range at an x: a chart fills each series' ranges as a band between their starts
    /// and their ends, under its lines, bars and other areas.
    ///
    /// The y axis covers both ends, without reaching to zero, since a band shows where values
    /// are rather than how big they are. The table and the pointer read both ends, by their
    /// labels.
    ///
    /// ```swift
    /// Chart(years) { year in
    ///     AreaMark(
    ///         x: .value("Year", year.number),
    ///         yStart: .value("10th percentile", year.low),
    ///         yEnd: .value("90th percentile", year.high))
    ///     LineMark(x: .value("Year", year.number), y: .value("Median", year.median))
    /// }
    /// ```
    public init<X: ChartXValue, Y: ChartYValue>(
        x: PlottableValue<X>, yStart: PlottableValue<Y>, yEnd: PlottableValue<Y>
    ) {
        mark = ChartMark(.area, x: x, y: yEnd)
        mark.yStart = (yStart.label, yStart.value.chartY)
    }

    /// Puts the point in a series by a value: each series has its own color and entry in the
    /// legend.
    public func foregroundStyle(by series: PlottableValue<String>) -> Self {
        var copy = self
        copy.mark.series = series.value
        return copy
    }
}

/// A bar from zero to a value. Several series' bars in a category stack, as in Swift Charts,
/// unless `position(by:)` stands them side by side.
public struct BarMark {
    var mark: ChartMark

    /// Creates a bar that stands up from the x axis.
    public init<X: ChartXValue, Y: ChartYValue>(x: PlottableValue<X>, y: PlottableValue<Y>) {
        mark = ChartMark(.bar, x: x, y: y)
    }

    /// Creates a bar that runs along the x axis, by a value, from a category on the y axis.
    ///
    /// A chart of these alone is drawn sideways. One category, split into series and with its
    /// axes hidden, is a proportion bar: one bar divided by value, with its legend.
    public init<Value: ChartYValue>(x: PlottableValue<Value>, y: PlottableValue<String>) {
        mark = ChartMark(.bar, x: .value(y.label, y.value), y: .value(x.label, x.value))
        mark.isHorizontal = true
    }

    /// Stands the bar beside its series' others in its category, rather than stacking it on
    /// them. The bars stand in their series' order; the value names what tells them apart.
    public func position(by value: PlottableValue<String>) -> Self {
        var copy = self
        copy.mark.isGrouped = true
        return copy
    }

    /// Puts the bar in a series by a value: each series has its own color and entry in the
    /// legend.
    public func foregroundStyle(by series: PlottableValue<String>) -> Self {
        var copy = self
        copy.mark.series = series.value
        return copy
    }
}

/// A line across the plot at an x value, marking an event there, with a label.
///
/// ```swift
/// RuleMark(x: .value("Event", 2042))
///     .annotation(position: .top) { Text("Office moved") }
/// ```
///
/// It's drawn over the chart's other marks in the axis color, with its label above it; labels
/// that would overlap step down a line. The x axis reaches every rule, and the table and the
/// pointer read the labels, in a column named by the rule's value label. A rule outside a fixed
/// x domain is dropped, and doesn't widen the axis.
public struct RuleMark {
    var mark: ChartMark

    /// Creates a vertical rule at an x value: a category, a number or a date.
    public init<X: ChartXValue>(x: PlottableValue<X>) {
        mark = ChartMark(rule: x)
    }

    /// Labels the rule. The label is text alone, since it's drawn in the chart.
    @MainActor
    public func annotation(
        position: AnnotationPosition = .automatic, content: () -> Text
    ) -> Self {
        var copy = self
        copy.mark.text = content().content
        return copy
    }

    /// Draws the rule in a text style's color, from the design system's tokens, in place of the
    /// axis color: `.secondary` makes a dim one.
    ///
    /// ```swift
    /// RuleMark(x: .value("Line", 12.5))
    ///     .foregroundStyle(.secondary)
    /// ```
    public func foregroundStyle(_ style: ForegroundStyle) -> Self {
        var copy = self
        copy.mark.ruleStyle = style
        return copy
    }

    /// Strokes the rule with a width and a dash pattern.
    ///
    /// ```swift
    /// RuleMark(x: .value("Line", 12.5))
    ///     .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
    /// ```
    public func lineStyle(_ style: StrokeStyle) -> Self {
        var copy = self
        copy.mark.stroke = style
        return copy
    }
}

/// Where a mark's annotation goes.
public enum AnnotationPosition: Hashable, Sendable {
    /// Where the mark puts it: above a rule.
    case automatic
    /// Above the mark.
    case top
}

/// Where a mark is along the x axis.
enum XValue: Equatable {
    case category(String)
    case number(String)
    /// Milliseconds since 1970.
    case date(Double)

    /// A number's value, or a date's milliseconds; categories have none.
    var number: Double? {
        switch self {
        case .category: nil
        case .number(let text): Double(text)
        case .date(let milliseconds): milliseconds
        }
    }

    var json: JSONValue {
        switch self {
        case .category(let name): .string(name)
        case .number(let text): .number(Double(text) ?? 0)
        case .date(let milliseconds): .number(milliseconds)
        }
    }
}

/// A value on a chart, with what it means: `.value("Month", month.name)`.
public struct PlottableValue<Value> {
    let label: String
    let value: Value

    /// A value and its label, which names the axis, the legend or the table's column.
    public static func value(_ label: String, _ value: Value) -> Self {
        Self(label: label, value: value)
    }
}

/// A value a chart can place along its x axis: a category, a number or a date.
public protocol ChartXValue {
    /// The value as the chart places it.
    var chartX: ChartXPosition { get }
}

/// Where a value goes along a chart's x axis.
public struct ChartXPosition {
    let value: XValue
}

/// A value a chart can measure along its y axis: a number, kept exact as decimal text.
public protocol ChartYValue {
    /// The value as exact decimal text, such as `12.5`.
    var chartY: String { get }
}

extension String: ChartXValue {
    /// A category.
    public var chartX: ChartXPosition { ChartXPosition(value: .category(self)) }
}

extension Int: ChartXValue, ChartYValue {
    /// A number.
    public var chartX: ChartXPosition { ChartXPosition(value: .number(String(self))) }
    /// The number's digits.
    public var chartY: String { String(self) }
}

extension Double: ChartXValue, ChartYValue {
    /// A number.
    public var chartX: ChartXPosition { ChartXPosition(value: .number(chartY)) }
    /// The number's shortest exact text; not a number or infinite is zero.
    public var chartY: String { isFinite ? "\(self)" : "0" }
}

extension Decimal: ChartXValue, ChartYValue {
    /// A number.
    public var chartX: ChartXPosition { ChartXPosition(value: .number(chartY)) }
    /// The decimal's exact text: money stays exact all the way to the page.
    public var chartY: String { "\(self)" }
}

extension Date: ChartXValue {
    /// A time.
    public var chartX: ChartXPosition {
        ChartXPosition(value: .date((timeIntervalSince1970 * 1000).rounded()))
    }
}

/// Builds a chart's marks.
@resultBuilder
public enum ChartContentBuilder {
    /// The marks, in order.
    public static func buildBlock(_ groups: [ChartMark]...) -> [ChartMark] {
        groups.flatMap { $0 }
    }

    /// A point of a line.
    public static func buildExpression(_ mark: LineMark) -> [ChartMark] {
        [mark.mark]
    }

    /// A point of an area.
    public static func buildExpression(_ mark: AreaMark) -> [ChartMark] {
        [mark.mark]
    }

    /// A bar.
    public static func buildExpression(_ mark: BarMark) -> [ChartMark] {
        [mark.mark]
    }

    /// A rule.
    public static func buildExpression(_ mark: RuleMark) -> [ChartMark] {
        [mark.mark]
    }

    /// Marks built in a loop.
    public static func buildArray(_ groups: [[ChartMark]]) -> [ChartMark] {
        groups.flatMap { $0 }
    }

    /// Marks shown only sometimes.
    public static func buildOptional(_ marks: [ChartMark]?) -> [ChartMark] {
        marks ?? []
    }

    /// One of two sets of marks.
    public static func buildEither(first marks: [ChartMark]) -> [ChartMark] {
        marks
    }

    /// One of two sets of marks.
    public static func buildEither(second marks: [ChartMark]) -> [ChartMark] {
        marks
    }
}
