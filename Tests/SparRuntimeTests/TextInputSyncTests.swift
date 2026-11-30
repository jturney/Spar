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

/// The same for a multiline editor.
private struct ShoutingEditor: View {
    @State private var text = ""

    var body: some View {
        TextEditor("Notes", text: Binding(get: { text }, set: { text = $0.uppercased() }))
    }
}

/// A slider whose binding rounds to tenths, so Swift answers most reports with a value that
/// differs from the page's, as `Shouting` does for text.
private struct Tenths: View {
    @State private var value = 0.0

    var body: some View {
        Slider(
            "Level", value: Binding(get: { value }, set: { value = ($0 * 10).rounded() / 10 }),
            in: 0...1)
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

    // MARK: Text editors

    /// A multiline editor follows the same rule as a single-line field.
    @Test func aLateAnswerToAnOlderEditorEditNeverOverwritesNewerInput() throws {
        let host = HeadlessHost(delivery: .manual)
        try host.mount(ShoutingEditor())
        try host.deliverFrames()
        let editor = try #require(host.find(kind: "textarea"))
        let id = editor.id.rawValue

        try host.type("a\n", into: editor)
        try host.deliverEvents()
        try host.type("a\nb", into: editor)
        try host.deliverFrames()
        #expect(host.lastOps == ["setInputValue \(id) \"A\n\" seq 1"], "Swift did answer late")
        #expect(try #require(host.find(kind: "textarea")).inputValue == "a\nb")

        try host.deliverEvents()
        try host.deliverFrames()
        #expect(try #require(host.find(kind: "textarea")).inputValue == "A\nB")
    }

    // MARK: Sliders

    /// The same rule holds for a slider's reports: an answer to an older one never moves the
    /// thumb back from where the user has taken it.
    @Test func aLateAnswerToAnOlderSliderReportNeverMovesTheThumbBack() throws {
        let host = HeadlessHost(delivery: .manual)
        try host.mount(Tenths())
        try host.deliverFrames()
        let slider = try field(host)
        let id = slider.id.rawValue

        try host.type("0.34", into: slider)
        try host.deliverEvents()
        try host.type("0.52", into: slider)
        try host.deliverFrames()
        #expect(host.lastOps == ["setInputValue \(id) \"0.3\" seq 1"], "Swift did answer late")
        #expect(try value(host) == "0.52", "the newer position survives")

        try host.deliverEvents()
        try host.deliverFrames()
        #expect(host.lastOps == ["setInputValue \(id) \"0.5\" seq 2"])
        #expect(try value(host) == "0.5")
    }

    /// Random interleavings of dragging and of the two directions of delivery: the thumb is
    /// always where the user last put it, or where Swift's answer to that report puts it.
    @Test(arguments: 0..<100)
    func noScheduleMovesASliderBackFromTheUsersPosition(_ seed: Int) throws {
        var random = SplitMix64(seed: UInt64(seed))
        let host = HeadlessHost(delivery: .manual)
        try host.mount(Tenths())
        try host.deliverFrames()
        func text(_ value: Double) -> String {
            value.rounded() == value ? String(Int(value)) : String(value)
        }
        var latest = 0.0
        var reports = 0
        while reports < 40 || host.hasEventsInFlight || host.hasFramesInFlight {
            switch random.next() % 3 {
            case 0 where reports < 40:
                reports += 1
                latest = Double(random.next() % 1001) / 1000
                try host.type(text(latest), into: field(host))
            case 1:
                try host.deliverEvents()
            default:
                try host.deliverFrames()
            }
            let shown = try value(host)
            #expect(
                shown == text(latest) || shown == text((latest * 10).rounded() / 10),
                "seed \(seed): \(shown) is neither \(latest) nor its rounding")
        }
        #expect(try value(host) == text((latest * 10).rounded() / 10))
    }
}
