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
        case line, area, bar
    }

    let type: Kind
    let x: (label: String, value: XValue)
    let y: (label: String, value: String)
    var series = ""

    init<X: ChartXValue, Y: ChartYValue>(
        _ type: Kind, x: PlottableValue<X>, y: PlottableValue<Y>
    ) {
        self.type = type
        self.x = (x.label, x.value.chartX.value)
        self.y = (y.label, y.value.chartY)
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
}

/// A point of an area: a chart fills each series from its line to zero.
public struct AreaMark {
    var mark: ChartMark

    /// Creates a point of an area.
    public init<X: ChartXValue, Y: ChartYValue>(x: PlottableValue<X>, y: PlottableValue<Y>) {
        mark = ChartMark(.area, x: x, y: y)
    }

    /// Puts the point in a series by a value: each series has its own color and entry in the
    /// legend.
    public func foregroundStyle(by series: PlottableValue<String>) -> Self {
        var copy = self
        copy.mark.series = series.value
        return copy
    }
}

/// A bar from zero to a value; several series' bars stand side by side.
public struct BarMark {
    var mark: ChartMark

    /// Creates a bar.
    public init<X: ChartXValue, Y: ChartYValue>(x: PlottableValue<X>, y: PlottableValue<Y>) {
        mark = ChartMark(.bar, x: x, y: y)
    }

    /// Puts the bar in a series by a value: each series has its own color and entry in the
    /// legend.
    public func foregroundStyle(by series: PlottableValue<String>) -> Self {
        var copy = self
        copy.mark.series = series.value
        return copy
    }
}

/// Where a mark is along the x axis.
enum XValue {
    case category(String)
    case number(String)
    /// Milliseconds since 1970.
    case date(Double)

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
