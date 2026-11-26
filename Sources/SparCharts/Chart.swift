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

/// A line, area or bar chart, drawn in the page from its marks.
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
    public func chartValueFormat(_ format: ChartValueFormat) -> Self {
        var copy = self
        copy.format = format
        return copy
    }

    /// The chart's element.
    public var body: some View {
        ChartElement(spec: ChartSpec(marks: marks, title: title, format: format).json)
    }
}

/// How a chart writes its values.
public enum ChartValueFormat: Hashable, Sendable {
    /// Plain numbers.
    case number
    /// Fractions as percentages: `0.05` is `5%`.
    case percent
    /// Amounts in a currency, by its ISO 4217 code.
    case currency(String)
}

/// The chart's element, `charts/chart`, with the chart as JSON.
struct ChartElement: PluginElement {
    static var kind: String { "charts/chart" }
    let spec: String

    func describe(into element: inout PluginElementDescription) {
        element.properties["spec"] = .string(spec)
        element.fillsWidth = true
        element.fillsHeight = true
    }
}

/// The chart as the page draws it. `docs/charts.md` describes the JSON.
struct ChartSpec {
    let marks: [ChartMark]
    let title: String?
    let format: ChartValueFormat

    var json: String {
        var series: [String] = []
        var index: [String: Int] = [:]
        for mark in marks where index[mark.series] == nil {
            index[mark.series] = series.count
            series.append(mark.series)
        }
        let kind =
            marks.first.map { mark in
                switch mark.x.value {
                case .category: "category"
                case .number: "number"
                case .date: "date"
                }
            } ?? "category"
        var fields: [String: JSONValue] = [
            "x": .object(["label": .string(marks.first?.x.label ?? ""), "kind": .string(kind)]),
            "y": .object(["label": .string(marks.first?.y.label ?? "")]),
            "series": .array(series.map { .string($0) }),
            "marks": .array(
                marks.map { mark in
                    .object([
                        "type": .string(mark.type.rawValue),
                        "series": .number(Double(index[mark.series] ?? 0)),
                        "x": mark.x.value.json,
                        "y": .string(mark.y.value),
                    ])
                }),
        ]
        if let title {
            fields["title"] = .string(title)
        }
        switch format {
        case .number: fields["format"] = .object(["style": .string("number")])
        case .percent: fields["format"] = .object(["style": .string("percent")])
        case .currency(let code):
            fields["format"] = .object(["style": .string("currency"), "currency": .string(code)])
        }
        return JSONValue.object(fields).text
    }
}
