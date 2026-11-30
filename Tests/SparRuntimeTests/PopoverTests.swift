import SparCore
import SparHeadless
import SparProtocol
import Testing

private struct Counter: View {
    let name: String
    @State private var count = 0

    var body: some View {
        VStack {
            Text("\(name) \(count)")
            Button("Count") { count += 1 }
        }
    }
}

private struct PopoverHost: View {
    var showsArrow = true
    var edge: Edge = .bottom
    @State private var isPresented = false

    var body: some View {
        VStack {
            Button("Filters") { isPresented = true }
                .popover(isPresented: $isPresented, edge: edge, showsArrow: showsArrow) {
                    VStack {
                        Counter(name: "inside")
                        Button("Done") { isPresented = false }
                    }
                }
            Button("Other") {}
        }
    }
}

private struct Record: Identifiable, Hashable {
    let id: Int
}

private struct ItemHost: View {
    @State private var record: Record?

    var body: some View {
        Button("Open") { record = Record(id: 1) }
            .popover(item: $record) { record in
                VStack {
                    Counter(name: "record \(record.id)")
                    Button("Next") { self.record = Record(id: record.id + 1) }
                }
            }
    }
}

private struct DismissHost: View {
    @State private var isPresented = false

    var body: some View {
        Button("Open") { isPresented = true }
            .popover(isPresented: $isPresented) { PopoverBody() }
    }
}

private struct PopoverBody: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button("Close") { dismiss() }
    }
}

private struct Pair: View {
    var body: some View {
        Text("One")
        Text("Two")
    }
}

private struct SeveralHost: View {
    @State private var isPresented = false

    var body: some View {
        Pair()
            .popover(isPresented: $isPresented) { Text("Hi") }
    }
}

@MainActor
@Suite struct PopoverTests {
    private func click(_ host: HeadlessHost, _ label: String) throws {
        try host.click(host.find(text: label))
        try host.flushUpdates()
    }

    private func popover(_ host: HeadlessHost) -> HeadlessNode? {
        host.findAll { $0.classes.contains("spar-popover") }.first
    }

    private func focusedText(_ host: HeadlessHost) -> String? {
        host.tree.focused.flatMap { host.tree.nodes[$0] }.map { host.text(of: $0) }
    }

    @Test func aPopoverIsMountedOnlyWhilePresentedRightAfterItsAnchor() throws {
        let host = HeadlessHost()
        try host.mount(PopoverHost())
        #expect(popover(host) == nil, "a closed popover isn't in the page")

        try click(host, "Filters")
        let popover = try #require(popover(host))
        #expect(popover.kind == "div")
        #expect(popover.attributes["popover"] == .string("auto"))
        #expect(popover.attributes["role"] == .string("dialog"))
        #expect(popover.attributes["aria-modal"] == nil, "a popover is not modal")
        #expect(popover.attributes["tabindex"] == .string("-1"))
        #expect(popover.attributes["data-spar-edge"] == .string("bottom"))
        let wrapper = try #require(host.tree.nodes[popover.parent])
        #expect(wrapper.classes.contains("spar-popover-anchor"))
        let siblings = wrapper.children.compactMap { host.tree.nodes[$0] }
        #expect(siblings.count == 2, "the anchor, then the popover")
        #expect(host.text(of: siblings[0]) == "Filters")
        #expect(siblings[1].id == popover.id, "the popover is the anchor's next sibling")
        let arrow = try #require(host.findAll { $0.classes.contains("spar-popover-arrow") }.first)
        #expect(arrow.attributes["aria-hidden"] == .string("true"))
        #expect(arrow.parent == popover.id)

        try click(host, "Done")
        #expect(self.popover(host) == nil)
    }

    @Test func theEdgeAndTheArrowFollowTheModifier() throws {
        let host = HeadlessHost()
        try host.mount(PopoverHost(showsArrow: false, edge: .trailing))
        try click(host, "Filters")
        let popover = try #require(popover(host))
        #expect(popover.attributes["data-spar-edge"] == .string("trailing"))
        #expect(host.findAll { $0.classes.contains("spar-popover-arrow") }.isEmpty)
    }

    @Test func showPopoverComesAfterTheFramesInsertsAndTheContentTakesTheFocus() throws {
        let host = HeadlessHost()
        try host.mount(PopoverHost())
        try click(host, "Filters")
        let ops = host.lastOps
        let show = try #require(ops.firstIndex { $0.hasSuffix(#""showPopover""#) })
        let lastInsert = try #require(ops.lastIndex { $0.hasPrefix("insert") })
        #expect(lastInsert < show, "the popover opens after every insert")
        #expect(focusedText(host) == "Count", "the focus moves into the popover")
    }

    @Test func aPopoversStateLastsOnePresentation() throws {
        let host = HeadlessHost()
        try host.mount(PopoverHost())
        try click(host, "Filters")
        try click(host, "Count")
        #expect(host.find(text: "inside 1") != nil)
        try click(host, "Done")
        try click(host, "Filters")
        #expect(host.find(text: "inside 0") != nil)
    }

    @Test func closingHidesThePopoverBeforeRemovingItAndGivesTheFocusBack() throws {
        let host = HeadlessHost()
        try host.mount(PopoverHost())
        try click(host, "Filters")
        try click(host, "Done")
        let ops = host.lastOps
        let hide = try #require(ops.firstIndex { $0.hasSuffix(#""hidePopover""#) })
        let remove = try #require(ops.firstIndex { $0.hasPrefix("remove") })
        #expect(hide < remove)
        #expect(focusedText(host) == "Filters", "the anchor gets the focus back")
    }

    @Test func dismissFromInsideClosesIt() throws {
        let host = HeadlessHost()
        try host.mount(DismissHost())
        try click(host, "Open")
        #expect(popover(host) != nil)
        try click(host, "Close")
        #expect(popover(host) == nil)
    }

    @Test func aLightDismissSetsTheBindingToFalseAndUnmountsIt() throws {
        let host = HeadlessHost()
        try host.mount(PopoverHost())
        try click(host, "Filters")
        #expect(host.topPopover != nil)
        #expect(try host.dismissPopover())
        try host.flushUpdates()
        #expect(host.topPopover == nil)
        #expect(popover(host) == nil, "the binding is false, so the popover is unmounted")
        #expect(focusedText(host) == "Filters", "the page gives the focus back")
        try click(host, "Filters")
        #expect(popover(host) != nil, "it opens again")
    }

    @Test func theItemFormKeysItsContentById() throws {
        let host = HeadlessHost()
        try host.mount(ItemHost())
        try click(host, "Open")
        try click(host, "Count")
        #expect(host.find(text: "record 1 1") != nil)
        try click(host, "Next")
        #expect(host.find(text: "record 2 0") != nil, "a new item gets fresh state")
        #expect(host.findAll { $0.classes.contains("spar-popover") }.count == 1)
        try host.dismissPopover()
        try host.flushUpdates()
        #expect(popover(host) == nil, "closing clears the item")
    }

    @Test func contentThatRendersSeveralElementsWarnsOnce() throws {
        let host = HeadlessHost()
        try host.mount(SeveralHost())
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("Wrap the content in a stack") == true)
        let single = HeadlessHost()
        try single.mount(PopoverHost())
        #expect(single.warnings.isEmpty)
    }

    @Test(arguments: ["showPopover", "hidePopover"])
    func aPopoverCallNeedsThePopoverAttribute(method: String) throws {
        var tree = HeadlessTree()
        let plain: [PatchOp] = [
            .defineString(StringID(1), "div"), .defineString(StringID(2), method),
            .create(NodeID(2), kind: StringID(1)),
            .insert(parent: .root, child: NodeID(2), before: .null),
        ]
        try tree.apply(PatchFrame(ops: plain))
        #expect(throws: HeadlessError.wrongNodeType(NodeID(2), op: 0)) {
            try tree.apply(PatchFrame(ops: [.call(NodeID(2), method: StringID(2), args: [])]))
        }
        var withPopover = HeadlessTree()
        try withPopover.apply(
            PatchFrame(
                ops: plain + [
                    .defineString(StringID(3), "popover"), .defineString(StringID(4), "auto"),
                    .setProp(NodeID(2), key: StringID(3), value: .string(StringID(4))),
                    .call(NodeID(2), method: StringID(2), args: []),
                ]))
    }
}
