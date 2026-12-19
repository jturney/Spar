import SparCore
import SparHeadless
import SparMath
import SparProtocol
import SparRuntime
import Testing

@MainActor
@Suite struct MathViewTests {
    private func mounted(_ view: some View) throws -> (HeadlessHost, HeadlessNode) {
        let host = HeadlessHost(plugins: [MathPlugin.self])
        try host.mount(view)
        #expect(host.warnings.isEmpty)
        let element = try #require(host.find(kind: "math/tex"))
        return (host, element)
    }

    @Test func aFormulaIsAMathElementWithItsTeXAndStyle() throws {
        let (_, element) = try mounted(MathView(tex: #"\frac{a}{b}"#))
        #expect(element.attributes[".tex"] == .string(#"\frac{a}{b}"#))
        #expect(element.attributes[".display"] == .bool(true))
    }

    @Test func textStyleIsAskedForWithDisplayFalse() throws {
        let (_, element) = try mounted(MathView(tex: "x^2", display: false))
        #expect(element.attributes[".display"] == .bool(false))
    }

    @Test func displayMathFillsTheWidthItIsOfferedAndTextStyleSizesToItsContent() throws {
        let (_, display) = try mounted(MathView(tex: "x"))
        #expect(display.classes.contains("spar-fill-h"))
        #expect(!display.classes.contains("spar-fill-v"))
        let (_, text) = try mounted(MathView(tex: "x", display: false))
        #expect(!text.classes.contains("spar-fill-h"))
        #expect(!text.classes.contains("spar-fill-v"))
    }

    @Test func theTeXIsInTheElementAsTextForThePageToShowUntilItDraws() throws {
        let (host, element) = try mounted(MathView(tex: #"\frac{a}{b}"#))
        #expect(host.text(of: element) == #"\frac{a}{b}"#)
    }

    @Test func changingTheTeXChangesTheProperty() throws {
        struct Changing: View {
            @State var tex = "a"
            var body: some View {
                VStack {
                    MathView(tex: tex)
                    Button("Change") { tex = "b" }
                }
            }
        }
        let host = HeadlessHost(plugins: [MathPlugin.self])
        try host.mount(Changing())
        let element = try #require(host.find(kind: "math/tex"))
        #expect(element.attributes[".tex"] == .string("a"))
        try host.click(host.find(text: "Change"))
        let changed = try #require(host.find(kind: "math/tex"))
        #expect(changed.attributes[".tex"] == .string("b"))
    }

    @Test func theFailureCallbackGetsTheParseMessage() throws {
        var told: [MathViewError] = []
        let (host, element) = try mounted(MathView(tex: #"\frac{"#) { told.append($0) })
        try host.send(
            EventPayload(kind: "failure", value: "KaTeX parse error: Expected '}'"), to: element)
        #expect(told == [.parse("KaTeX parse error: Expected '}'")])
    }

    @Test func aViewWithoutACallbackListensForNoFailure() throws {
        let (_, element) = try mounted(MathView(tex: "x"))
        #expect(element.listeners["failure"] == nil)
    }

    @Test func theElementIsRefusedWithoutItsPlugin() throws {
        let host = HeadlessHost()
        try host.mount(MathView(tex: "x"))
        #expect(host.find(kind: "math/tex") == nil)
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains(#"plugin "math""#) == true)
    }
}
