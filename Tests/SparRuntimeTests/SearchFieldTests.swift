import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

private struct Focusing: View {
    @FocusState private var isFocused: Bool
    @State private var query = ""

    var body: some View {
        VStack {
            SearchField(text: $query).focused($isFocused)
            Text(isFocused ? "searching" : "idle")
            Button("Go") { isFocused = true }
        }
    }
}

@MainActor
@Suite struct SearchFieldTests {
    private func field(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.find(kind: "input"))
    }

    // MARK: Elements

    @Test func itIsASearchBoxWithAMagnifierAndAClearButton() throws {
        let host = HeadlessHost()
        try host.mount(SearchField("Search files", text: .constant("cats")))
        let group = try #require(host.find(role: "search"))
        #expect(group.kind == "div")
        #expect(group.classes.contains("spar-search"))
        let parts = group.children.compactMap { host.tree.nodes[$0] }
        #expect(parts.map(\.kind) == ["svg", "input", "button"])
        #expect(parts[0].classes.contains("spar-icon"))
        #expect(parts[0].attributes["aria-hidden"]?.description == "true")
        let input = try field(host)
        #expect(input.attributes["type"]?.description == "search")
        #expect(input.attributes["placeholder"]?.description == "Search files")
        #expect(input.attributes["aria-label"]?.description == "Search files")
        #expect(input.classes.contains("spar-textfield"))
        #expect(input.classes.contains("spar-search-input"))
        #expect(input.inputValue == "cats")
        #expect(input.attributes["data-spar-debounce"] == nil)
        let clear = parts[2]
        #expect(clear.classes.contains("spar-search-clear"))
        #expect(clear.attributes["type"]?.description == "button")
        #expect(clear.attributes["aria-label"]?.description == "Clear")
        #expect(clear.listeners.isEmpty, "the page clears the field; Swift hears an ordinary input")
        #expect(host.warnings.isEmpty)
    }

    @Test func theMagnifierIsFromTheIconSet() throws {
        let host = HeadlessHost()
        try host.mount(SearchField(text: .constant("")))
        let use = try #require(host.find(kind: "svg:use"))
        #expect(use.attributes["href"]?.description == "#spar-icon-search")
    }

    @Test func anEmptyPromptBecomesSearch() throws {
        let host = HeadlessHost()
        try host.mount(SearchField("", text: .constant("")))
        let input = try field(host)
        #expect(input.attributes["placeholder"]?.description == "Search")
        #expect(input.attributes["aria-label"]?.description == "Search")
    }

    @Test func disabledReachesTheInputAndTheButton() throws {
        let host = HeadlessHost()
        try host.mount(SearchField(text: .constant("x")).disabled(true))
        #expect(try field(host).attributes["disabled"]?.description == "true")
        let clear = try #require(host.findAll { $0.kind == "button" }.first)
        #expect(clear.attributes["disabled"]?.description == "true")
    }

    // MARK: Debounce

    @Test func aDebounceBecomesAnAttributeInMilliseconds() throws {
        for (debounce, expected): (Duration, String?) in [
            (.zero, nil), (.milliseconds(250), "250"), (.seconds(1), "1000"),
            (.milliseconds(-5), nil), (.microseconds(1500), "2"),
        ] {
            let host = HeadlessHost()
            try host.mount(SearchField(text: .constant(""), debounce: debounce))
            #expect(try field(host).attributes["data-spar-debounce"]?.description == expected)
        }
    }

    // MARK: Events

    @Test func typingWritesTheBindingAndClearingIsAnOrdinaryEdit() throws {
        var text = ""
        let host = HeadlessHost()
        try host.mount(SearchField(text: Binding(get: { text }, set: { text = $0 })))
        try host.type("cat", into: field(host))
        #expect(text == "cat")
        // The page empties the field and reports it, as it does for any edit.
        try host.type("", into: field(host))
        #expect(text == "")
        #expect(host.tree.nodes[try field(host).id]?.inputValue == "")
    }

    @Test func onSubmitReceivesTheText() throws {
        var text = ""
        var submitted: [String] = []
        let host = HeadlessHost()
        try host.mount(
            SearchField(
                text: Binding(get: { text }, set: { text = $0 }),
                onSubmit: { submitted.append($0) }))
        try host.type("dog", into: field(host))
        try host.send(EventPayload(kind: "spar-submit", value: "dog"), to: field(host))
        #expect(submitted == ["dog"])
        #expect(text == "dog")
    }

    @Test func withoutOnSubmitNothingListensForSubmit() throws {
        let host = HeadlessHost()
        try host.mount(SearchField(text: .constant("")))
        #expect(try field(host).listeners["spar-submit"] == nil)
        #expect(try field(host).listeners["input"] != nil)
    }

    @Test func focusStateReachesTheInput() throws {
        let host = HeadlessHost()
        try host.mount(Focusing())
        try host.click(host.find(text: "Go"))
        #expect(host.find(text: "searching") != nil)
        #expect(host.tree.focused == host.find(kind: "input")?.id)
        try host.focus(host.findAll { $0.kind == "button" }.first)
        #expect(host.find(text: "idle") != nil)
    }

    // MARK: Placement

    @Test func searchableAddsTheFieldAsTheFirstRow() throws {
        let host = HeadlessHost()
        try host.mount(Text("Results").searchable(text: .constant("")))
        let group = try #require(host.find(role: "search"))
        let stack = try #require(host.tree.nodes[group.parent])
        let order = stack.children.compactMap { host.tree.nodes[$0] }
        #expect(order.first?.id == group.id)
        #expect(order.count == 2)
        #expect(host.text(of: order[1]) == "Results")
        #expect(!group.classes.contains("spar-search-sidebar"))
        #expect(!group.classes.contains("spar-search-toolbar"))
    }

    @Test func searchableTakesItsParametersAndPlacement() throws {
        var submitted: [String] = []
        let host = HeadlessHost()
        try host.mount(
            Text("Results").searchable(
                text: .constant(""), placement: .sidebar, prompt: "Find",
                debounce: .milliseconds(200),
                onSubmit: { submitted.append($0) }))
        let group = try #require(host.find(role: "search"))
        #expect(group.classes.contains("spar-search-sidebar"))
        let input = try field(host)
        #expect(input.attributes["placeholder"]?.description == "Find")
        #expect(input.attributes["data-spar-debounce"]?.description == "200")
        try host.send(EventPayload(kind: "spar-submit", value: "x"), to: input)
        #expect(submitted == ["x"])
    }

    @Test func theToolbarPlacementHasItsOwnWidthClass() throws {
        let host = HeadlessHost()
        try host.mount(Text("x").searchable(text: .constant(""), placement: .toolbar))
        let group = try #require(host.find(role: "search"))
        #expect(group.classes.contains("spar-search-toolbar"))
    }

    @Test func aSidebarColumnNeedsNoPlacementToBeStyled() throws {
        let host = HeadlessHost()
        try host.mount(
            NavigationSplitView {
                Text("Items").searchable(text: .constant(""))
            } detail: {
                Text("Detail")
            })
        let group = try #require(host.find(role: "search"))
        var at = host.tree.nodes[group.parent]
        var inSidebar = false
        while let node = at {
            if node.classes.contains("spar-split-sidebar") { inSidebar = true }
            at = host.tree.nodes[node.parent]
        }
        #expect(
            inSidebar, "the stylesheet draws a field under .spar-split-sidebar as the sidebar's")
    }
}
