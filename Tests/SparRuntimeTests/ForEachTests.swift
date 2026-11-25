import SparCore
import SparHeadless
import Testing

@MainActor
@Suite struct ForEachTests {
    struct Item: Identifiable, Equatable {
        let id: String
        var label: String
    }

    struct List: View {
        var items: [Item]

        var body: some View {
            VStack {
                Text("header")
                ForEach(items) { item in Text(item.label) }
                Text("footer")
            }
        }
    }

    static func items(_ ids: String) -> [Item] {
        ids.map { Item(id: String($0), label: String($0)) }
    }

    /// The element for each item, keyed by item text, to check moved elements keep their ids.
    func elements(_ host: HeadlessHost) -> [String: UInt64] {
        Dictionary(
            uniqueKeysWithValues: host.findAll { $0.kind == "span" }.map {
                (host.text(of: $0), $0.id.rawValue)
            })
    }

    func order(_ host: HeadlessHost) -> String {
        host.find(kind: "div").map { host.text(of: $0) } ?? ""
    }

    @Test func insertingAnItemMountsItAndInsertsItOnce() throws {
        let host = HeadlessHost()
        try host.mount(List(items: Self.items("ac")))
        let c = try #require(elements(host)["c"])
        try host.update(List(items: Self.items("abc")))
        let inserts = host.lastOps.filter { $0.hasPrefix("insert") && $0.hasSuffix("before \(c)") }
        #expect(inserts.count == 1)
        #expect(host.lastOps.allSatisfy { !$0.hasPrefix("remove") })
        #expect(order(host) == "headerabcfooter")
    }

    @Test func appendingInsertsBeforeTheNextSibling() throws {
        let host = HeadlessHost()
        try host.mount(List(items: Self.items("ab")))
        let footer = try #require(elements(host)["footer"])
        try host.update(List(items: Self.items("abc")))
        #expect(host.lastOps.last?.hasSuffix("into 2 before \(footer)") == true)
        #expect(order(host) == "headerabcfooter")
    }

    @Test func removingAnItemSendsOneRemove() throws {
        let host = HeadlessHost()
        try host.mount(List(items: Self.items("abc")))
        let b = try #require(elements(host)["b"])
        try host.update(List(items: Self.items("ac")))
        #expect(host.lastOps == ["remove \(b)"])
        #expect(order(host) == "headeracfooter")
    }

    @Test func movingAnItemSendsOneInsertAndKeepsEveryElement() throws {
        let host = HeadlessHost()
        try host.mount(List(items: Self.items("abcd")))
        let before = elements(host)
        try host.update(List(items: Self.items("bcda")))
        #expect(
            host.lastOps == ["insert \(before["a"] ?? 0) into 2 before \(before["footer"] ?? 0)"])
        #expect(order(host) == "headerbcdafooter")
        #expect(elements(host) == before)
    }

    @Test func swappingTwoItemsSendsOneInsert() throws {
        let host = HeadlessHost()
        try host.mount(List(items: Self.items("abcd")))
        let before = elements(host)
        try host.update(List(items: Self.items("acbd")))
        #expect(host.lastOps.count == 1)
        #expect(order(host) == "headeracbdfooter")
        #expect(elements(host) == before)
    }

    @Test func reversingMovesAllButOne() throws {
        let host = HeadlessHost()
        try host.mount(List(items: Self.items("abcd")))
        try host.update(List(items: Self.items("dcba")))
        #expect(host.lastOps.count == 3)
        #expect(host.lastOps.allSatisfy { $0.hasPrefix("insert") })
        #expect(order(host) == "headerdcbafooter")
    }

    @Test func changingAnItemUpdatesItInPlace() throws {
        let host = HeadlessHost()
        try host.mount(List(items: Self.items("abc")))
        var items = Self.items("abc")
        items[1].label = "B"
        try host.update(List(items: items))
        #expect(host.lastOps == ["setText \((elements(host)["B"] ?? 0) + 1) \"B\""])
    }

    @Test func insertMoveAndRemoveTogether() throws {
        let host = HeadlessHost()
        try host.mount(List(items: Self.items("abcde")))
        let before = elements(host)
        try host.update(List(items: Self.items("eaxcb")))
        #expect(order(host) == "headereaxcbfooter")
        let removes = host.lastOps.filter { $0.hasPrefix("remove") }
        #expect(removes == ["remove \(before["d"] ?? 0)"])
        let creates = host.lastOps.filter { $0.hasPrefix("create ") }
        #expect(creates == ["create \(elements(host)["x"] ?? 0) \"span\""])
        for kept in ["a", "b", "c", "e"] {
            #expect(elements(host)[kept] == before[kept], "\(kept) keeps its element")
        }
    }

    @Test func itemsWithSeveralElementsMoveTogether() throws {
        struct Pairs: View {
            var ids: [Int]
            var body: some View {
                HStack {
                    ForEach(ids, id: \.self) { id in
                        Text("\(id)a")
                        Text("\(id)b")
                    }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Pairs(ids: [1, 2, 3]))
        try host.update(Pairs(ids: [3, 1, 2]))
        #expect(host.lastOps.count == 2, "both elements of item 3 move")
        #expect(order(host) == "3a3b1a1b2a2b")
    }

    @Test func emptyingAndRefilling() throws {
        let host = HeadlessHost()
        try host.mount(List(items: Self.items("ab")))
        try host.update(List(items: []))
        #expect(host.lastOps.count == 2)
        #expect(order(host) == "headerfooter")
        try host.update(List(items: Self.items("ba")))
        #expect(order(host) == "headerbafooter")
    }

    @Test func duplicateIDsShowTheFirstAndWarn() throws {
        let host = HeadlessHost()
        try host.mount(
            List(items: [Item(id: "a", label: "first"), Item(id: "a", label: "second")]))
        #expect(order(host) == "headerfirstfooter")
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("more than one element with id a") == true)
    }

    @Test(arguments: 0..<200)
    func randomReorderingsMatchTheNewOrder(seed: Int) throws {
        var rng = SplitMix64(seed: UInt64(seed))
        let alphabet = Array("abcdefghij").map(String.init)
        func randomIDs() -> [String] {
            Array(
                alphabet.shuffled(using: &rng).prefix(
                    Int.random(in: 0...alphabet.count, using: &rng)))
        }
        let host = HeadlessHost()
        let first = randomIDs()
        try host.mount(List(items: first.map { Item(id: $0, label: $0) }))
        var previous = elements(host)
        for _ in 0..<5 {
            let next = randomIDs()
            try host.update(List(items: next.map { Item(id: $0, label: $0) }))
            #expect(order(host) == "header" + next.joined() + "footer")
            let now = elements(host)
            for id in next where previous[id] != nil {
                #expect(now[id] == previous[id], "\(id) keeps its element")
            }
            previous = now
        }
    }
}

/// A seedable generator so randomized tests are reproducible.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
