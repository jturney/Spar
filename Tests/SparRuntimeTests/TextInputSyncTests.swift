import SparCore
import SparHeadless
import Testing

/// A field whose binding reformats what is typed, so Swift answers each edit with a different
/// value: the case where a late answer could overwrite newer typing.
private struct Shouting: View {
    @State private var text = ""

    var body: some View {
        TextField("Name", text: Binding(get: { text }, set: { text = $0.uppercased() }))
    }
}

@MainActor
@Suite struct TextInputSyncTests {
    private func field(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.find(kind: "input"))
    }

    private func value(_ host: HeadlessHost) throws -> String {
        try field(host).inputValue
    }

    @Test func aLateEchoOfAnOlderEditNeverOverwritesNewerInput() throws {
        let host = HeadlessHost(delivery: .manual)
        try host.mount(Shouting())
        try host.deliverFrames()
        let id = try field(host).id.rawValue

        // The user types "a"; Swift answers "A", but the answer is slow to arrive.
        try host.type("a", into: field(host))
        try host.deliverEvents()
        #expect(host.hasFramesInFlight)
        // Meanwhile the user types "b".
        try host.type("ab", into: field(host))

        // Swift's answer to the first edit arrives, and is dropped.
        try host.deliverFrames()
        #expect(host.lastOps == ["setInputValue \(id) \"A\" seq 1"], "Swift did answer late")
        #expect(try value(host) == "ab", "the newer typing survives")

        // Swift's answer to the latest edit applies.
        try host.deliverEvents()
        try host.deliverFrames()
        #expect(host.lastOps == ["setInputValue \(id) \"AB\" seq 2"])
        #expect(try value(host) == "AB")
    }

    @Test func anAnswerToTheLatestEditApplies() throws {
        let host = HeadlessHost(delivery: .manual)
        try host.mount(Shouting())
        try host.deliverFrames()
        try host.type("hi", into: field(host))
        try host.deliverEvents()
        try host.deliverFrames()
        #expect(try value(host) == "HI")
        #expect(try field(host).reportedInputSeq == 1)
    }

    /// Random interleavings of typing and of the two directions of delivery: at every step, the
    /// field holds everything the user typed (in Swift's case or the user's), never less.
    @Test(arguments: 0..<200)
    func noScheduleLosesTyping(_ seed: Int) throws {
        var random = SplitMix64(seed: UInt64(seed))
        let host = HeadlessHost(delivery: .manual)
        try host.mount(Shouting())
        try host.deliverFrames()
        let text = "spar keeps every keystroke"
        var typed = ""
        while typed.count < text.count || host.hasEventsInFlight || host.hasFramesInFlight {
            switch random.next() % 3 {
            case 0 where typed.count < text.count:
                typed = String(text.prefix(typed.count + 1))
                try host.type(typed, into: field(host))
            case 1:
                try host.deliverEvents()
            default:
                try host.deliverFrames()
            }
            #expect(try value(host).lowercased() == typed, "seed \(seed)")
        }
        #expect(try value(host) == text.uppercased(), "Swift's answer to the last edit applies")
    }
}
