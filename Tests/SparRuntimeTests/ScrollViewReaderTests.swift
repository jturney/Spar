import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

private struct Row: Identifiable {
    let id: Int
}

/// A reader around a scroll view of rows, with a button for each kind of target.
private struct Jumps: View {
    let anchor: ScrollAnchor
    @State private var rows = (1...5).map(Row.init)

    var body: some View {
        ScrollViewReader { proxy in
            VStack {
                Button("Jump 3") { proxy.scrollTo(3, anchor: anchor) }
                Button("Footer") { proxy.scrollTo("footer", anchor: anchor) }
                Button("Missing") { proxy.scrollTo("nothing", anchor: anchor) }
                Button("Add and jump") {
                    rows.append(Row(id: 6))
                    proxy.scrollTo(6, anchor: anchor)
                }
                ScrollView {
                    ForEach(rows) { Text("Row \($0.id)") }
                    Text("The end").id("footer")
                }
            }
        }
    }
}

@MainActor
@Suite struct ScrollViewReaderTests {
    private func host(_ anchor: ScrollAnchor = .nearest) throws -> HeadlessHost {
        let host = HeadlessHost()
        try host.mount(Jumps(anchor: anchor))
        return host
    }

    private func element(of text: String, in host: HeadlessHost) -> NodeID? {
        host.find(text: text)?.id
    }

    @Test func theReaderAddsNoElement() throws {
        let host = HeadlessHost()
        try host.mount(ScrollViewReader { _ in Text("Row") })
        #expect(host.markup == #"<span class="spar-text spar-compress-h">Row</span>"#)
        #expect(host.warnings.isEmpty)
    }

    @Test func scrollingToAForEachIdCallsScrollIntoViewOnItsElement() throws {
        let host = try host()
        try host.click(host.find(text: "Jump 3"))
        let requests = host.tree.scrollRequests
        #expect(requests.count == 1)
        #expect(requests.first?.node == element(of: "Row 3", in: host))
        #expect(requests.first?.alignment == "nearest")
        #expect(host.warnings.isEmpty)
    }

    @Test func scrollingToAnIdModifierValueFindsItsFirstElement() throws {
        let host = try host()
        try host.click(host.find(text: "Footer"))
        let requests = host.tree.scrollRequests
        #expect(requests.count == 1)
        #expect(requests.first?.node == element(of: "The end", in: host))
    }

    @Test func eachAnchorSendsItsAlignment() throws {
        let cases: [(ScrollAnchor, String)] = [
            (.nearest, "nearest"), (.top, "start"), (.center, "center"), (.bottom, "end"),
        ]
        for (anchor, name) in cases {
            let host = try host(anchor)
            try host.click(host.find(text: "Jump 3"))
            #expect(host.tree.scrollRequests.first?.alignment == name, "\(anchor)")
        }
    }

    @Test func aTargetMountedInTheSameFrameIsFound() throws {
        let host = try host()
        try host.click(host.find(text: "Add and jump"))
        let requests = host.tree.scrollRequests
        #expect(requests.count == 1)
        #expect(requests.first?.node == element(of: "Row 6", in: host))
        #expect(host.warnings.isEmpty)
    }

    @Test func anUnknownIdWarnsOnceAndScrollsNothing() throws {
        let host = try host()
        try host.click(host.find(text: "Missing"))
        try host.click(host.find(text: "Missing"))
        #expect(host.tree.scrollRequests.isEmpty)
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("nothing") == true)
    }

    @Test func aTargetOutsideTheReaderIsNotFound() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("Outside").id("outside")
                ScrollViewReader { proxy in
                    Button("Go") { proxy.scrollTo("outside") }
                }
            })
        try host.click(host.find(text: "Go"))
        #expect(host.tree.scrollRequests.isEmpty)
        #expect(host.warnings.count == 1)
    }

    @Test func aChangedIdIsFoundAtItsNewValue() throws {
        struct Moving: View {
            @State private var key = "a"
            var body: some View {
                ScrollViewReader { proxy in
                    VStack {
                        Button("Rename") { key = "b" }
                        Button("To b") { proxy.scrollTo("b") }
                        Text("Target").id(key)
                    }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Moving())
        try host.click(host.find(text: "To b"))
        #expect(host.tree.scrollRequests.isEmpty)
        try host.click(host.find(text: "Rename"))
        try host.click(host.find(text: "To b"))
        #expect(host.tree.scrollRequests.count == 1)
        #expect(host.tree.scrollRequests.first?.node == element(of: "Target", in: host))
    }
}
