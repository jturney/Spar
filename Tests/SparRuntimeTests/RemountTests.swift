import SparCore
import SparHeadless
import SparProtocol
import Testing

private struct Row: View {
    let name: String
    @State private var taps = 0

    var body: some View {
        HStack {
            Text("\(name) \(taps)")
            Button("Tap \(name)") { taps += 1 }
        }
    }
}

private struct Page: View {
    @State private var count = 0
    @State private var name = ""
    @State private var isSheetOpen = false
    @State private var isPopoverOpen = false
    @State private var rows = ["a", "b", "c"]

    var body: some View {
        VStack {
            Text("Count \(count)")
            Button("Count") { count += 1 }.keyboardShortcut("k")
            TextField("Name", text: $name)
            Toggle("On", isOn: .constant(true))
            ForEach(rows, id: \.self) { Row(name: $0) }
            Grid {
                GridRow {
                    Text("One")
                    Text("Two")
                }
            }
            Button("Remove a") { rows.removeAll { $0 == "a" } }
            Button("Open sheet") { isSheetOpen = true }
            Button("Open popover") { isPopoverOpen = true }
                .popover(isPresented: $isPopoverOpen) { Text("In the popover") }
        }
        .sheet(isPresented: $isSheetOpen) { Row(name: "sheet") }
    }
}

/// What a page that has forgotten the tree is given when the runtime writes it again.
@MainActor
@Suite struct RemountTests {
    /// Everything a node holds but the count of edits the page reported, which a fresh page
    /// hasn't any of.
    private struct Shape: Equatable {
        var kind: String
        var text: String?
        var attributes: [String: PatchValueText]
        var styles: [String: PatchValueText]
        var classes: [String]
        var listeners: [String: HandlerID]
        var inputValue: String
        var children: [NodeID]
        var parent: NodeID
    }

    private func comparable(_ tree: HeadlessTree) -> [NodeID: Shape] {
        tree.nodes.mapValues {
            Shape(
                kind: $0.kind, text: $0.text, attributes: $0.attributes, styles: $0.styles,
                classes: $0.classes, listeners: $0.listeners, inputValue: $0.inputValue,
                children: $0.children, parent: $0.parent)
        }
    }

    private func worked() throws -> HeadlessHost {
        let host = HeadlessHost()
        try host.mount(Page())
        try host.click(host.find(text: "Count"))
        try host.click(host.find(text: "Count"))
        try host.type("typed but not saved", into: host.find(kind: "input"))
        try host.click(host.find(text: "Tap b"))
        try host.click(host.find(text: "Remove a"))
        try host.click(host.find(text: "Open popover"))
        try host.click(host.find(text: "Open sheet"))
        try host.flushUpdates()
        return host
    }

    @Test func aRemountMakesTheSameTreeAsTheFramesBeforeIt() throws {
        let host = try worked()
        #expect(!host.tree.openDialogs.isEmpty)
        #expect(!host.tree.openPopovers.isEmpty)
        let before = try host.remount()
        let after = host.tree
        #expect(comparable(after) == comparable(before))
        #expect(after.markup == before.markup)
        #expect(after.openDialogs.map(\.dialog) == before.openDialogs.map(\.dialog))
        #expect(after.openPopovers.map(\.popover) == before.openPopovers.map(\.popover))
        #expect(host.warnings.isEmpty)
    }

    @Test func theRemountHoldsStateTypedTextListenersAndWhatIsOpen() throws {
        let host = try worked()
        let before = try host.remount()
        let field = try #require(host.find(kind: "input"))
        #expect(field.inputValue == "typed but not saved")
        #expect(host.find(text: "Count 2") != nil)
        #expect(host.find(text: "b 1") != nil)
        #expect(host.find(text: "a 0") == nil)
        #expect(host.find(text: "In the popover") != nil)
        #expect(host.find(text: "sheet 0") != nil)
        let listening = host.tree.nodes.values.filter { !$0.listeners.isEmpty }.count
        let was = before.nodes.values.filter { !$0.listeners.isEmpty }.count
        #expect(listening == was && listening > 1)
        // The root's listeners and shortcuts are back as they were.
        #expect(host.tree.root.listeners == before.root.listeners)
        #expect(host.tree.root.attributes == before.root.attributes)
        #expect(!before.root.listeners.isEmpty)
    }

    @Test func theFramesAfterARemountCarryOnFromIt() throws {
        let host = try worked()
        _ = try host.remount()
        try host.click(host.find(text: "Count"))
        #expect(host.find(text: "Count 3") != nil)
        try host.click(host.find(text: "Tap b"))
        #expect(host.find(text: "b 2") != nil)
        try host.type("more", into: host.find(kind: "input"))
        try host.flushUpdates()
        #expect(host.find(kind: "input")?.inputValue == "more")
        // A second remount is the same as the first.
        let before = try host.remount()
        #expect(comparable(host.tree) == comparable(before))
        #expect(host.warnings.isEmpty)
    }
}
