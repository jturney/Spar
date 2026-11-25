import SparCore
import SparForms
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// What a test's form holds, read and changed from outside it.
@MainActor
@Observable
private final class Budget {
    var amount: Decimal?
    var rate: Decimal?
    var start: CalendarDate?
    var isValid = false
    var showsAllMessages = false
}

private struct BudgetForm: View {
    @Bindable var budget: Budget

    var body: some View {
        Form(isValid: $budget.isValid, showsAllMessages: budget.showsAllMessages) {
            CurrencyField("Monthly budget", value: $budget.amount, currency: "USD")
                .validate { $0 == nil ? "Enter a budget" : nil }
            PercentField("Savings rate", value: $budget.rate)
                .validate { ($0 ?? 0) > 1 ? "At most 100%" : nil }
            DateField("Start date", value: $budget.start)
        }
    }
}

@MainActor
@Observable
private final class Shown {
    var shown = true
    var isValid = true
}

/// A form whose one field comes and goes.
private struct OptionalField: View {
    @Bindable var toggle: Shown
    @State private var amount: Decimal?

    var body: some View {
        Form(isValid: $toggle.isValid) {
            if toggle.shown {
                CurrencyField("Amount", value: $amount, currency: "USD")
                    .validate { $0 == nil ? "Required" : nil }
            }
        }
    }
}

@MainActor
@Suite struct FormsTests {
    private func mounted(_ budget: Budget) throws -> HeadlessHost {
        let host = HeadlessHost(plugins: [FormsPlugin.self])
        try host.mount(BudgetForm(budget: budget))
        return host
    }

    private func fields(_ host: HeadlessHost) -> [HeadlessNode] {
        host.findAll { $0.kind == "forms/number" || $0.kind == "forms/date" }
    }

    @Test func fieldsAreTheFormsPluginsElements() throws {
        let host = try mounted(Budget())
        let fields = fields(host)
        #expect(fields.map(\.kind) == ["forms/number", "forms/number", "forms/date"])
        #expect(fields[0].attributes["format"] == .string("currency"))
        #expect(fields[0].attributes["currency"] == .string("USD"))
        #expect(fields[0].attributes["label"] == .string("Monthly budget"))
        #expect(fields[1].attributes["format"] == .string("percent"))
        #expect(fields[1].attributes["decimals"] == .int(2))
        #expect(fields[0].attributes[".value"] == .string(""))
        #expect(host.warnings.isEmpty)
    }

    @Test func typedValuesAreExactDecimalsAndArentEchoedBack() async throws {
        let budget = Budget()
        let host = try mounted(budget)
        try host.send(EventPayload(kind: "input", value: "12500.1"), to: fields(host)[0])
        #expect(budget.amount == Decimal(string: "12500.1"))
        // 0.1 isn't exact in binary; as a Decimal it is.
        #expect(budget.amount.map { "\($0)" } == "12500.1")
        try host.send(EventPayload(kind: "input", value: "0.0525"), to: fields(host)[1])
        #expect(budget.rate.map { "\($0)" } == "0.0525")
        try await host.settle()
        // The page's own edits aren't sent back: the value stays the one the app last set.
        #expect(fields(host)[0].attributes[".value"] == .string(""))
        #expect(fields(host)[1].attributes[".value"] == .string(""))
    }

    @Test func aValueTheAppSetsIsSentToThePage() async throws {
        let budget = Budget()
        let host = try mounted(budget)
        try host.send(EventPayload(kind: "input", value: "12"), to: fields(host)[0])
        budget.amount = Decimal(string: "99.5")
        try await host.settle()
        #expect(fields(host)[0].attributes[".value"] == .string("99.5"))
        budget.start = CalendarDate(year: 2026, month: 11, day: 25)
        try await host.settle()
        #expect(fields(host)[2].attributes[".value"] == .string("2026-11-25"))
    }

    @Test func aDateFieldTakesTheDateInputsISOText() throws {
        let budget = Budget()
        let host = try mounted(budget)
        try host.send(EventPayload(kind: "input", value: "2026-02-28"), to: fields(host)[2])
        #expect(budget.start == CalendarDate(year: 2026, month: 2, day: 28))
        try host.send(EventPayload(kind: "input", value: ""), to: fields(host)[2])
        #expect(budget.start == nil)
    }

    @Test func aMessageShowsOnceTheFieldIsLeftOrAllAreShown() async throws {
        let budget = Budget()
        let host = try mounted(budget)
        #expect(fields(host)[0].attributes["message"] == nil, "an untouched field shows nothing")
        try host.send(EventPayload(kind: "focusout"), to: fields(host)[0])
        try host.flushUpdates()
        #expect(fields(host)[0].attributes["message"] == .string("Enter a budget"))

        let other = Budget()
        other.rate = Decimal(2)
        let second = try mounted(other)
        #expect(fields(second)[1].attributes["message"] == nil)
        other.showsAllMessages = true
        try await second.settle()
        #expect(fields(second)[0].attributes["message"] == .string("Enter a budget"))
        #expect(fields(second)[1].attributes["message"] == .string("At most 100%"))
    }

    @Test func theFormReportsWhetherEveryFieldPasses() async throws {
        let budget = Budget()
        let host = try mounted(budget)
        try await host.settle()
        #expect(budget.isValid == false)
        try host.send(EventPayload(kind: "input", value: "100"), to: fields(host)[0])
        try await host.settle()
        #expect(budget.isValid == true)
        try host.send(EventPayload(kind: "input", value: "1.5"), to: fields(host)[1])
        try await host.settle()
        #expect(budget.isValid == false)
        try host.send(EventPayload(kind: "input", value: "0.5"), to: fields(host)[1])
        try await host.settle()
        #expect(budget.isValid == true)
    }

    @Test func aFieldThatLeavesTheFormTakesItsErrorWithIt() async throws {
        let toggle = Shown()
        let host = HeadlessHost(plugins: [FormsPlugin.self])
        try host.mount(OptionalField(toggle: toggle))
        try await host.settle()
        #expect(toggle.isValid == false)
        toggle.shown = false
        try await host.settle()
        #expect(toggle.isValid == true)
    }
}

@Suite struct CalendarDateTests {
    @Test func readsAndWritesISOText() throws {
        let date = try #require(CalendarDate(iso: "2026-11-25"))
        #expect(date.year == 2026 && date.month == 11 && date.day == 25)
        #expect(date.iso == "2026-11-25")
        #expect(CalendarDate(year: 7, month: 1, day: 2)?.iso == "0007-01-02")
    }

    @Test(arguments: [
        "2026-02-29", "2026-13-01", "2026-00-10", "2026-4-01", "26-04-01", "2026-04-31", "x",
    ])
    func refusesWhatIsntADay(_ text: String) {
        #expect(CalendarDate(iso: text) == nil)
    }

    @Test func knowsLeapYears() {
        #expect(CalendarDate(iso: "2024-02-29") != nil)
        #expect(CalendarDate(iso: "2000-02-29") != nil)
        #expect(CalendarDate(iso: "1900-02-29") == nil)
    }

    @Test func ordersAndCodesAsISOText() throws {
        let earlier = try #require(CalendarDate(iso: "2026-01-31"))
        let later = try #require(CalendarDate(iso: "2026-02-01"))
        #expect(earlier < later)
        #expect(try JSONCoding.encode(earlier) == #""2026-01-31""#)
        #expect(try JSONCoding.decode(CalendarDate.self, from: #""2026-02-01""#) == later)
        #expect(throws: DecodingError.self) {
            try JSONCoding.decode(CalendarDate.self, from: #""2026-02-30""#)
        }
    }
}
