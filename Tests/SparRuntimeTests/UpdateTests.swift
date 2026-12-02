import SparCore
import SparHeadless
import Testing

@MainActor
@Suite struct UpdateTests {
    struct Labels: View {
        var title: String
        var detail: String
        var spacing: Double = 8
        var font: Font = .body
        var isOn = false

        var body: some View {
            VStack(spacing: spacing) {
                Text(title).font(font)
                Text(detail)
                Toggle("Enabled", isOn: .constant(isOn))
            }
        }
    }

    @Test func changingTextSendsOnlySetText() throws {
        let host = HeadlessHost()
        try host.mount(Labels(title: "Count: 0", detail: "x"))
        try host.update(Labels(title: "Count: 1", detail: "x"))
        #expect(host.lastOps == ["setText 4 \"Count: 1\""])
        #expect(host.find(text: "Count: 1") != nil)
    }

    @Test func changingSpacingSendsOnlySetStyle() throws {
        let host = HeadlessHost()
        try host.mount(Labels(title: "a", detail: "b"))
        try host.update(Labels(title: "a", detail: "b", spacing: 16))
        #expect(host.lastOps == ["setStyle 2 \"gap\"=\"16px\""])
    }

    @Test func changingAFontSendsOnlySetClass() throws {
        let host = HeadlessHost()
        try host.mount(Labels(title: "a", detail: "b"))
        try host.update(Labels(title: "a", detail: "b", font: .headline))
        #expect(host.lastOps == ["setClass 3 \"spar-text spar-font-headline spar-compress-h\""])
    }

    @Test func changingABindingValueSendsOnlySetProp() throws {
        let host = HeadlessHost()
        try host.mount(Labels(title: "a", detail: "b"))
        try host.update(Labels(title: "a", detail: "b", isOn: true))
        #expect(host.lastOps == ["setProp 7 \"aria-checked\"=\"true\""])
    }

    @Test func anUnchangedTreeSendsNoFrame() throws {
        let host = HeadlessHost()
        try host.mount(Labels(title: "a", detail: "b"))
        try host.update(Labels(title: "a", detail: "b"))
        #expect(host.frames.count == 1)
    }

    @Test func aNewClosureEachRenderCostsNoOps() throws {
        let host = HeadlessHost()
        var log: [Int] = []
        try host.mount(Button("Go") { log.append(1) })
        try host.update(Button("Go") { log.append(2) })
        #expect(host.frames.count == 1)
        try host.click(host.find(kind: "button"))
        #expect(log == [2], "the newest closure runs")
    }

    struct Branch: View {
        var showDetail: Bool

        var body: some View {
            VStack {
                Text("top")
                if showDetail {
                    HStack { Text("detail") }
                } else {
                    Button("Show") {}
                }
                Text("bottom")
            }
        }
    }

    @Test func switchingABranchUnmountsOneSubtreeAndMountsTheOther() throws {
        let host = HeadlessHost()
        try host.mount(Branch(showDetail: false))
        let bottom = try #require(host.find(text: "bottom"))
        try host.update(Branch(showDetail: true))
        // Nodes: 2 the stack, 3-4 "top", 5-7 the button and its label, 8-9 "bottom".
        #expect(bottom.id.rawValue == 8)
        #expect(
            host.lastOps == [
                "remove 5",
                "create 10 \"div\"",
                "create 11 \"span\"",
                "createText 12 \"detail\"",
                "insert 12 into 11 before 0",
                "setClass 11 \"spar-text spar-compress-h\"",
                "insert 11 into 10 before 0",
                "setClass 10 \"spar-hstack spar-align-center spar-compress-h\"",
                "insert 10 into 2 before 8",
            ])
        #expect(
            host.find(kind: "div").map { host.text(of: $0) } == "topdetailbottom")
        try host.update(Branch(showDetail: false))
        #expect(host.lastOps.first == "remove 10")
        #expect(host.find(kind: "div").map { host.text(of: $0) } == "topShowbottom")
    }

    struct Optional: View {
        var show: Bool

        var body: some View {
            HStack {
                Text("a")
                if show {
                    Text("b")
                }
                Text("c")
            }
        }
    }

    @Test func anOptionalViewAppearsInPlaceAndDisappears() throws {
        let host = HeadlessHost()
        try host.mount(Optional(show: false))
        let c = try #require(host.find(text: "c"))
        try host.update(Optional(show: true))
        #expect(host.lastOps.last == "insert \(c.id.rawValue + 2) into 2 before \(c.id.rawValue)")
        #expect(host.find(kind: "div").map { host.text(of: $0) } == "abc")
        try host.update(Optional(show: false))
        #expect(host.lastOps == ["remove \(c.id.rawValue + 2)"])
        #expect(host.find(kind: "div").map { host.text(of: $0) } == "ac")
    }

    @Test func changingTheRootTypeReplacesTheTree() throws {
        let host = HeadlessHost()
        try host.mount(Text("a"))
        try host.update(Spacer())
        #expect(host.lastOps.first == "remove 2")
        #expect(host.markup == #"<div class="spar-spacer"></div>"#)
    }

    @Test func equatableCompositesThatDidNotChangeAreSkipped() throws {
        let host = HeadlessHost()
        try host.mount(Counted(label: "a"))
        let before = Counted.evaluations
        try host.update(Counted(label: "a"))
        #expect(Counted.evaluations == before)
        try host.update(Counted(label: "b"))
        #expect(Counted.evaluations == before + 1)
        #expect(host.lastOps == ["setText 3 \"b\""])
    }
}

private struct Counted: View, Equatable {
    @MainActor static var evaluations = 0
    let label: String

    var body: some View {
        Counted.evaluations += 1
        return Text(label)
    }
}
