import SparCore
import SparProtocol

// Charts take `Decimal` and `Date` values, so apps get them with the charts: from
// FoundationEssentials in Wasm, which keeps the rest of Foundation, and ICU's megabytes, out of
// the binary; from all of Foundation elsewhere, Linux included.
#if os(WASI)
    @_exported import FoundationEssentials
#else
    @_exported import Foundation
#endif

/// A line, area, band or bar chart, with rules marking events, drawn in the page from its marks.
///
/// ```swift
/// Chart(months) { month in
///     BarMark(x: .value("Month", month.name), y: .value("Spent", month.spent))
///         .foregroundStyle(by: .value("Kind", month.kind))
/// }
/// .chartTitle("Spending by month")
/// .chartValueFormat(.currency("USD"))
/// .frame(height: 240)
/// ```
///
/// The API is a subset of Swift Charts'. A chart fills the space it's offered, so size it with
/// a frame. Values are formatted in the user's locale, and the chart's data is also a table
/// that assistive technology reads and "Show data" shows.
public struct Chart: View {
    private let marks: [ChartMark]
    private var title: String?
    private var format: ChartValueFormat = .number
    private var xFormat: ChartValueFormat?
    private var yScaleIsLog = false
    private var xDomain: ClosedRange<Double>?
    private var yDomain: ClosedRange<Double>?
    private var xAxisLabel: String?
    private var yAxisLabel: String?
    private var xAxis = Visibility.automatic
    private var yAxis = Visibility.automatic
    private var legend = Visibility.automatic
    private var tableColumns: [String] = []

    /// Creates a chart from marks.
    public init(@ChartContentBuilder content: () -> [ChartMark]) {
        marks = content()
    }

    /// Creates a chart with marks for each element of a collection.
    public init<Data: Sequence>(
        _ data: Data, @ChartContentBuilder content: (Data.Element) -> [ChartMark]
    ) {
        marks = data.flatMap(content)
    }

    /// Gives the chart a title, which labels it for assistive technology and captions its table.
    public func chartTitle(_ title: String) -> Self {
        var copy = self
        copy.title = title
        return copy
    }

    /// Sets how the chart writes its values: on the y axis, in tooltips and in its table.
    ///
    /// This is the value format; a numeric x axis, which has its own, is set with
    /// ``chartValueFormat(_:axis:)``.
    public func chartValueFormat(_ format: ChartValueFormat) -> Self {
        var copy = self
        copy.format = format
        return copy
    }

    /// Sets how one axis writes its values: `.vertical` is the y axis, the value format
    /// ``chartValueFormat(_:)`` sets, and `.horizontal` is a numeric x axis's.
    ///
    /// Without a format of its own, a numeric x axis writes its numbers plainly, so a year reads
    /// `2026`; with one, its ticks, tooltips and table write them as the format does, so a
    /// scientific axis reads `2×10⁻⁵`. A category or date x axis has no number format and ignores
    /// it. In a chart of horizontal bars, where the values run along x, `.horizontal` sets the
    /// value format.
    ///
    /// ```swift
    /// .chartValueFormat(.scientific, axis: .horizontal)
    /// ```
    public func chartValueFormat(_ format: ChartValueFormat, axis: Axis) -> Self {
        var copy = self
        switch axis {
        case .vertical: copy.format = format
        case .horizontal: copy.xFormat = format
        }
        return copy
    }

    /// Spaces the y axis's values along a scale: `.linear`, or `.log` for values over several
    /// powers of 10.
    ///
    /// ```swift
    /// .chartYScale(type: .log)
    /// ```
    ///
    /// A log axis has ticks at each power of 10, and at 2 and 5 times it where there is room. It
    /// does not reach for zero, a value at or below zero breaks a line or area, where a gap
    /// shows, and a bar grows from the bottom of the axis.
    public func chartYScale(type: some ScaleType) -> Self {
        var copy = self
        copy.yScaleIsLog = type is LogScaleType
        return copy
    }

    /// Fixes the y axis's ends. A line, area or bar that runs past them is cut off at the plot's
    /// edge.
    public func chartYScale<Value: ChartYValue & Comparable>(domain: ClosedRange<Value>) -> Self {
        var copy = self
        if let low = Double(domain.lowerBound.chartY), let high = Double(domain.upperBound.chartY) {
            copy.yDomain = low...high
        }
        return copy
    }

    /// Fixes the y axis's ends and spaces its values along a scale.
    public func chartYScale<Value: ChartYValue & Comparable>(
        domain: ClosedRange<Value>, type: some ScaleType
    ) -> Self {
        chartYScale(domain: domain).chartYScale(type: type)
    }

    /// Fixes the ends of a numeric or date x axis, whatever the data.
    ///
    /// A line or area runs to the edge, where the segment that leaves the domain meets it, and
    /// stops there; points outside are not drawn, rules outside are dropped and do not widen the
    /// axis, and the table lists only the rows inside. A category x axis has no domain, and
    /// ignores this. In a chart of horizontal bars, where the values run along x, it fixes the
    /// value axis's ends.
    ///
    /// ```swift
    /// .chartXScale(domain: 0...600)
    /// ```
    public func chartXScale<Value: ChartXValue & Comparable>(domain: ClosedRange<Value>) -> Self {
        var copy = self
        if let low = domain.lowerBound.chartX.value.number,
            let high = domain.upperBound.chartX.value.number
        {
            copy.xDomain = low...high
        }
        return copy
    }

    /// Titles the x axis, under its labels. The title also names the x column in the table and
    /// the tooltips, as the label of `.value(_:_:)` does otherwise.
    ///
    /// In a chart of horizontal bars, where the values run along x, it titles the value axis,
    /// under the plot.
    public func chartXAxisLabel(_ label: String) -> Self {
        var copy = self
        copy.xAxisLabel = label
        return copy
    }

    /// Titles the y axis, beside its labels and turned to read upward. The title also names the
    /// value in the table and the tooltips, where the marks' own label doesn't say otherwise.
    ///
    /// In a chart of horizontal bars, where the categories run along y, it titles the categories.
    public func chartYAxisLabel(_ label: String) -> Self {
        var copy = self
        copy.yAxisLabel = label
        return copy
    }

    /// Shows or hides the x axis: its labels and the baseline.
    ///
    /// A chart with both axes hidden is a sparkline: it draws only its marks, with no points on
    /// its lines and no "Show data" button, small enough for a row. It still shows its values as
    /// the pointer or the arrow keys move over it, and assistive technology still reads its table.
    ///
    /// ```swift
    /// Chart(days) { day in
    ///     LineMark(x: .value("Day", day.date), y: .value("Visits", day.visits))
    /// }
    /// .chartXAxis(.hidden)
    /// .chartYAxis(.hidden)
    /// .chartTitle("Visits this month")
    /// .frame(width: 90, height: 24)
    /// ```
    public func chartXAxis(_ visibility: Visibility) -> Self {
        var copy = self
        copy.xAxis = visibility
        return copy
    }

    /// Shows or hides the y axis: its labels and the gridlines.
    public func chartYAxis(_ visibility: Visibility) -> Self {
        var copy = self
        copy.yAxis = visibility
        return copy
    }

    /// Shows or hides the legend of a chart's series.
    public func chartLegend(_ visibility: Visibility) -> Self {
        var copy = self
        copy.legend = visibility
        return copy
    }

    /// Puts the named columns first in the chart's table, in the order given.
    ///
    /// A column is named by the heading the table shows. A series with one column is headed by
    /// the series' name, or by the value's label when it has no name; a series with several is
    /// headed "Series, label", and a range's start and end are two of them. The rules' column is
    /// last, headed by their label. Columns not named keep their order after the named ones, a
    /// name several columns share takes all of them, in their order, and a name that matches no
    /// column is ignored, with a warning in the console. The tooltips and the live region read
    /// the columns in the same order.
    ///
    /// ```swift
    /// Chart(years) { year in
    ///     AreaMark(
    ///         x: .value("Year", year.number),
    ///         yStart: .value("10th percentile", year.low),
    ///         yEnd: .value("90th percentile", year.high))
    ///     LineMark(x: .value("Year", year.number), y: .value("Median", year.median))
    /// }
    /// .chartTableColumns(["10th percentile", "Median", "90th percentile"])
    /// ```
    public func chartTableColumns(_ order: [String]) -> Self {
        var copy = self
        copy.tableColumns = order
        return copy
    }

    /// The chart's element.
    public var body: some View {
        var spec = ChartSpec(
            marks: marks, title: title, format: format.validated(), hidesXAxis: xAxis == .hidden,
            hidesYAxis: yAxis == .hidden, hidesLegend: legend == .hidden, tableColumns: tableColumns
        )
        spec.xFormat = xFormat?.validated()
        spec.yScaleIsLog = yScaleIsLog
        spec.xDomain = xDomain
        spec.yDomain = yDomain
        spec.xAxisLabel = xAxisLabel
        spec.yAxisLabel = yAxisLabel
        return ChartElement(spec: spec.json, fillsHeight: !spec.isProportionBar)
    }
}

/// How a chart writes its values.
public enum ChartValueFormat: Hashable, Sendable {
    /// Plain numbers, in the user's locale.
    ///
    /// A value that isn't zero and is below 0.001 in magnitude, or is at least 1,000,000, is
    /// written in scientific notation, as `2×10⁻⁵`, with its mantissa in the locale. An axis's
    /// ticks share a style: if any of them needs scientific notation, all of them use it.
    case number
    /// Fractions as percentages: `0.05` is `5%`.
    case percent
    /// Amounts in a currency, by its ISO 4217 code, with the currency's own fraction digits
    /// unless `fractionDigits` says how many to show.
    ///
    /// ```swift
    /// .chartValueFormat(.currency("USD", fractionDigits: 0))  // $1,187,649
    /// ```
    ///
    /// The count applies to the table, the tooltips and the value axis alike, and rounds the
    /// shown value only; the data stays exact. A count that isn't from 0 to 10 is reported as
    /// a warning and ignored, so the currency's own digits show.
    case currency(String, fractionDigits: Int? = nil)
    /// Scientific notation: a mantissa and a power of 10, as `2×10⁻⁵`, whatever the value's size.
    ///
    /// Under `.number`, values below 0.001 in magnitude, or at least 1,000,000, are written this
    /// way already, so use this to write every value of an axis in it.
    case scientific

    /// The fraction digit counts a chart accepts.
    static let fractionDigitsRange = 0...10

    /// This format with a fraction digit count that isn't accepted dropped, with a warning.
    @MainActor func validated() -> ChartValueFormat {
        guard case .currency(let code, let digits?) = self,
            !Self.fractionDigitsRange.contains(digits)
        else { return self }
        let message =
            "a chart's currency fractionDigits is \(digits), not a whole number from \(Self.fractionDigitsRange.lowerBound) to \(Self.fractionDigitsRange.upperBound); using the currency's own"
        if Self.warned.insert(message).inserted {
            print("[Spar] warning: \(message)")
        }
        return .currency(code)
    }

    @MainActor private static var warned: Set<String> = []
}

/// The chart's element, `charts/chart`, with the chart as JSON.
struct ChartElement: PluginElement {
    static var kind: String { "charts/chart" }
    let spec: String
    /// Whether it takes the height it's offered; a proportion bar takes its own.
    var fillsHeight = true

    func describe(into element: inout PluginElementDescription) {
        element.properties["spec"] = .string(spec)
        element.fillsWidth = true
        element.fillsHeight = fillsHeight
    }
}

/// The chart as the page draws it. `docs/charts.md` describes the JSON.
struct ChartSpec {
    let marks: [ChartMark]
    let title: String?
    let format: ChartValueFormat
    var hidesXAxis = false
    var hidesYAxis = false
    var hidesLegend = false
    var tableColumns: [String] = []
    var xFormat: ChartValueFormat?
    var yScaleIsLog = false
    var xDomain: ClosedRange<Double>?
    var yDomain: ClosedRange<Double>?
    var xAxisLabel: String?
    var yAxisLabel: String?

    /// Whether the chart is of horizontal bars alone, where the marks' `x` is the value and the
    /// page's x axis is the categories'.
    var isHorizontal: Bool {
        !marks.isEmpty && marks.allSatisfy(\.isHorizontal)
    }

    /// Whether it's a proportion bar: one category's bar on its side, split into series, with
    /// no axes. It's as tall as its legend and its bar, rather than the height it's offered.
    var isProportionBar: Bool {
        guard hidesXAxis, hidesYAxis, !marks.isEmpty, marks.allSatisfy(\.isHorizontal),
            let first = marks.first
        else { return false }
        return marks.allSatisfy { $0.x.value == first.x.value }
    }

    var json: String {
        var series: [String] = []
        var index: [String: Int] = [:]
        // Rules measure nothing, so they're in no series, and the axes are named by the rest.
        let measures = marks.filter { $0.type != .rule }
        for mark in measures where index[mark.series] == nil {
            index[mark.series] = series.count
            series.append(mark.series)
        }
        let first = measures.first ?? marks.first
        let kind =
            first.map { mark in
                switch mark.x.value {
                case .category: "category"
                case .number: "number"
                case .date: "date"
                }
            } ?? "category"
        // In a chart of horizontal bars the marks' own x is the value axis, which the page calls y.
        let horizontal = isHorizontal
        let xTitle = horizontal ? yAxisLabel : xAxisLabel
        let yTitle = horizontal ? xAxisLabel : yAxisLabel
        let pageXDomain = horizontal ? nil : xDomain
        let pageYDomain = horizontal ? xDomain : yDomain
        var x: [String: JSONValue] = [
            "label": .string(xTitle ?? first?.x.label ?? ""), "kind": .string(kind),
        ]
        let yLabel = measures.first?.y.label ?? ""
        var y: [String: JSONValue] = ["label": .string(yTitle ?? yLabel)]
        if hidesXAxis {
            x["hidden"] = .bool(true)
        }
        if hidesYAxis {
            y["hidden"] = .bool(true)
        }
        if xTitle != nil {
            x["titled"] = .bool(true)
        }
        if yTitle != nil {
            y["titled"] = .bool(true)
        }
        if let domain = pageXDomain, kind != "category" {
            x["domain"] = .array([.number(domain.lowerBound), .number(domain.upperBound)])
        }
        if let domain = pageYDomain {
            y["domain"] = .array([.number(domain.lowerBound), .number(domain.upperBound)])
        }
        if yScaleIsLog, !horizontal {
            y["scale"] = .string("log")
        }
        var fields: [String: JSONValue] = [
            "x": .object(x),
            "y": .object(y),
            "series": .array(series.map { .string($0) }),
            "marks": .array(
                marks.map { mark in
                    if mark.type == .rule {
                        var fields: [String: JSONValue] = [
                            "type": .string("rule"), "x": mark.x.value.json,
                            "label": .string(mark.x.label), "text": .string(mark.text ?? ""),
                        ]
                        if let style = mark.ruleStyle {
                            fields["style"] = .string(style.name.rawValue)
                        }
                        mark.stroke?.add(to: &fields)
                        return .object(fields)
                    }
                    var fields: [String: JSONValue] = [
                        "type": .string(mark.type.rawValue),
                        "series": .number(Double(index[mark.series] ?? 0)),
                        "x": mark.x.value.json,
                        "y": .string(mark.y.value),
                    ]
                    // A mark names its value only where it isn't what the y axis is labelled.
                    if mark.y.label != yLabel {
                        fields["label"] = .string(mark.y.label)
                    }
                    if let start = mark.yStart {
                        fields["y0"] = .string(start.value)
                        fields["label0"] = .string(start.label)
                    }
                    if let symbol = mark.symbol {
                        fields["symbol"] = .string(symbol.kind.rawValue)
                    }
                    mark.stroke?.add(to: &fields)
                    return .object(fields)
                }),
        ]
        if let title {
            fields["title"] = .string(title)
        }
        if hidesLegend {
            fields["legend"] = .bool(false)
        }
        if !tableColumns.isEmpty {
            fields["tableColumns"] = .array(tableColumns.map { .string($0) })
        }
        if marks.contains(where: \.isGrouped) {
            fields["bars"] = .string("grouped")
        }
        // Drawn sideways only when every mark is a horizontal bar: a chart can't be both ways.
        if !marks.isEmpty, marks.allSatisfy(\.isHorizontal) {
            fields["orientation"] = .string("horizontal")
        }
        // The value format is the value axis's, which a chart of horizontal bars runs along x.
        fields["format"] = (horizontal ? xFormat ?? format : format).json
        if !horizontal, let xFormat {
            fields["xFormat"] = xFormat.json
        }
        return JSONValue.object(fields).text
    }
}

extension ChartValueFormat {
    /// The format as the page reads it.
    var json: JSONValue {
        switch self {
        case .number: return .object(["style": .string("number")])
        case .percent: return .object(["style": .string("percent")])
        case .scientific: return .object(["style": .string("scientific")])
        case .currency(let code, let digits):
            var format: [String: JSONValue] = [
                "style": .string("currency"), "currency": .string(code),
            ]
            if let digits {
                format["fractionDigits"] = .number(Double(digits))
            }
            return .object(format)
        }
    }
}

extension StrokeStyle {
    /// Adds the stroke's width and dashes to a mark's fields.
    func add(to fields: inout [String: JSONValue]) {
        fields["width"] = .number(lineWidth)
        if !dash.isEmpty {
            fields["dash"] = .array(dash.map { .number($0) })
        }
    }
}
