import SparCore
import SparDiagrams
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

@MainActor
@Suite struct MermaidViewTests {
    private func mounted(_ view: some View) throws -> (HeadlessHost, HeadlessNode) {
        let host = HeadlessHost(plugins: [DiagramsPlugin.self])
        try host.mount(view)
        #expect(host.warnings.isEmpty)
        let element = try #require(host.find(kind: "diagrams/mermaid"))
        return (host, element)
    }

    @Test func aDiagramIsAMermaidElementWithItsSource() throws {
        let (_, element) = try mounted(MermaidView(source: "graph TD; A-->B"))
        #expect(element.attributes[".source"] == .string("graph TD; A-->B"))
    }

    @Test func theSourceIsInTheElementAsTextWithItsLineBreaksUntilItDraws() throws {
        let source = "graph TD\n  A-->B"
        let (host, element) = try mounted(MermaidView(source: source))
        #expect(host.text(of: element) == source)
        #expect(element.classes.contains("spar-fill-h"))
    }

    @Test func changingTheSourceChangesTheProperty() throws {
        struct Changing: View {
            @State var source = "graph TD; A-->B"
            var body: some View {
                VStack {
                    MermaidView(source: source)
                    Button("Change") { source = "graph TD; A-->C" }
                }
            }
        }
        let host = HeadlessHost(plugins: [DiagramsPlugin.self])
        try host.mount(Changing())
        let element = try #require(host.find(kind: "diagrams/mermaid"))
        #expect(element.attributes[".source"] == .string("graph TD; A-->B"))
        try host.click(host.find(text: "Change"))
        let changed = try #require(host.find(kind: "diagrams/mermaid"))
        #expect(changed.attributes[".source"] == .string("graph TD; A-->C"))
    }

    @Test func theFailureCallbackGetsTheSyntaxMessageWhateverItsLines() throws {
        var told: [MermaidViewError] = []
        let (host, element) = try mounted(MermaidView(source: "graph TD; A--") { told.append($0) })
        let message = "Parse error on line 1:\ngraph TD; A--\n------------^"
        try host.send(EventPayload(kind: "failure", value: message), to: element)
        #expect(told == [.syntax(message)])
    }

    @Test func aViewWithoutACallbackListensForNoFailure() throws {
        let (_, element) = try mounted(MermaidView(source: "graph TD; A-->B"))
        #expect(element.listeners["failure"] == nil)
    }

    @Test func theElementIsRefusedWithoutItsPlugin() throws {
        let host = HeadlessHost()
        try host.mount(MermaidView(source: "graph TD; A-->B"))
        #expect(host.find(kind: "diagrams/mermaid") == nil)
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains(#"plugin "diagrams""#) == true)
    }
}
