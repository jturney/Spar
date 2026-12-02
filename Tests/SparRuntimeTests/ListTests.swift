import Observation
import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

private struct Station: Identifiable, Equatable {
    let id: Int
    let name: String
}

private let allStations = [
    Station(id: 1, name: "Alpha"), Station(id: 2, name: "Bravo"), Station(id: 3, name: "Charlie"),
    Station(id: 4, name: "Delta"), Station(id: 5, name: "Echo"),
]

@MainActor
@Observable
private final class Picked {
    var one: Int?
    var many = Set<Int>()
    var stations = allStations
}

private struct SingleList: View {
    let picked: Picked

    var body: some View {
        List(picked.stations, selection: Bindable(picked).one) { Text($0.name) }
    }
}

private struct MultipleList: View {
    let picked: Picked

    var body: some View {
        List(picked.stations, selection: Bindable(picked).many) { Text($0.name) }
    }
}

private struct SectionedList: View {
    let picked: Picked

    var body: some View {
        List(
            sections: [
                ListSection("Pinned", Array(picked.stations.prefix(2))),
                ListSection("Recent", Array(picked.stations.dropFirst(2))),
            ], selection: Bindable(picked).many
        ) { Text($0.name) }
    }
}

private struct AnimatedList: View {
    let picked: Picked

    var body: some View {
        List(picked.stations, selection: Bindable(picked).one) {
            Text($0.name).transition(.opacity)
        }
    }
}

@MainActor
@Suite struct ListTests {
    private func attribute(_ node: HeadlessNode?, _ name: String) -> String? {
        node?.attributes[name]?.description
    }

    private func list(_ host: HeadlessHost) -> HeadlessNode? {
        host.findAll { $0.classes.contains("spar-list") }.first
    }

    /// The classes of the list, less the ones that say how it is laid out.
    private func listClasses(_ host: HeadlessHost) -> [String]? {
        list(host)?.classes.filter { !$0.hasPrefix("spar-fill-") }
    }

    private func rows(_ host: HeadlessHost) -> [HeadlessNode] {
        host.findAll { $0.classes.contains("spar-list-row") }
    }

    private func selected(_ host: HeadlessHost) -> [String] {
        rows(host).filter { attribute($0, "aria-selected") == "true" }.map { host.text(of: $0) }
    }

    private func select(
        _ host: HeadlessHost, _ mode: String, row: Int
    ) throws {
        try host.send(EventPayload(kind: "spar-select", value: mode), to: rows(host)[row])
    }

    // MARK: Roles

    @Test func aListThatSelectsOneRowIsAListboxOfOptions() throws {
        let picked = Picked()
        picked.one = 2
        let host = HeadlessHost()
        try host.mount(SingleList(picked: picked))
        let list = try #require(list(host))
        #expect(list.kind == "div")
        #expect(listClasses(host) == ["spar-list"])
        #expect(attribute(list, "role") == "listbox")
        #expect(attribute(list, "aria-multiselectable") == nil)
        let rows = rows(host)
        #expect(rows.map { host.text(of: $0) } == ["Alpha", "Bravo", "Charlie", "Delta", "Echo"])
        #expect(rows.allSatisfy { attribute($0, "role") == "option" })
        #expect(
            rows.map { attribute($0, "aria-selected") } == [
                "false", "true", "false", "false", "false",
            ])
        #expect(host.warnings.isEmpty)
    }

    @Test func aListThatSelectsSeveralRowsIsMultiselectable() throws {
        let picked = Picked()
        picked.many = [1, 3]
        let host = HeadlessHost()
        try host.mount(MultipleList(picked: picked))
        #expect(attribute(list(host), "role") == "listbox")
        #expect(attribute(list(host), "aria-multiselectable") == "true")
        #expect(selected(host) == ["Alpha", "Charlie"])
    }

    @Test func aListOfDataWithNoSelectionIsAListOfListItems() throws {
        let host = HeadlessHost()
        try host.mount(List(allStations) { Text($0.name) })
        #expect(attribute(list(host), "role") == "list")
        #expect(rows(host).allSatisfy { attribute($0, "role") == "listitem" })
        #expect(rows(host).allSatisfy { attribute($0, "aria-selected") == nil })
        #expect(host.warnings.isEmpty)
    }

    @Test func aRowLaysItsViewsOutInALine() throws {
        let host = HeadlessHost()
        try host.mount(
            List(allStations) { station in
                Text(station.name)
                Spacer()
                Text("\(station.id)")
            })
        let row = try #require(rows(host).first)
        #expect(
            row.classes.filter { !$0.hasPrefix("spar-fill-") }
                == ["spar-list-row", "spar-hstack", "spar-align-center", "spar-compress-h"])
    }

    // MARK: Selection

    @Test func aSelectionRequestSelectsTheRow() async throws {
        let picked = Picked()
        let host = HeadlessHost()
        try host.mount(SingleList(picked: picked))
        try select(host, "replace", row: 2)
        #expect(picked.one == 3)
        try await host.settle()
        #expect(selected(host) == ["Charlie"])
        try select(host, "toggle", row: 2)
        #expect(picked.one == nil)
        try select(host, "replace", row: 0)
        try select(host, "all", row: 1)
        #expect(picked.one == 1)
    }

    @Test func severalRowsSelectByReplaceToggleExtendAndAll() async throws {
        let picked = Picked()
        let host = HeadlessHost()
        try host.mount(MultipleList(picked: picked))
        try select(host, "replace", row: 1)
        #expect(picked.many == [2])
        try select(host, "extend", row: 3)
        #expect(picked.many == [2, 3, 4])
        try select(host, "toggle", row: 2)
        #expect(picked.many == [2, 4])
        try select(host, "toggle", row: 0)
        #expect(picked.many == [1, 2, 4])
        try select(host, "all", row: 0)
        #expect(picked.many == [1, 2, 3, 4, 5])
        try await host.settle()
        #expect(selected(host).count == 5)
    }

    @Test func extendingWithNoAnchorSelectsOnlyTheRow() throws {
        let picked = Picked()
        let host = HeadlessHost()
        try host.mount(MultipleList(picked: picked))
        try select(host, "extend", row: 3)
        #expect(picked.many == [4])
    }

    @Test func extendingGoesUpFromTheAnchorToo() throws {
        let picked = Picked()
        let host = HeadlessHost()
        try host.mount(MultipleList(picked: picked))
        try select(host, "replace", row: 3)
        try select(host, "extend", row: 1)
        #expect(picked.many == [2, 3, 4])
    }

    @Test func aSelectionHoldingAnIdNotInTheDataIsKept() async throws {
        let picked = Picked()
        picked.one = 4
        picked.many = [2, 4]
        let host = HeadlessHost()
        try host.mount(SingleList(picked: picked))
        picked.stations = picked.stations.filter { $0.id != 4 }
        try await host.settle()
        #expect(selected(host).isEmpty)
        #expect(picked.one == 4)
        picked.stations = allStations
        try await host.settle()
        #expect(selected(host) == ["Delta"])
    }

    @Test func aRowKeepsItsElementWhenTheDataMoves() async throws {
        let picked = Picked()
        let host = HeadlessHost()
        try host.mount(SingleList(picked: picked))
        let echo = try #require(rows(host).last)
        picked.stations.reverse()
        try await host.settle()
        #expect(rows(host).first == echo)
        #expect(
            rows(host).map { host.text(of: $0) } == ["Echo", "Delta", "Charlie", "Bravo", "Alpha"])
    }

    // MARK: Sections

    @Test func sectionsAreNamedGroupsOfRowsWithHiddenHeaders() async throws {
        let picked = Picked()
        picked.many = [3]
        let host = HeadlessHost()
        try host.mount(SectionedList(picked: picked))
        let groups = host.findAll { $0.classes.contains("spar-list-section") }
        #expect(groups.map { attribute($0, "role") } == ["group", "group"])
        #expect(groups.map { attribute($0, "aria-label") } == ["Pinned", "Recent"])
        let headers = host.findAll { $0.classes.contains("spar-list-section-header") }
        #expect(headers.map { host.text(of: $0) } == ["Pinned", "Recent"])
        #expect(headers.allSatisfy { attribute($0, "aria-hidden") == "true" })
        #expect(rows(host).count == 5)
        #expect(selected(host) == ["Charlie"])
        // Extending crosses the sections, in the order they are shown.
        try select(host, "replace", row: 1)
        try select(host, "extend", row: 3)
        #expect(picked.many == [2, 3, 4])
        #expect(host.warnings.isEmpty)
    }

    @Test func sectionViewsGroupTheRowsOfAListOfViews() throws {
        let host = HeadlessHost()
        try host.mount(
            List {
                Section("Pinned") {
                    Text("Inbox")
                    Text("Today")
                }
                Section {
                    Text("Archive")
                } header: {
                    Text("Other")
                } footer: {
                    Text("Old mail")
                }
            })
        let groups = host.findAll { $0.classes.contains("spar-list-section") }
        #expect(groups.map { attribute($0, "aria-label") } == ["Pinned", nil])
        #expect(rows(host).map { host.text(of: $0) } == ["Inbox", "Today", "Archive"])
        #expect(rows(host).allSatisfy { attribute($0, "role") == "listitem" })
        let headers = host.findAll { $0.classes.contains("spar-list-section-header") }
        #expect(headers.map { host.text(of: $0) } == ["Pinned", "Other"])
        let footers = host.findAll { $0.classes.contains("spar-list-section-footer") }
        #expect(footers.map { host.text(of: $0) } == ["Old mail"])
        #expect(host.warnings.isEmpty)
    }

    // MARK: Views as rows

    @Test func eachTopLevelViewIsARowThroughTuplesConditionalsAndForEach() async throws {
        let picked = Picked()
        let host = HeadlessHost()
        struct Rows: View {
            let picked: Picked
            @State var showMore = true

            var body: some View {
                List {
                    Text("First")
                    if showMore {
                        Text("More")
                    }
                    ForEach(picked.stations) { Text($0.name) }
                    HStack {
                        Text("Left")
                        Text("Right")
                    }
                }
            }
        }
        try host.mount(Rows(picked: picked))
        #expect(
            rows(host).map { host.text(of: $0) }
                == ["First", "More", "Alpha", "Bravo", "Charlie", "Delta", "Echo", "LeftRight"])
        // ForEach rows keep their identity by id.
        let echo = rows(host)[6]
        picked.stations.reverse()
        try await host.settle()
        #expect(rows(host)[2] == echo)
    }

    // MARK: Style

    @Test func theStyleIsAClassAndAutomaticHasNone() throws {
        let picked = Picked()
        for (style, classes) in [
            (ListStyle.automatic, ["spar-list"]), (.plain, ["spar-list", "spar-list-plain"]),
            (.sidebar, ["spar-list", "spar-list-sidebar"]),
        ] {
            let host = HeadlessHost()
            try host.mount(SingleList(picked: picked).listStyle(style))
            #expect(listClasses(host) == classes)
        }
    }

    @Test func theNearestStyleAboveAListWins() throws {
        let picked = Picked()
        let host = HeadlessHost()
        try host.mount(
            VStack {
                SingleList(picked: picked).listStyle(.sidebar)
            }.listStyle(.plain))
        #expect(listClasses(host) == ["spar-list", "spar-list-sidebar"])
        let outer = HeadlessHost()
        try outer.mount(VStack { SingleList(picked: picked) }.listStyle(.plain))
        #expect(listClasses(outer) == ["spar-list", "spar-list-plain"])
    }

    // MARK: Diagnostics

    @Test func aControlInARowThatSelectsIsReported() throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(
            List(allStations, selection: .constant(nil)) { station in
                HStack {
                    Text(station.name)
                    Button("Open") {}
                }
            })
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("Button in a row of a List") == true)
    }

    @Test func aControlInARowOfAListWithNoSelectionIsFine() throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(
            List(allStations) { station in
                HStack {
                    Text(station.name)
                    Button("Open") {}
                }
            })
        #expect(host.warnings.isEmpty)
    }

    // MARK: Windowing

    private func manyStations(_ count: Int) -> [Station] {
        (1...count).map { Station(id: $0, name: "Station \($0)") }
    }

    private func body(_ host: HeadlessHost) -> HeadlessNode? {
        host.findAll { $0.classes.contains("spar-list-body") }.first
    }

    @Test func aListWithARowHeightRendersOnlyTheRowsInView() throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(
            List(manyStations(10_000), selection: .constant(nil)) { Text($0.name) }
                .listRowHeight(28))
        let list = try #require(list(host))
        #expect(list.classes.contains("spar-list-windowed"))
        #expect(list.styles["--spar-list-row-height"] == .string("28px"))
        #expect(rows(host).count == 60)
        let body = try #require(body(host))
        #expect(attribute(body, "role") == "presentation")
        #expect(attribute(body, "data-spar-first") == "0")
        #expect(attribute(body, "data-spar-end") == "60")
        #expect(attribute(body, "data-spar-count") == "10000")
        #expect(body.styles["--spar-list-count"] == .string("10000"))
        #expect(attribute(rows(host)[0], "aria-posinset") == "1")
        #expect(attribute(rows(host)[0], "aria-setsize") == "10000")
        #expect(host.warnings.isEmpty)
    }

    @Test func theRangeThePageReportsMovesTheWindowWithoutRerenderingTheRest() async throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(
            List(manyStations(10_000), selection: .constant(nil)) { Text($0.name) }
                .listRowHeight(28))
        try host.send(EventPayload(kind: "spar-range", value: "4000,4050"), to: list(host))
        try await host.settle()
        #expect(rows(host).count == 50)
        #expect(host.text(of: rows(host)[0]) == "Station 4001")
        #expect(attribute(rows(host)[0], "aria-posinset") == "4001")
        #expect(attribute(body(host), "data-spar-first") == "4000")
        // Nonsense from the page is ignored.
        try host.send(EventPayload(kind: "spar-range", value: "x"), to: list(host))
        try host.send(EventPayload(kind: "spar-range", value: "9,3"), to: list(host))
        try await host.settle()
        #expect(rows(host).count == 50)
        // A range past the end is held to the rows there are.
        try host.send(EventPayload(kind: "spar-range", value: "9990,10100"), to: list(host))
        try await host.settle()
        #expect(rows(host).count == 10)
        #expect(host.warnings.isEmpty)
    }

    @Test func aWindowedListStillSelectsByIdAcrossTheWholeData() async throws {
        let picked = Picked()
        picked.stations = manyStations(5_000)
        let host = HeadlessHost()
        try host.mount(
            List(picked.stations, selection: Bindable(picked).many) { Text($0.name) }
                .listRowHeight(28))
        try select(host, "replace", row: 2)
        try select(host, "all", row: 2)
        #expect(picked.many.count == 5_000)
        try select(host, "replace", row: 0)
        try host.send(EventPayload(kind: "spar-range", value: "100,160"), to: list(host))
        try await host.settle()
        try select(host, "extend", row: 5)
        #expect(picked.many == Set(1...106))
    }

    @Test func aListWithNoRowHeightRendersEveryRow() throws {
        let host = HeadlessHost()
        try host.mount(List(manyStations(300)) { Text($0.name) })
        #expect(rows(host).count == 300)
        #expect(body(host) == nil)
        #expect(attribute(rows(host)[0], "aria-posinset") == nil)
    }

    @Test func aLongListWithNoRowHeightIsReportedInDevelopmentOnly() throws {
        let development = HeadlessHost(diagnostics: .development)
        try development.mount(List(manyStations(501)) { Text($0.name) })
        #expect(development.warnings.count == 1)
        #expect(development.warnings.first?.contains("listRowHeight") == true)
        let short = HeadlessHost(diagnostics: .development)
        try short.mount(List(manyStations(500)) { Text($0.name) })
        #expect(short.warnings.isEmpty)
        let fixed = HeadlessHost(diagnostics: .development)
        try fixed.mount(List(manyStations(501)) { Text($0.name) }.listRowHeight(30))
        #expect(fixed.warnings.isEmpty)
        let release = HeadlessHost(diagnostics: .off)
        try release.mount(List(manyStations(501)) { Text($0.name) })
        #expect(release.warnings.isEmpty)
    }

    @Test func aRowHeightOnAListOfSectionsOrViewsIsReportedAndEveryRowRenders() throws {
        let host = HeadlessHost()
        try host.mount(
            List(
                sections: [ListSection("All", allStations)],
                selection: .constant(Optional<Int>.none)
            ) { Text($0.name) }
            .listRowHeight(30))
        #expect(rows(host).count == 5)
        #expect(list(host)?.classes.contains("spar-list-windowed") == false)
        #expect(host.warnings.count == 1)
        let views = HeadlessHost()
        try views.mount(List { Text("a") }.listRowHeight(30))
        #expect(views.warnings.count == 1)
    }

    // MARK: Motion

    @Test func aTransitionOnARowsViewLandsOnTheRowElement() throws {
        let host = HeadlessHost()
        try host.mount(
            List(allStations, selection: .constant(nil)) {
                Text($0.name).transition(.slide.combined(with: .opacity))
            })
        let transitions = rows(host).map { attribute($0, "data-spar-transition") }
        #expect(transitions == Array(repeating: transitions[0], count: 5))
        #expect(transitions[0]?.isEmpty == false)
        let inner = host.findAll { $0.kind == "span" }
        #expect(inner.allSatisfy { attribute($0, "data-spar-transition") == nil })
        let views = HeadlessHost()
        try views.mount(
            List {
                Text("a").transition(.opacity)
                Section("S") { Text("b").transition(.opacity) }
            })
        #expect(rows(views).allSatisfy { attribute($0, "data-spar-transition") != nil })
    }

    @Test func aRowWithNoTransitionHasNoneAndAnInactiveOneNeither() throws {
        let host = HeadlessHost()
        try host.mount(List(allStations) { Text($0.name) })
        #expect(rows(host).allSatisfy { attribute($0, "data-spar-transition") == nil })
    }

    @Test func aRowRemovedInAnAnimatedChangeLeavesAsAnElementThenIsRemoved() async throws {
        let picked = Picked()
        let host = HeadlessHost()
        try host.mount(AnimatedList(picked: picked))
        let removed = try #require(rows(host).first { host.text(of: $0) == "Charlie" })
        withAnimation { picked.stations.removeAll { $0.id == 3 } }
        try await host.settle()
        // The row element stays, leaving, until the page reports it left.
        #expect(host.lastOps.contains { $0.hasPrefix("leave") })
        #expect(host.tree.nodes[removed.id]?.isLeaving == true)
        try host.finishLeaving()
        #expect(host.tree.nodes[removed.id] == nil)
        #expect(rows(host).count == 4)
        // An animated insertion mounts the row with its transition.
        withAnimation { picked.stations.insert(Station(id: 9, name: "Zulu"), at: 0) }
        try await host.settle()
        let added = try #require(rows(host).first { host.text(of: $0) == "Zulu" })
        #expect(attribute(added, "data-spar-transition")?.isEmpty == false)
        #expect(host.lastOps.contains { $0.contains("animate") })
    }
}
