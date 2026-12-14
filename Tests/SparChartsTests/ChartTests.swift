import SparCharts
import SparCore
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

private struct Month {
    let name: String
    let kind: String
    let spent: Decimal
}

private let months = [
    Month(name: "Jan", kind: "Food", spent: Decimal(string: "120.10")!),
    Month(name: "Jan", kind: "Rent", spent: 900),
    Month(name: "Feb", kind: "Food", spent: Decimal(string: "0.1")!),
]

@MainActor
@Suite struct ChartTests {
    /// The spec the chart's element carries, parsed.
    private func spec(of view: some View) throws -> [String: JSONValue] {
        let host = HeadlessHost(plugins: [ChartsPlugin.self])
        try host.mount(view)
        #expect(host.warnings.isEmpty)
        let element = try #require(host.find(kind: "charts/chart"))
        guard case .string(let text)? = element.attributes[".spec"],
            case .object(let fields) = try JSONValue(parsing: text)
        else {
            Issue.record("no spec")
            return [:]
        }
        return fields
    }

    @Test func barsSplitIntoSeriesInTheOrderTheyAppear() throws {
        let fields = try spec(
            of: Chart(months) { month in
                BarMark(x: .value("Month", month.name), y: .value("Spent", month.spent))
                    .foregroundStyle(by: .value("Kind", month.kind))
            }
            .chartTitle("Spending")
            .chartValueFormat(.currency("USD")))
        #expect(fields["title"] == .string("Spending"))
        #expect(fields["series"] == .array([.string("Food"), .string("Rent")]))
        #expect(fields["x"] == .object(["label": .string("Month"), "kind": .string("category")]))
        #expect(fields["y"] == .object(["label": .string("Spent")]))
        #expect(
            fields["format"] == .object(["style": .string("currency"), "currency": .string("USD")]))
        #expect(
            fields["marks"]
                == .array([
                    .object([
                        "type": .string("bar"), "series": .number(0), "x": .string("Jan"),
                        "y": .string("120.1"),
                    ]),
                    .object([
                        "type": .string("bar"), "series": .number(1), "x": .string("Jan"),
                        "y": .string("900"),
                    ]),
                    .object([
                        "type": .string("bar"), "series": .number(0), "x": .string("Feb"),
                        "y": .string("0.1"),
                    ]),
                ]))
    }

    @Test func aCurrencyCarriesItsFractionDigitsOnlyWhenGiven() throws {
        func format(_ value: ChartValueFormat) throws -> JSONValue? {
            try spec(
                of: Chart { LineMark(x: .value("Year", 2030), y: .value("Balance", 1)) }
                    .chartValueFormat(value))["format"]
        }
        #expect(
            try format(.currency("USD", fractionDigits: 0))
                == .object([
                    "style": .string("currency"), "currency": .string("USD"),
                    "fractionDigits": .number(0),
                ]))
        #expect(
            try format(.currency("JPY", fractionDigits: 2))
                == .object([
                    "style": .string("currency"), "currency": .string("JPY"),
                    "fractionDigits": .number(2),
                ]))
        // Left out, the spec is as it was, so an older renderer and older specs read the same.
        #expect(
            try format(.currency("USD"))
                == .object(["style": .string("currency"), "currency": .string("USD")]))
    }

    @Test func aNegativeOrAbsurdFractionDigitCountFallsBackToTheCurrencysOwn() throws {
        for digits in [-1, 11, 400] {
            let fields = try spec(
                of: Chart { LineMark(x: .value("Year", 2030), y: .value("Balance", 1)) }
                    .chartValueFormat(.currency("USD", fractionDigits: digits)))
            #expect(
                fields["format"]
                    == .object(["style": .string("currency"), "currency": .string("USD")]))
        }
    }

    @Test func tableColumnsGoInTheSpecOnlyWhenGiven() throws {
        let percentiles = Chart {
            AreaMark(
                x: .value("Year", 2030), yStart: .value("10th percentile", 120),
                yEnd: .value("90th percentile", 180))
            LineMark(x: .value("Year", 2030), y: .value("Median", 150))
        }
        #expect(try spec(of: percentiles)["tableColumns"] == nil)
        #expect(try spec(of: percentiles.chartTableColumns([]))["tableColumns"] == nil)
        #expect(
            try spec(
                of: percentiles.chartTableColumns(["10th percentile", "Median", "90th percentile"])
            )["tableColumns"]
                == .array([
                    .string("10th percentile"), .string("Median"), .string("90th percentile"),
                ]))
    }

    @Test func linesAndAreasTakeNumbersAndDates() throws {
        let start = Date(timeIntervalSince1970: 1_767_225_600)  // 2026-01-01T00:00:00Z
        let fields = try spec(
            of: Chart {
                for day in 0..<2 {
                    LineMark(
                        x: .value("Day", start.addingTimeInterval(Double(day) * 86_400)),
                        y: .value("Balance", 10 * day))
                }
                AreaMark(x: .value("Day", start), y: .value("Balance", 2.5))
                    .foregroundStyle(by: .value("Kind", "Reserve"))
            }
            .chartValueFormat(.percent))
        #expect(fields["x"] == .object(["label": .string("Day"), "kind": .string("date")]))
        #expect(fields["series"] == .array([.string(""), .string("Reserve")]))
        #expect(fields["format"] == .object(["style": .string("percent")]))
        guard case .array(let marks)? = fields["marks"] else {
            Issue.record("no marks")
            return
        }
        #expect(
            marks.first
                == .object([
                    "type": .string("line"), "series": .number(0), "x": .number(1_767_225_600_000),
                    "y": .string("0"),
                ]))
        #expect(
            marks.last
                == .object([
                    "type": .string("area"), "series": .number(1), "x": .number(1_767_225_600_000),
                    "y": .string("2.5"),
                ]))
    }

    @Test func aRangeCarriesItsStartAndAMarkNamesAValueTheAxisDoesNot() throws {
        let fields = try spec(
            of: Chart {
                AreaMark(
                    x: .value("Year", 2030), yStart: .value("Low", Decimal(string: "120.5")!),
                    yEnd: .value("High", 180)
                )
                .foregroundStyle(by: .value("Fund", "Stocks"))
                LineMark(x: .value("Year", 2030), y: .value("Median", 150))
                    .foregroundStyle(by: .value("Fund", "Stocks"))
            })
        #expect(fields["y"] == .object(["label": .string("High")]))
        #expect(fields["series"] == .array([.string("Stocks")]))
        #expect(
            fields["marks"]
                == .array([
                    .object([
                        "type": .string("area"), "series": .number(0), "x": .number(2030),
                        "y": .string("180"), "y0": .string("120.5"), "label0": .string("Low"),
                    ]),
                    .object([
                        "type": .string("line"), "series": .number(0), "x": .number(2030),
                        "y": .string("150"), "label": .string("Median"),
                    ]),
                ]))
    }

    @Test func aRuleCarriesItsLabelAndTakesNoSeriesOrAxisName() throws {
        let fields = try spec(
            of: Chart {
                RuleMark(x: .value("Event", 2042))
                    .annotation(position: .top) { Text("Office moved") }
                LineMark(x: .value("Year", 2040), y: .value("Balance", 150))
                    .foregroundStyle(by: .value("Fund", "Stocks"))
                RuleMark(x: .value("Event", 2028))
            })
        #expect(fields["x"] == .object(["label": .string("Year"), "kind": .string("number")]))
        #expect(fields["y"] == .object(["label": .string("Balance")]))
        #expect(fields["series"] == .array([.string("Stocks")]))
        guard case .array(let marks)? = fields["marks"] else {
            Issue.record("no marks")
            return
        }
        #expect(
            marks.first
                == .object([
                    "type": .string("rule"), "x": .number(2042), "label": .string("Event"),
                    "text": .string("Office moved"),
                ]))
        #expect(
            marks.last
                == .object([
                    "type": .string("rule"), "x": .number(2028), "label": .string("Event"),
                    "text": .string(""),
                ]))
    }

    @Test func hiddenAxesAndLegendGoInTheSpecAndShownOnesAddNothing() throws {
        let line = Chart(months) { month in
            LineMark(x: .value("Month", month.name), y: .value("Spent", month.spent))
        }
        let hidden = try spec(
            of: line.chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden))
        #expect(
            hidden["x"]
                == .object([
                    "label": .string("Month"), "kind": .string("category"), "hidden": .bool(true),
                ]))
        #expect(hidden["y"] == .object(["label": .string("Spent"), "hidden": .bool(true)]))
        #expect(hidden["legend"] == .bool(false))

        let shown = try spec(
            of: line.chartXAxis(.visible).chartYAxis(.automatic).chartLegend(.visible))
        #expect(shown["x"] == .object(["label": .string("Month"), "kind": .string("category")]))
        #expect(shown["y"] == .object(["label": .string("Spent")]))
        #expect(shown["legend"] == nil)
    }

    @Test func splitBarsStackUnlessPositionedAndHorizontalBarsKeepTheirCategoryAsX() throws {
        let stacked = try spec(
            of: Chart(months) { month in
                BarMark(x: .value("Month", month.name), y: .value("Spent", month.spent))
                    .foregroundStyle(by: .value("Kind", month.kind))
            })
        #expect(stacked["bars"] == nil)
        #expect(stacked["orientation"] == nil)

        let grouped = try spec(
            of: Chart(months) { month in
                BarMark(x: .value("Month", month.name), y: .value("Spent", month.spent))
                    .foregroundStyle(by: .value("Kind", month.kind))
                    .position(by: .value("Kind", month.kind))
            })
        #expect(grouped["bars"] == .string("grouped"))

        let sideways = try spec(
            of: Chart(months) { month in
                BarMark(x: .value("Spent", month.spent), y: .value("Kind", month.kind))
            })
        #expect(sideways["orientation"] == .string("horizontal"))
        // The category is the chart's x, as for upright bars, and the value its y.
        #expect(sideways["x"] == .object(["label": .string("Kind"), "kind": .string("category")]))
        #expect(sideways["y"] == .object(["label": .string("Spent")]))
        guard case .array(let marks)? = sideways["marks"], case .object(let first)? = marks.first
        else {
            Issue.record("no marks")
            return
        }
        #expect(first["x"] == .string("Food"))
        #expect(first["y"] == .string("120.1"))

        // A chart of both kinds stands upright.
        let mixed = try spec(
            of: Chart {
                BarMark(x: .value("Spent", 1), y: .value("Kind", "Food"))
                BarMark(x: .value("Kind", "Rent"), y: .value("Spent", 2))
            })
        #expect(mixed["orientation"] == nil)
    }

    @Test func aChartFillsItsSpace() throws {
        let host = HeadlessHost(plugins: [ChartsPlugin.self])
        try host.mount(Chart { BarMark(x: .value("A", "a"), y: .value("B", 1)) })
        let element = try #require(host.find(kind: "charts/chart"))
        #expect(element.classes.contains("spar-fill-h") && element.classes.contains("spar-fill-v"))
    }

    @Test func aProportionBarIsAsTallAsItsLegendAndItsBarWhateverItsOffered() throws {
        func classes(_ chart: some View) throws -> [String] {
            let host = HeadlessHost(plugins: [ChartsPlugin.self])
            try host.mount(chart)
            return try #require(host.find(kind: "charts/chart")).classes
        }
        let parts = [("Spent", 3), ("Saved", 1), ("Left", 2)]
        let proportion = Chart(parts) { part in
            BarMark(x: .value("Amount", part.1), y: .value("Budget", "May"))
                .foregroundStyle(by: .value("Part", part.0))
        }
        let bar = try classes(proportion.chartXAxis(.hidden).chartYAxis(.hidden))
        #expect(bar.contains("spar-fill-h"))
        #expect(!bar.contains("spar-fill-v"))
        // With an axis, or more than one category, it's a chart like any other.
        #expect(try classes(proportion.chartXAxis(.hidden)).contains("spar-fill-v"))
        let twoCategories = Chart {
            BarMark(x: .value("Amount", 1), y: .value("Budget", "May"))
            BarMark(x: .value("Amount", 2), y: .value("Budget", "June"))
        }
        #expect(
            try classes(twoCategories.chartXAxis(.hidden).chartYAxis(.hidden)).contains(
                "spar-fill-v"))
    }

    // MARK: Dense and scientific charts

    private func marks(_ fields: [String: JSONValue]) -> [[String: JSONValue]] {
        guard case .array(let all)? = fields["marks"] else { return [] }
        return all.compactMap { mark in
            if case .object(let fields) = mark { fields } else { nil }
        }
    }

    private func object(_ value: JSONValue?) -> [String: JSONValue] {
        if case .object(let fields)? = value { fields } else { [:] }
    }

    @Test func aLineHasPointsOnlyWhenItAsksForThem() throws {
        let fields = try spec(
            of: Chart {
                LineMark(x: .value("t", 1), y: .value("v", 2))
                LineMark(x: .value("t", 2), y: .value("v", 3)).symbol(.circle)
                LineMark(x: .value("t", 3), y: .value("v", 4)).symbol(.square)
            })
        let symbols = marks(fields).map { $0["symbol"] }
        #expect(symbols == [nil, .string("circle"), .string("square")])
    }

    @Test func aLineStyleSetsALinesAndARulesWidthAndDashes() throws {
        let fields = try spec(
            of: Chart {
                LineMark(x: .value("t", 1), y: .value("v", 2))
                    .lineStyle(StrokeStyle(lineWidth: 3, dash: [4, 2]))
                RuleMark(x: .value("Peak", 1.5))
                    .lineStyle(StrokeStyle(dash: [6, 3]))
                RuleMark(x: .value("Peak", 2.5))
            })
        let all = marks(fields)
        #expect(all[0]["width"] == .number(3))
        #expect(all[0]["dash"] == .array([.number(4), .number(2)]))
        #expect(all[1]["width"] == .number(1))
        #expect(all[1]["dash"] == .array([.number(6), .number(3)]))
        #expect(all[2]["dash"] == nil && all[2]["width"] == nil)
    }

    @Test func aRulesForegroundStyleNamesATextStyle() throws {
        let fields = try spec(
            of: Chart {
                LineMark(x: .value("t", 1), y: .value("v", 2))
                RuleMark(x: .value("Peak", 1.5)).foregroundStyle(.secondary)
                RuleMark(x: .value("Peak", 2.5))
            })
        let all = marks(fields)
        #expect(all[1]["style"] == .string("secondary"))
        #expect(all[2]["style"] == nil)
    }

    @Test func aLogYScaleAndADomainAreCarriedOnTheAxes() throws {
        let line = Chart {
            LineMark(x: .value("t", 1), y: .value("v", 1e-10))
            LineMark(x: .value("t", 2), y: .value("v", 5e-5))
        }
        #expect(object(try spec(of: line)["y"])["scale"] == nil)
        let log = try spec(of: line.chartYScale(type: .log))
        #expect(object(log["y"])["scale"] == .string("log"))
        let linear = try spec(of: line.chartYScale(type: .log).chartYScale(type: .linear))
        #expect(object(linear["y"])["scale"] == nil)
        let fixed = try spec(
            of: line.chartXScale(domain: 0...600).chartYScale(domain: 1e-12...1, type: .log))
        #expect(object(fixed["x"])["domain"] == .array([.number(0), .number(600)]))
        #expect(object(fixed["y"])["domain"] == .array([.number(1e-12), .number(1)]))
        #expect(object(fixed["y"])["scale"] == .string("log"))
    }

    @Test func aDateDomainIsInMilliseconds() throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let end = Date(timeIntervalSince1970: 2_000)
        let fields = try spec(
            of: Chart { LineMark(x: .value("t", start), y: .value("v", 1)) }
                .chartXScale(domain: start...end))
        #expect(object(fields["x"])["domain"] == .array([.number(1_000_000), .number(2_000_000)]))
        // A category axis has no domain.
        let categories = try spec(
            of: Chart { BarMark(x: .value("m", "Jan"), y: .value("v", 1)) }
                .chartXScale(domain: "A"..."Z"))
        #expect(object(categories["x"])["domain"] == nil)
    }

    @Test func anAxisLabelNamesTheAxisAndTheColumnTheTableAndTooltipsUse() throws {
        let plain = try spec(of: Chart { LineMark(x: .value("t", 1), y: .value("v", 2)) })
        #expect(object(plain["x"])["titled"] == nil)
        let fields = try spec(
            of: Chart { LineMark(x: .value("t", 1), y: .value("v", 2)) }
                .chartXAxisLabel("Time (s)").chartYAxisLabel("Signal (a.u.)"))
        #expect(object(fields["x"])["label"] == .string("Time (s)"))
        #expect(object(fields["x"])["titled"] == .bool(true))
        #expect(object(fields["y"])["label"] == .string("Signal (a.u.)"))
        #expect(object(fields["y"])["titled"] == .bool(true))
    }

    @Test func horizontalBarsRunTheirValuesAlongX() throws {
        let fields = try spec(
            of: Chart {
                BarMark(x: .value("Spent", 5), y: .value("Kind", "Rent"))
            }
            .chartXAxisLabel("Dollars").chartYAxisLabel("Kind of spending")
            .chartXScale(domain: 0...10)
            .chartValueFormat(.currency("USD"), axis: .horizontal))
        // The page's x axis is the categories', and its y axis the values'.
        #expect(object(fields["x"])["label"] == .string("Kind of spending"))
        #expect(object(fields["y"])["label"] == .string("Dollars"))
        #expect(object(fields["y"])["domain"] == .array([.number(0), .number(10)]))
        #expect(object(fields["x"])["domain"] == nil)
        #expect(
            fields["format"] == .object(["style": .string("currency"), "currency": .string("USD")]))
        #expect(fields["xFormat"] == nil)
    }

    @Test func eachAxisHasItsOwnFormat() throws {
        let line = Chart { LineMark(x: .value("t", 1), y: .value("v", 2)) }
        let both = try spec(
            of: line.chartValueFormat(.scientific, axis: .horizontal)
                .chartValueFormat(.percent, axis: .vertical))
        #expect(both["xFormat"] == .object(["style": .string("scientific")]))
        #expect(both["format"] == .object(["style": .string("percent")]))
        // The existing form sets the value format, and a chart sends no x format unless set.
        let value = try spec(of: line.chartValueFormat(.scientific))
        #expect(value["format"] == .object(["style": .string("scientific")]))
        #expect(value["xFormat"] == nil)
    }
}
