import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

private struct Section: Identifiable {
    let id: Int
}

/// A scroll view of sections with a button for each way the app can change the binding.
private struct Contents: View {
    @State var position: Int?
    @State var sections = (1...4).map(Section.init)
    var anchor: UnitPoint?
    var axes: Axis.Set = .vertical

    var body: some View {
        VStack {
            Button("Go to 3") { position = 3 }
            Button("Go to 99") { position = 99 }
            Button("Clear") { position = nil }
            Button("Drop 2") { sections.removeAll { $0.id == 2 } }
            Button("Add 5") { sections.append(Section(id: 5)) }
            Text(position.map { "At \($0)" } ?? "At nothing")
            ScrollView(axes) {
                ForEach(sections) { Text("Section \($0.id)") }
                Text("Footer").id("footer")
            }
            .scrollPosition(id: $position, anchor: anchor)
        }
    }
}

@MainActor
@Suite struct ScrollPositionTests {
    private func host(
        position: Int? = nil, anchor: UnitPoint? = nil, axes: Axis.Set = .vertical
    ) throws -> HeadlessHost {
        let host = HeadlessHost()
        try host.mount(Contents(position: position, anchor: anchor, axes: axes))
        return host
    }

    private func scroller(_ host: HeadlessHost) -> HeadlessNode? {
        host.find(kind: "div").flatMap { _ in
            host.findAll { $0.attributes["data-spar-scroll-position"] != nil }.first
        }
    }

    /// The key the page was given for a target's element.
    private func key(of text: String, in host: HeadlessHost) -> String? {
        host.findAll {
            $0.attributes["data-spar-scroll-target"] != nil && host.text(of: $0) == text
        }
        .first?.attributes["data-spar-scroll-target"]?.description
    }

    private func report(_ text: String?, to host: HeadlessHost) throws {
        let value = text.flatMap { key(of: $0, in: host) } ?? ""
        try host.send(EventPayload(kind: "spar-scrollposition", value: value), to: scroller(host))
    }

    @Test func theTargetsAreMarkedAndTheScrollViewListensForReports() throws {
        let host = try host()
        let scroller = try #require(scroller(host))
        #expect(scroller.listeners["spar-scrollposition"] != nil)
        #expect(scroller.attributes["data-spar-scroll-position"]?.description == "0.0 0.0")
        for text in ["Section 1", "Section 2", "Section 3", "Section 4"] {
            #expect(key(of: text, in: host) != nil, "\(text)")
        }
        // The footer's id is a String, not an Int.
        #expect(key(of: "Footer", in: host) == nil)
        #expect(host.warnings.isEmpty)
    }

    @Test func theAnchorIsOnTheScrollView() throws {
        let host = try host(anchor: .center)
        #expect(
            scroller(host)?.attributes["data-spar-scroll-position"]?.description == "0.5 0.5")
        let past = try self.host(anchor: UnitPoint(x: 2, y: -1))
        #expect(
            scroller(past)?.attributes["data-spar-scroll-position"]?.description == "1.0 0.0")
    }

    @Test func aReportUpdatesTheBindingWithNoScrollSentBack() throws {
        let host = try host()
        try report("Section 3", to: host)
        #expect(host.find(text: "At 3") != nil)
        #expect(host.tree.scrollRequests.isEmpty)
        try report("Section 4", to: host)
        #expect(host.find(text: "At 4") != nil)
        #expect(host.tree.scrollRequests.isEmpty)
    }

    @Test func aReportOfNoTargetClearsTheBinding() throws {
        let host = try host()
        try report("Section 3", to: host)
        try report(nil, to: host)
        #expect(host.find(text: "At nothing") != nil)
        #expect(host.tree.scrollRequests.isEmpty)
    }

    @Test func settingTheBindingScrollsToItsTarget() throws {
        let host = try host()
        try host.click(host.find(text: "Go to 3"))
        let requests = host.tree.scrollRequests
        #expect(requests.count == 1)
        #expect(requests.first?.node == host.find(text: "Section 3")?.id)
        #expect(requests.first?.alignment == "start")
        #expect(host.warnings.isEmpty)
    }

    @Test func aValueTheBindingStartsWithScrollsToItAfterMounting() throws {
        let host = try host(position: 2)
        #expect(
            host.tree.scrollRequests.map(\.node)
                == [host.find(text: "Section 2")?.id].compactMap { $0 })
    }

    @Test func theAnchorChoosesTheAlignment() throws {
        let cases: [(UnitPoint?, String)] = [
            (nil, "start"), (.top, "start"), (.center, "center"), (.bottom, "end"),
        ]
        for (anchor, name) in cases {
            let host = try host(anchor: anchor)
            try host.click(host.find(text: "Go to 3"))
            #expect(
                host.tree.scrollRequests.first?.alignment == name, "\(String(describing: anchor))")
        }
    }

    @Test func aHorizontalScrollViewUsesTheHorizontalFraction() throws {
        // Leading is 0 across and 0.5 down, so a horizontal view goes to the start.
        let horizontal = try host(anchor: .leading, axes: .horizontal)
        try horizontal.click(horizontal.find(text: "Go to 3"))
        #expect(horizontal.tree.scrollRequests.first?.alignment == "start")
        let vertical = try host(anchor: .leading)
        try vertical.click(vertical.find(text: "Go to 3"))
        #expect(vertical.tree.scrollRequests.first?.alignment == "center")
    }

    @Test func scrollingToWhatThePageReportedIsNotRepeated() throws {
        let host = try host()
        try report("Section 3", to: host)
        // The app sets what the page already reported.
        try host.click(host.find(text: "Go to 3"))
        #expect(host.tree.scrollRequests.isEmpty)
    }

    @Test func settingTheBindingAfterAReportScrollsOnlyOnce() throws {
        let host = try host()
        try report("Section 4", to: host)
        try host.click(host.find(text: "Go to 3"))
        #expect(host.tree.scrollRequests.count == 1)
        try host.click(host.find(text: "Go to 3"))
        #expect(host.tree.scrollRequests.count == 1)
    }

    @Test func aValueTheSetTargetCannotReachGivesWayToWhatThePageReports() throws {
        let host = try host()
        // Section 3 is near the end, so the page stops short of putting it at the top and
        // reports the target that is there; the binding takes that, and nothing scrolls again.
        try host.click(host.find(text: "Go to 3"))
        #expect(host.tree.scrollRequests.count == 1)
        #expect(host.find(text: "At 3") != nil)
        try report("Section 2", to: host)
        #expect(host.find(text: "At 2") != nil)
        #expect(host.find(text: "At 3") == nil)
        #expect(host.tree.scrollRequests.count == 1)
        #expect(host.warnings.isEmpty)
    }

    @Test func clearingTheBindingScrollsNowhere() throws {
        let host = try host()
        try report("Section 3", to: host)
        try host.click(host.find(text: "Clear"))
        #expect(host.tree.scrollRequests.isEmpty)
        #expect(host.warnings.isEmpty)
    }

    @Test func anIdThatIsNoTargetWarnsOnceAndScrollsNothing() throws {
        let host = try host()
        try host.click(host.find(text: "Go to 99"))
        #expect(host.tree.scrollRequests.isEmpty)
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("99") == true)
    }

    @Test func aWrongTypedIdIsNotATargetAndAReportOfItsKeyIsIgnored() throws {
        let host = try host()
        let footer = try #require(host.find(text: "Footer"))
        #expect(footer.attributes["data-spar-scroll-target"] == nil)
        // Keys the page was never given mean nothing.
        try host.send(EventPayload(kind: "spar-scrollposition", value: "17"), to: scroller(host))
        #expect(host.find(text: "At nothing") != nil)
        #expect(host.tree.scrollRequests.isEmpty)
    }

    @Test func aRemovedTargetStopsBeingOneAndTheNextReportMovesTheValue() throws {
        let host = try host()
        try report("Section 2", to: host)
        try host.click(host.find(text: "Drop 2"))
        #expect(host.find(text: "Section 2") == nil)
        // The binding is left as the page last said until it says more, and nothing scrolls.
        #expect(host.find(text: "At 2") != nil)
        #expect(host.tree.scrollRequests.isEmpty)
        try report("Section 1", to: host)
        #expect(host.find(text: "At 1") != nil)
        try report(nil, to: host)
        #expect(host.find(text: "At nothing") != nil)
        #expect(host.tree.scrollRequests.isEmpty)
        #expect(host.warnings.isEmpty)
    }

    @Test func aTargetAddedInTheSameFrameAsTheValueIsScrolledTo() throws {
        struct Growing: View {
            @State var position: Int?
            @State var count = 2
            var body: some View {
                VStack {
                    Button("Add and go") {
                        count = 3
                        position = 3
                    }
                    ScrollView {
                        ForEach(Array(1...count), id: \.self) { Text("Row \($0)") }
                    }
                    .scrollPosition(id: $position)
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Growing())
        try host.click(host.find(text: "Add and go"))
        #expect(
            host.tree.scrollRequests.map(\.node) == [host.find(text: "Row 3")?.id].compactMap { $0 }
        )
        #expect(host.warnings.isEmpty)
    }

    @Test func aNestedScrollViewsTargetsAreLeftOut() throws {
        struct Nested: View {
            @State var position: Int?
            var body: some View {
                VStack {
                    Button("Go to 2") { position = 2 }
                    Button("Go to 1") { position = 1 }
                    ScrollView {
                        Text("Outer one").id(1)
                        ScrollView {
                            Text("Inner two").id(2)
                        }
                        .id(3)
                    }
                    .scrollPosition(id: $position)
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Nested())
        let outer = try #require(host.find(text: "Outer one"))
        let inner = try #require(host.find(text: "Inner two"))
        #expect(outer.attributes["data-spar-scroll-target"] != nil)
        #expect(inner.attributes["data-spar-scroll-target"] == nil)
        // The nested scroll view is itself a view of the outer one, so it is a target.
        let nested = host.findAll { $0.attributes["data-spar-scroll-target"] != nil }
        #expect(nested.count == 2)
        try host.click(host.find(text: "Go to 2"))
        #expect(host.tree.scrollRequests.isEmpty)
        #expect(host.warnings.count == 1)
        try host.click(host.find(text: "Go to 1"))
        #expect(host.tree.scrollRequests.map(\.node) == [outer.id])
    }

    @Test func aNestedScrollViewWithItsOwnPositionHasItsOwnTargets() throws {
        struct Both: View {
            @State var outer: Int?
            @State var inner: String?
            var body: some View {
                ScrollView {
                    Text("Outer").id(1)
                    ScrollView {
                        Text("Inner").id("a")
                        Text("Skipped").id(7)
                    }
                    .scrollPosition(id: $inner)
                }
                .scrollPosition(id: $outer)
            }
        }
        let host = HeadlessHost()
        try host.mount(Both())
        #expect(host.find(text: "Outer")?.attributes["data-spar-scroll-target"] != nil)
        #expect(host.find(text: "Inner")?.attributes["data-spar-scroll-target"] != nil)
        #expect(host.find(text: "Skipped")?.attributes["data-spar-scroll-target"] == nil)
        #expect(host.findAll { $0.attributes["data-spar-scroll-position"] != nil }.count == 2)
    }

    @Test func aTargetIsFoundWhetherItsIdIsAModifierOrAForEachId() throws {
        struct Mixed: View {
            @State var position: String?
            var body: some View {
                VStack {
                    Button("Go to b") { position = "b" }
                    ScrollView {
                        Text("A").id("a")
                        ForEach(["b", "c"], id: \.self) { Text($0.uppercased()) }
                    }
                    .scrollPosition(id: $position)
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Mixed())
        for name in ["A", "B", "C"] {
            #expect(host.find(text: name)?.attributes["data-spar-scroll-target"] != nil, "\(name)")
        }
        try host.click(host.find(text: "Go to b"))
        #expect(
            host.tree.scrollRequests.map(\.node) == [host.find(text: "B")?.id].compactMap { $0 })
    }

    @Test func aTargetOutsideTheScrollViewIsNotMarked() throws {
        struct Outside: View {
            @State var position: Int?
            var body: some View {
                VStack {
                    Text("Outside").id(1)
                    ScrollView { Text("Inside").id(2) }.scrollPosition(id: $position)
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Outside())
        #expect(host.find(text: "Outside")?.attributes["data-spar-scroll-target"] == nil)
        #expect(host.find(text: "Inside")?.attributes["data-spar-scroll-target"] != nil)
    }
}
