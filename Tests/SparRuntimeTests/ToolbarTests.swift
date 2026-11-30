import Observation
import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Observable
private final class Counter {
    var count = 0
    var showsExtra = false
}

private struct Page: View {
    let counter: Counter

    var body: some View {
        Text("content")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Primary") { counter.count += 1 }
                }
                ToolbarItem(placement: .secondaryAction) { Button("Secondary") {} }
                ToolbarItem(placement: .principal) { Text("Title") }
                ToolbarItem(placement: .navigation) { Button("Back") {} }
                Button("Plain") {}
                Text("count \(counter.count)")
                if counter.showsExtra {
                    ToolbarItem(placement: .navigation) { Button("Extra") {} }
                }
            }
    }
}

private struct TrailingOnly: View {
    var body: some View {
        Text("content").toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("One") {}
                Button("Two") {}
            }
        }
    }
}

private struct Detail: View {
    var body: some View {
        VStack {
            Text("detail").toolbar { ToolbarItem { Button("Detail action") {} } }
        }
    }
}

private struct Stack: View {
    @State private var path = [1]

    var body: some View {
        NavigationStack(path: $path) {
            Text("root").toolbar { Button("Root action") {} }
        } destination: { _ in
            Detail()
        }
    }
}

@MainActor
@Suite struct ToolbarTests {
    private func bar(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.find(role: "toolbar"))
    }

    private func cluster(_ host: HeadlessHost, _ name: String) -> HeadlessNode? {
        host.findAll { $0.classes.contains("spar-toolbar-\(name)") }.first
    }

    private func texts(_ host: HeadlessHost, in node: HeadlessNode?) -> [String] {
        guard let node else { return [] }
        return node.children.compactMap { host.tree.nodes[$0] }.map { host.text(of: $0) }
    }

    @Test func theBarIsAToolbarAboveTheContentInAStack() throws {
        let host = HeadlessHost()
        try host.mount(Page(counter: Counter()))
        let bar = try bar(host)
        #expect(bar.kind == "div")
        #expect(bar.classes.contains("spar-toolbar"))
        #expect(bar.attributes["aria-orientation"] == .string("horizontal"))
        let frame = try #require(host.tree.nodes[bar.parent])
        #expect(frame.classes.contains("spar-toolbar-frame"))
        #expect(frame.classes.contains("spar-vstack"))
        #expect(frame.styles["gap"] == .string("0px"))
        let children = frame.children.compactMap { host.tree.nodes[$0] }
        #expect(children.first?.id == bar.id, "the bar is first")
        #expect(host.text(of: try #require(children.last)) == "content")
    }

    @Test func itemsGoToTheirClustersInDeclarationOrder() throws {
        let host = HeadlessHost()
        try host.mount(Page(counter: Counter()))
        let bar = try bar(host)
        #expect(
            bar.children.compactMap { host.tree.nodes[$0] }.map { node in
                node.classes.first { $0.hasPrefix("spar-toolbar-") }
            } == ["spar-toolbar-leading", "spar-toolbar-center", "spar-toolbar-trailing"])
        #expect(texts(host, in: cluster(host, "leading")) == ["Back"])
        #expect(texts(host, in: cluster(host, "center")) == ["Title"])
        #expect(
            texts(host, in: cluster(host, "trailing"))
                == ["Secondary", "Primary", "Plain", "count 0"],
            "secondary first, then primary and automatic in the order written")
    }

    @Test func aPlainViewIsAnAutomaticItemAndAGroupIsItsContent() throws {
        let host = HeadlessHost()
        try host.mount(TrailingOnly())
        #expect(texts(host, in: cluster(host, "trailing")) == ["One", "Two"])
    }

    @Test func anEmptyClusterIsNotEmitted() throws {
        let host = HeadlessHost()
        try host.mount(TrailingOnly())
        let bar = try bar(host)
        #expect(bar.children.count == 1)
        #expect(cluster(host, "leading") == nil)
        #expect(cluster(host, "center") == nil)
    }

    @Test func theFirstPrincipalItemNamesTheBar() throws {
        let host = HeadlessHost()
        try host.mount(Page(counter: Counter()))
        #expect(try bar(host).attributes["aria-label"] == .string("Title"))
        let unnamed = HeadlessHost()
        try unnamed.mount(TrailingOnly())
        #expect(try bar(unnamed).attributes["aria-label"] == nil)
    }

    @Test func buttonsInTheBarAreBorderlessUnlessAnItemSaysOtherwise() throws {
        let host = HeadlessHost()
        try host.mount(Page(counter: Counter()))
        for name in ["leading", "center", "trailing"] {
            #expect(
                try #require(cluster(host, name)).classes.contains("spar-button-style-borderless"))
        }
        #expect(try bar(host).classes.contains("spar-button-style-borderless") == false)
    }

    @Test func stateReadByAnItemUpdatesTheBar() async throws {
        let counter = Counter()
        let host = HeadlessHost()
        try host.mount(Page(counter: counter))
        try host.click(host.findAll { host.text(of: $0) == "Primary" && $0.kind == "button" }.first)
        try await host.settle()
        #expect(counter.count == 1, "an item's action reaches Swift")
        #expect(texts(host, in: cluster(host, "trailing")).last == "count 1")
    }

    @Test func anItemThatAppearsKeepsTheOthersMounted() async throws {
        let counter = Counter()
        let host = HeadlessHost()
        try host.mount(Page(counter: counter))
        let before = try #require(
            host.findAll { $0.kind == "button" && host.text(of: $0) == "Plain" }.first)
        counter.showsExtra = true
        try await host.settle()
        #expect(texts(host, in: cluster(host, "leading")) == ["Back", "Extra"])
        let after = try #require(
            host.findAll { $0.kind == "button" && host.text(of: $0) == "Plain" }.first)
        #expect(after.id == before.id, "a later item is the same element")
    }

    @Test func aToolbarOnAHiddenScreenIsHiddenWithIt() throws {
        let host = HeadlessHost()
        try host.mount(Stack())
        let bars = host.findAll { $0.attributes["role"] == .string("toolbar") }
        #expect(bars.count == 2)
        func isHidden(_ node: HeadlessNode) -> Bool {
            var current: HeadlessNode? = node
            while let at = current {
                if at.classes.contains("spar-screen-hidden") { return true }
                current = host.tree.nodes[at.parent]
            }
            return false
        }
        let hidden = bars.filter(isHidden)
        #expect(hidden.count == 1)
        #expect(host.text(of: try #require(hidden.first)) == "Root action")
    }
}
