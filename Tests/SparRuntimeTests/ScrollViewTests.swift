import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Suite struct ScrollViewTests {
    private func parent(of node: HeadlessNode?, in host: HeadlessHost) -> HeadlessNode? {
        node.flatMap { host.tree.nodes[$0.parent] }
    }

    @Test func aVerticalScrollViewIsABoxAroundAContentElement() throws {
        let host = HeadlessHost()
        try host.mount(ScrollView { Text("Row") })
        let scroll = try #require(host.find(kind: "div"))
        #expect(scroll.classes.first == "spar-scroll")
        #expect(scroll.classes.contains("spar-scroll-y"))
        #expect(!scroll.classes.contains("spar-scroll-x"))
        #expect(scroll.attributes["tabindex"]?.description == "0")
        let content = try #require(parent(of: host.find(text: "Row"), in: host))
        #expect(content.classes.first == "spar-scroll-content")
        #expect(host.warnings.isEmpty)
    }

    @Test func eachAxisSetHasItsClasses() throws {
        let cases: [(Axis.Set, [String], [String])] = [
            (.vertical, ["spar-scroll-y"], ["spar-scroll-x"]),
            (.horizontal, ["spar-scroll-x"], ["spar-scroll-y"]),
            ([.horizontal, .vertical], ["spar-scroll-x", "spar-scroll-y"], []),
        ]
        for (axes, present, absent) in cases {
            let host = HeadlessHost()
            try host.mount(ScrollView(axes) { Text("Row") })
            let scroll = try #require(host.find(kind: "div"))
            for name in present { #expect(scroll.classes.contains(name), "\(axes) has \(name)") }
            for name in absent { #expect(!scroll.classes.contains(name), "\(axes) lacks \(name)") }
        }
    }

    @Test func anEmptyAxisSetScrollsVerticallyWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(ScrollView([]) { Text("Row") })
        #expect(host.find(kind: "div")?.classes.contains("spar-scroll-y") == true)
        #expect(host.warnings.count == 1)
    }

    @Test func aVerticalScrollViewIsFlexibleAlongItsAxisOnly() throws {
        let host = HeadlessHost()
        try host.mount(ScrollView { Text("Row") })
        let scroll = try #require(host.find(kind: "div"))
        #expect(scroll.classes.contains("spar-fill-v"))
        #expect(!scroll.classes.contains("spar-fill-h"))
    }

    @Test func aHorizontalScrollViewIsFlexibleAlongItsAxisOnly() throws {
        let host = HeadlessHost()
        try host.mount(ScrollView(.horizontal) { Text("Row") })
        let scroll = try #require(host.find(kind: "div"))
        #expect(scroll.classes.contains("spar-fill-h"))
        #expect(!scroll.classes.contains("spar-fill-v"))
    }

    @Test func aScrollViewInBothAxesIsFlexibleInBoth() throws {
        let host = HeadlessHost()
        try host.mount(ScrollView([.horizontal, .vertical]) { Text("Row") })
        let scroll = try #require(host.find(kind: "div"))
        #expect(scroll.classes.contains("spar-fill-h"))
        #expect(scroll.classes.contains("spar-fill-v"))
    }

    @Test func flexibilityAcrossTheAxisComesFromTheContent() throws {
        let host = HeadlessHost()
        try host.mount(
            ScrollView {
                Text("Wide").frame(maxWidth: .infinity)
            })
        let scroll = try #require(host.find(kind: "div"))
        #expect(scroll.classes.contains("spar-fill-h"))
        #expect(scroll.classes.contains("spar-fill-v"))
    }

    @Test func flexibilityAlongTheAxisDoesNotComeOutOfTheContent() throws {
        let host = HeadlessHost()
        try host.mount(
            ScrollView {
                Spacer()
                Text("Row").frame(maxHeight: .infinity)
            })
        let frame = parent(of: host.find(text: "Row"), in: host)
        let content = try #require(parent(of: frame, in: host))
        #expect(content.classes.first == "spar-scroll-content")
        // The content's own element is not flexible along the scroll axis, whatever is inside.
        #expect(!content.classes.contains("spar-fill-v"))
    }

    /// A row in a vertical scroll view whose second column holds a scroll view on both axes, in a
    /// frame that may give it a height.
    private struct UnboundedRow: View {
        var height: Double?

        var body: some View {
            ScrollView {
                HStack(alignment: .top) {
                    Text("Sidebar")
                    VStack {
                        ScrollView([.horizontal, .vertical]) { Text("Cell") }
                        Text("Card")
                    }
                    .padding()
                    .frame(height: height)
                }
            }
        }
    }

    @Test func nothingInAScrollViewsContentIsFlexibleAlongItsAxis() throws {
        let host = HeadlessHost()
        try host.mount(UnboundedRow())
        let flexible = host.findAll { $0.classes.contains("spar-fill-v") }
        // Only the outer scroll view, which its parent bounds, fills vertically.
        #expect(flexible.count == 1)
        #expect(flexible.first?.classes.contains("spar-scroll-y") == true)
        #expect(host.findAll { $0.classes.contains("spar-shrink-v") }.count == 1)
        // Across the axis nothing changes: the inner scroll view still fills its column's width.
        let inner = try #require(host.findAll { $0.classes.contains("spar-scroll-x") }.first)
        #expect(inner.classes.contains("spar-fill-h"))
    }

    @Test func aFrameWithAHeightBoundsTheAxisAgain() throws {
        let host = HeadlessHost()
        try host.mount(UnboundedRow(height: 300))
        let inner = try #require(host.findAll { $0.classes.contains("spar-scroll-x") }.first)
        #expect(inner.classes.contains("spar-fill-v"))
        #expect(inner.classes.contains("spar-shrink-v"))
        let column = try #require(host.findAll { $0.classes.contains("spar-vstack") }.first)
        #expect(column.classes.contains("spar-fill-v"))
        // The frame itself sits on the unbounded axis, and fixes its height anyway.
        let frame = try #require(host.findAll { $0.classes.contains("spar-frame") }.first)
        #expect(!frame.classes.contains("spar-fill-v"))
    }

    @Test func aFrameThatStartsOrStopsBoundingUpdatesTheClassesInside() throws {
        let host = HeadlessHost()
        try host.mount(UnboundedRow())
        let inner = { host.findAll { $0.classes.contains("spar-scroll-x") }.first?.classes ?? [] }
        #expect(!inner().contains("spar-fill-v"))
        try host.update(UnboundedRow(height: 300))
        #expect(inner().contains("spar-fill-v"))
        try host.update(UnboundedRow())
        #expect(!inner().contains("spar-fill-v"))
    }

    @Test func aFiniteMaximumBoundsTheAxisAndAMinimumDoesNot() throws {
        let capped = HeadlessHost()
        try capped.mount(
            ScrollView {
                ScrollView([.horizontal, .vertical]) { Text("Cell") }.frame(maxHeight: 300)
            })
        let cappedInner = capped.findAll { $0.classes.contains("spar-scroll-x") }.first
        #expect(cappedInner?.classes.contains("spar-fill-v") == true)
        let tall = HeadlessHost()
        try tall.mount(
            ScrollView {
                ScrollView([.horizontal, .vertical]) { Text("Cell") }.frame(minHeight: 300)
            })
        let tallInner = tall.findAll { $0.classes.contains("spar-scroll-x") }.first
        #expect(tallInner?.classes.contains("spar-fill-v") == false)
    }

    @Test func aHorizontalScrollViewsContentIsNotFlexibleAcross() throws {
        let host = HeadlessHost()
        try host.mount(
            ScrollView(.horizontal) {
                VStack {
                    Text("Wide").frame(maxWidth: .infinity)
                    Text("Wider still")
                }
            })
        let flexible = host.findAll { $0.classes.contains("spar-fill-h") }
        #expect(flexible.count == 1)
        #expect(flexible.first?.classes.contains("spar-scroll-x") == true)
    }

    @Test func aScrollViewMakesItsStackFlexibleAlongTheStack() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("Title")
                ScrollView { Text("Row") }
            })
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.classes.contains("spar-fill-v"))
    }

    @Test func aLabelMakesItARegion() throws {
        let host = HeadlessHost()
        try host.mount(ScrollView { Text("Row") }.accessibilityLabel("Log"))
        let scroll = try #require(host.find(kind: "div"))
        #expect(scroll.attributes["role"]?.description == "region")
        #expect(scroll.attributes["aria-label"]?.description == "Log")
    }

    @Test func rowsAddedToTheContentDoNotRecreateTheScroller() throws {
        let host = HeadlessHost()
        try host.mount(ScrollView { ForEach(0..<3, id: \.self) { Text("Row \($0)") } })
        try host.update(ScrollView { ForEach(0..<6, id: \.self) { Text("Row \($0)") } })
        #expect(host.lastOps.allSatisfy { !$0.hasPrefix("remove") })
        #expect(host.lastOps.filter { $0.hasPrefix("create") }.count == 6)
    }
}
