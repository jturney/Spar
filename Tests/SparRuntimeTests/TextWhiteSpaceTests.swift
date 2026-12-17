import SparCore
import SparHeadless
import Testing

@testable import SparRuntime

@MainActor
@Suite struct TextWhiteSpaceTests {
    private func classes(_ view: some View) throws -> [String] {
        let host = HeadlessHost()
        try host.mount(view)
        return try #require(host.findAll { $0.classes.first == "spar-text" }.first).classes
    }

    @Test func aTextWithANewlineKeepsItsWhiteSpace() throws {
        #expect(try classes(Text("a\n  b")).contains("spar-text-pre"))
    }

    @Test func aTextWithARunOfSpacesATabOrAnEdgeSpaceKeepsItsWhiteSpace() throws {
        for content in ["a  b", "a\tb", " a", "a "] {
            let marked = try classes(Text(content)).contains("spar-text-pre")
            #expect(marked, "\(content.debugDescription)")
        }
    }

    @Test func aTextWithRunsKeepsItsWhiteSpaceAcrossThem() throws {
        #expect(try classes(Text("a ") + Text(" b").bold()).contains("spar-text-pre"))
        #expect(try classes(Text("a\n") + Text("b").bold()).contains("spar-text-pre"))
    }

    @Test func anOrdinaryTextIsUnchanged() throws {
        #expect(try !classes(Text("one two three")).contains("spar-text-pre"))
        #expect(try !classes(Text("a ") + Text("b").bold()).contains("spar-text-pre"))
        #expect(try !classes(Text("")).contains("spar-text-pre"))
    }
}
