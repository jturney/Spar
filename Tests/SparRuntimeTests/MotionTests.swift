import Observation
import SparCore
import SparHeadless
import Testing

/// The button labelled `text`: the element a `Button` mounts, outside its label.
@MainActor
private func button(_ host: HeadlessHost, _ text: String) -> HeadlessNode? {
    host.findAll { $0.kind == "button" && host.text(of: $0) == text }.first
}

@MainActor
@Suite struct MotionTests {
    struct Counter: View {
        let journal: Journal
        @State private var count = 0

        var body: some View {
            Button("count \(count)") { count += 1 }
                .onDisappear { journal.note("counter gone") }
        }
    }

    struct Toggled: View {
        let journal: Journal
        @State private var shows = true

        var body: some View {
            VStack {
                Button("toggle") { withAnimation { shows.toggle() } }
                if shows {
                    Counter(journal: journal)
                }
            }
        }
    }

    @Test func aLeavingViewStaysUntilThePageSaysItLeftThenIsFreed() throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Toggled(journal: journal))
        let counter = try #require(button(host, "count 0"))
        try host.click(host.find(text: "toggle"))

        #expect(host.lastOps.contains("leave \(counter.id.rawValue)"))
        #expect(host.lastOps.contains { $0.hasPrefix("animate ") && $0 != "animate end" })
        #expect(!host.lastOps.contains { $0.hasPrefix("remove") })
        #expect(host.tree.nodes[counter.id]?.isLeaving == true)
        #expect(journal.entries.isEmpty, "it hasn't disappeared while it leaves")

        try host.finishLeaving()
        #expect(host.lastOps == ["remove \(counter.id.rawValue)"])
        #expect(host.tree.nodes[counter.id] == nil)
        #expect(journal.entries == ["counter gone"])
    }

    @Test func aViewComingBackWhileItLeavesIsReusedWithItsState() throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Toggled(journal: journal))
        try host.click(host.find(text: "count 0"))
        try host.click(host.find(text: "count 1"))
        let counter = try #require(button(host, "count 2"))

        try host.click(host.find(text: "toggle"))
        try host.click(host.find(text: "toggle"))
        #expect(host.lastOps.contains { $0.hasPrefix("insert \(counter.id.rawValue) into") })
        #expect(!host.lastOps.contains { $0.hasPrefix("create") })
        #expect(host.tree.nodes[counter.id]?.isLeaving == false)
        #expect(button(host, "count 2")?.id == counter.id, "its state survived")

        // The page's report for the exit it cancelled changes nothing.
        try host.finishLeaving()
        #expect(host.tree.nodes[counter.id] != nil)
        try host.click(host.find(text: "count 2"))
        #expect(host.find(text: "count 3") != nil, "it follows its state again")
        #expect(journal.entries.isEmpty)
    }

    @Test func aRemovalWithoutAnimationIsImmediate() throws {
        struct Plain: View {
            @State private var shows = true
            var body: some View {
                VStack {
                    Button("toggle") { shows.toggle() }
                    if shows { Text("here") }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Plain())
        let text = try #require(host.find(text: "here"))
        try host.click(host.find(text: "toggle"))
        #expect(host.lastOps.contains("remove \(text.id.rawValue)"))
        #expect(!host.lastOps.contains { $0.hasPrefix("animate") || $0.hasPrefix("leave") })
    }

    @Observable @MainActor
    final class Flags {
        var first = true
        var second = true
    }

    struct FirstFlag: View {
        let flags: Flags
        var body: some View {
            VStack { if flags.first { Text("first") } }
        }
    }

    struct SecondFlag: View {
        let flags: Flags
        var body: some View {
            VStack { if flags.second { Text("second") } }
        }
    }

    @Test func onlyTheWritesInsideWithAnimationAnimate() async throws {
        let flags = Flags()
        struct Both: View {
            let flags: Flags
            var body: some View {
                VStack {
                    Button("both") {
                        flags.first = false
                        withAnimation(.snappy) { flags.second = false }
                    }
                    FirstFlag(flags: flags)
                    SecondFlag(flags: flags)
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Both(flags: flags))
        let first = try #require(host.find(text: "first"))
        let second = try #require(host.find(text: "second"))
        try host.click(host.find(text: "both"))
        try await host.settle()
        let ops = host.frames.flatMap { host.tree.describe($0) }
        #expect(ops.contains("remove \(first.id.rawValue)"))
        #expect(ops.contains("leave \(second.id.rawValue)"))
        #expect(ops.contains { $0.hasSuffix(" 0.5 0.15") })
    }

    struct Numbers: View {
        @State private var count = 2
        @State private var label = "a"

        var body: some View {
            VStack {
                Button("add") { count += 1 }
                Button("rename") { label += "a" }
                Text(label)
                ForEach(0..<count, id: \.self) { Text("row \($0)") }
            }
            .animation(.bouncy, value: count)
        }
    }

    @Test func animationAnimatesOnlyWhenItsValueChanges() throws {
        let host = HeadlessHost()
        try host.mount(Numbers())
        #expect(!host.lastOps.contains { $0.hasPrefix("animate") }, "mounting isn't a change")

        try host.click(host.find(text: "rename"))
        #expect(!host.lastOps.contains { $0.hasPrefix("animate") })

        try host.click(host.find(text: "add"))
        #expect(host.lastOps.first == "animate 1 0.5 0.3")
        #expect(!host.lastOps.contains("animate end"), "the frame's end ends the segment")
        let row = try #require(host.find(text: "row 2"))
        #expect(host.tree.animatedChanges.contains { $0.op == "insert" && $0.node == row.id })
    }

    struct Items: View {
        @State private var items = ["a", "b", "c"]

        var body: some View {
            VStack {
                Button("drop b") { withAnimation { items.removeAll { $0 == "b" } } }
                Button("restore b") { withAnimation { items.insert("b", at: 1) } }
                ForEach(items, id: \.self) { Row(name: $0) }
            }
        }
    }

    struct Row: View {
        let name: String
        @State private var taps = 0
        var body: some View {
            Button("\(name) \(taps)") { taps += 1 }
        }
    }

    @Test func aForEachItemComesBackToItsPlaceWithItsState() throws {
        let host = HeadlessHost()
        try host.mount(Items())
        try host.click(host.find(text: "b 0"))
        let b = try #require(button(host, "b 1"))
        let c = try #require(button(host, "c 0"))

        try host.click(host.find(text: "drop b"))
        #expect(host.lastOps.contains("leave \(b.id.rawValue)"))
        try host.click(host.find(text: "restore b"))
        #expect(host.lastOps.contains { $0.hasPrefix("insert \(b.id.rawValue) into") })
        #expect(host.tree.nodes[b.id]?.isLeaving == false)
        let parent = try #require(host.tree.nodes[b.id]?.parent)
        let children = host.tree.nodes[parent]?.children ?? []
        #expect(children.firstIndex(of: b.id).map { children[$0 + 1] } == c.id)
        #expect(host.find(text: "b 1") != nil)
    }

    @Test func aLeavingViewWhoseContainerGoesIsFreedWithIt() throws {
        let journal = Journal()
        struct Outer: View {
            let journal: Journal
            @State private var showsAll = true
            var body: some View {
                VStack {
                    Button("all") { showsAll = false }
                    if showsAll { Toggled(journal: journal) }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Outer(journal: journal))
        try host.click(host.find(text: "toggle"))
        #expect(host.tree.leaving.count == 1)
        try host.click(host.find(text: "all"))
        #expect(host.tree.leaving.isEmpty)
        #expect(journal.entries == ["counter gone"])
        try host.finishLeaving()
        #expect(host.warnings.isEmpty)
    }

    @Test func aTransitionIsAnAttributeOfTheFirstElementDown() throws {
        struct Moving: View {
            var body: some View {
                VStack {
                    Text("in").transition(.move(edge: .top).combined(with: .opacity))
                    Text("both").transition(.asymmetric(insertion: .scale, removal: .opacity))
                    Text("slide").transition(.slide)
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Moving())
        func transition(_ text: String) -> String? {
            host.find(text: text).flatMap { $0.attributes["data-spar-transition"]?.description }
        }
        #expect(transition("in") == "move-top opacity")
        #expect(transition("both") == "in:scale out:opacity")
        #expect(transition("slide") == "in:move-leading out:move-trailing")
        #expect(host.find(kind: "div")?.attributes["data-spar-transition"] == nil)
    }

    @Test func aWithAnimationThatChangesNothingSendsNoAnimation() throws {
        struct Still: View {
            @State private var value = 0
            var body: some View {
                Button("same") { withAnimation { value = 0 } }
            }
        }
        let host = HeadlessHost()
        try host.mount(Still())
        let before = host.frames.count
        try host.click(host.find(text: "same"))
        #expect(host.frames.count == before)
    }
}
