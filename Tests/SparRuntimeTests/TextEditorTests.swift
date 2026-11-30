import SparCore
import SparHeadless
import Testing

@MainActor
@Suite struct TextEditorTests {
    private func editor(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.find(kind: "textarea"))
    }

    @Test func itIsATextareaWithTheDefaultLines() throws {
        let host = HeadlessHost()
        try host.mount(TextEditor("Notes", text: .constant("one\ntwo")))
        let node = try editor(host)
        #expect(node.attributes["rows"]?.description == "3")
        #expect(node.attributes["placeholder"]?.description == "Notes")
        #expect(node.attributes["aria-label"]?.description == "Notes")
        #expect(node.styles["--spar-editor-min-lines"]?.description == "3")
        #expect(node.styles["--spar-editor-max-lines"]?.description == "8")
        #expect(node.inputValue == "one\ntwo")
        #expect(node.classes.contains("spar-texteditor"))
        #expect(host.warnings.isEmpty)
    }

    @Test func lineLimitsSetTheRange() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                TextEditor("A", text: .constant("")).lineLimit(2...5)
                TextEditor("B", text: .constant("")).lineLimit(6)
            })
        let nodes = host.findAll { $0.kind == "textarea" }
        #expect(nodes.count == 2)
        #expect(nodes[0].attributes["rows"]?.description == "2")
        #expect(nodes[0].styles["--spar-editor-max-lines"]?.description == "5")
        #expect(nodes[1].attributes["rows"]?.description == "1")
        #expect(nodes[1].styles["--spar-editor-max-lines"]?.description == "6")
        #expect(host.warnings.isEmpty)
    }

    @Test func aLimitBelowOneCountsAsOneAndWarns() throws {
        let host = HeadlessHost()
        try host.mount(TextEditor("Notes", text: .constant("")).lineLimit(0...0))
        let node = try editor(host)
        #expect(node.attributes["rows"]?.description == "1")
        #expect(node.styles["--spar-editor-max-lines"]?.description == "1")
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("Notes") == true)
    }

    @Test func typingWritesTheBindingAndNewlinesSurvive() throws {
        var text = ""
        let host = HeadlessHost()
        try host.mount(TextEditor("Notes", text: Binding(get: { text }, set: { text = $0 })))
        try host.type("first\nsecond", into: editor(host))
        #expect(text == "first\nsecond")
    }

    @Test func disabledIsAnAttribute() throws {
        let host = HeadlessHost()
        try host.mount(TextEditor("Notes", text: .constant("")).disabled(true))
        #expect(try editor(host).attributes["disabled"]?.description == "true")
    }
}
