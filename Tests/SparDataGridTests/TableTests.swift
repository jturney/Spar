import Observation
import SparCore
import SparDataGrid
import SparHeadless
import SparRuntime
import Testing

private struct Entry: Identifiable, Equatable {
    let id: Int
    let payee: String
    let cents: Int
}

/// What a test's table holds, read and changed from outside it.
@MainActor
@Observable
private final class Ledger {
    var entries: [Entry]
    var selected = Set<Int>()
    var single: Int?
    var sortOrder: [KeyPathComparator<Entry>] = []

    init(_ entries: [Entry]) {
        self.entries = entries
    }
}

private struct Multiple: View {
    @Bindable var ledger: Ledger

    var body: some View {
        Table(ledger.entries, selection: $ledger.selected, sortOrder: $ledger.sortOrder) {
            TableColumn("Payee", value: \.payee)
            TableColumn("Amount", value: \.cents) { Text("\($0.cents)") }.numeric()
            TableColumn("Note") { _ in Text("-") }
        }
    }
}

private struct Single: View {
    @Bindable var ledger: Ledger

    var body: some View {
        Table(ledger.entries, selection: $ledger.single, sortOrder: $ledger.sortOrder) {
            TableColumn("Payee", value: \.payee)
        }
    }
}

@MainActor
@Suite struct TableTests {
    private func host(_ view: some View) throws -> HeadlessHost {
        let host = HeadlessHost(plugins: [DataGridPlugin.self])
        try host.mount(view)
        return host
    }

    private func rows(_ host: HeadlessHost) -> [HeadlessNode] {
        host.findAll { $0.kind == "datagrid/row" && $0.attributes["header"] != .bool(true) }
    }

    private func payees(_ host: HeadlessHost) -> [String] {
        rows(host).map { row in
            host.text(of: host.findAll { $0.kind == "datagrid/cell" && $0.parent == row.id }[0])
        }
    }

    private func table(_ host: HeadlessHost) -> HeadlessNode? {
        host.find(kind: "datagrid/table")
    }

    @Test func onlyTheRowsInTheReportedRangeAreRendered() async throws {
        let ledger = Ledger((0..<10_000).map { Entry(id: $0, payee: "P\($0)", cents: $0) })
        let host = try host(Multiple(ledger: ledger))
        #expect(rows(host).count == 60, "before the page reports a range")
        let grid = try #require(table(host))
        #expect(grid.attributes["role"] == .string("grid"))
        #expect(grid.attributes["aria-rowcount"] == .int(10_001))
        #expect(grid.attributes["aria-colcount"] == .int(3))
        #expect(grid.attributes["aria-multiselectable"] == .string("true"))
        #expect(
            grid.attributes["columns"]
                == .string("minmax(80px, 1fr) minmax(80px, 1fr) minmax(80px, 1fr)"))

        try host.send(EventPayload(kind: "spar-range", value: "5000,5040"), to: grid)
        try await host.settle()
        let shown = rows(host)
        #expect(shown.count == 40)
        #expect(shown.first?.attributes["aria-rowindex"] == .int(5002))
        #expect(payees(host).first == "P5000")
        let body = try #require(host.find(kind: "datagrid/body"))
        #expect(body.attributes["first"] == .int(5000))
        #expect(body.attributes["end"] == .int(5040))
        #expect(body.attributes["count"] == .int(10_000))
    }

    @Test func aHeaderClickSortsStablyAndAgainReverses() async throws {
        let ledger = Ledger([
            Entry(id: 1, payee: "B", cents: 5), Entry(id: 2, payee: "A", cents: 5),
            Entry(id: 3, payee: "C", cents: 1), Entry(id: 4, payee: "D", cents: 5),
        ])
        let host = try host(Multiple(ledger: ledger))
        let headers = host.findAll { $0.kind == "datagrid/header" }
        #expect(
            headers.map { $0.attributes["aria-sort"] } == [.string("none"), .string("none"), nil])
        #expect(headers[1].attributes["numeric"] == .bool(true))

        try host.click(headers[1])
        try await host.settle()
        // Equal amounts keep their order in the data: B, A, D.
        #expect(payees(host) == ["C", "B", "A", "D"])
        #expect(
            host.findAll { $0.kind == "datagrid/header" }[1].attributes["aria-sort"]
                == .string("ascending"))

        try host.click(host.findAll { $0.kind == "datagrid/header" }[1])
        try await host.settle()
        #expect(payees(host) == ["B", "A", "D", "C"])
        #expect(
            host.findAll { $0.kind == "datagrid/header" }[1].attributes["aria-sort"]
                == .string("descending"))

        // The column without a value doesn't sort.
        #expect(host.findAll { $0.kind == "datagrid/header" }[2].listeners["click"] == nil)
    }

    @Test func selectionFollowsTheRowThroughASort() async throws {
        let ledger = Ledger([
            Entry(id: 1, payee: "B", cents: 2), Entry(id: 2, payee: "A", cents: 1),
            Entry(id: 3, payee: "C", cents: 3),
        ])
        let host = try host(Multiple(ledger: ledger))
        try host.send(EventPayload(kind: "spar-select", value: "replace"), to: rows(host)[0])
        try await host.settle()
        #expect(ledger.selected == [1])
        try host.click(host.findAll { $0.kind == "datagrid/header" }[0])
        try await host.settle()
        #expect(payees(host) == ["A", "B", "C"])
        #expect(
            rows(host).map { $0.attributes["aria-selected"] } == [
                .string("false"), .string("true"), .string("false"),
            ])
    }

    @Test func toggleAndExtendSelectSeveralRows() async throws {
        let ledger = Ledger((1...5).map { Entry(id: $0, payee: "P\($0)", cents: $0) })
        let host = try host(Multiple(ledger: ledger))
        try host.send(EventPayload(kind: "spar-select", value: "replace"), to: rows(host)[1])
        try host.send(EventPayload(kind: "spar-select", value: "extend"), to: rows(host)[3])
        #expect(ledger.selected == [2, 3, 4])
        try host.send(EventPayload(kind: "spar-select", value: "toggle"), to: rows(host)[2])
        #expect(ledger.selected == [2, 4])
        try host.send(EventPayload(kind: "spar-select", value: "toggle"), to: rows(host)[0])
        #expect(ledger.selected == [1, 2, 4])
    }

    @Test func singleSelectionKeepsOneRow() async throws {
        let ledger = Ledger((1...3).map { Entry(id: $0, payee: "P\($0)", cents: $0) })
        let host = try host(Single(ledger: ledger))
        #expect(table(host)?.attributes["aria-multiselectable"] == nil)
        try host.send(EventPayload(kind: "spar-select", value: "replace"), to: rows(host)[2])
        #expect(ledger.single == 3)
        try host.send(EventPayload(kind: "spar-select", value: "extend"), to: rows(host)[0])
        #expect(ledger.single == 1)
        try host.send(EventPayload(kind: "spar-select", value: "toggle"), to: rows(host)[0])
        #expect(ledger.single == nil)
    }

    @Test func aRangeBeyondTheRowsIsClamped() async throws {
        let ledger = Ledger((0..<10).map { Entry(id: $0, payee: "P\($0)", cents: $0) })
        let host = try host(Multiple(ledger: ledger))
        #expect(rows(host).count == 10)
        try host.send(EventPayload(kind: "spar-range", value: "5,40"), to: table(host))
        try await host.settle()
        #expect(rows(host).count == 5)
        ledger.entries.removeLast(8)
        try await host.settle()
        #expect(rows(host).count == 0, "the range is past the two rows left")
        #expect(host.find(kind: "datagrid/body")?.attributes["first"] == .int(2))
    }
}
