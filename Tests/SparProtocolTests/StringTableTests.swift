import SparProtocol
import Testing

@Suite struct StringTableTests {
    @Test func internAssignsIDsInOrderFromOne() {
        var table = StringTable()
        #expect(table.intern("div") == (StringID(1), true))
        #expect(table.intern("span") == (StringID(2), true))
        #expect(table.intern("div") == (StringID(1), false))
        #expect(table.count == 2)
        #expect(table.nextID == StringID(3))
    }

    @Test func resolvesBothWays() {
        var table = StringTable()
        _ = table.intern("click")
        #expect(table.string(for: StringID(1)) == "click")
        #expect(table.id(for: "click") == StringID(1))
        #expect(table.string(for: StringID(0)) == nil)
        #expect(table.string(for: StringID(2)) == nil)
        #expect(table.id(for: "input") == nil)
    }

    @Test func defineAcceptsOnlyTheNextID() throws {
        var table = StringTable()
        try table.define(StringID(1), "div")
        #expect(throws: StringTableError.unexpectedID(StringID(1), expected: StringID(2))) {
            try table.define(StringID(1), "span")
        }
        #expect(throws: StringTableError.unexpectedID(StringID(3), expected: StringID(2))) {
            try table.define(StringID(3), "span")
        }
        #expect(throws: StringTableError.unexpectedID(StringID(0), expected: StringID(2))) {
            try table.define(StringID(0), "span")
        }
        try table.define(StringID(2), "span")
        #expect(table.string(for: StringID(2)) == "span")
    }

    @Test func defineKeepsTheFirstIDForARepeatedString() throws {
        var table = StringTable()
        try table.define(StringID(1), "div")
        try table.define(StringID(2), "div")
        #expect(table.id(for: "div") == StringID(1))
        #expect(table.string(for: StringID(2)) == "div")
    }
}
