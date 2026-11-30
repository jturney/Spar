import SparCore
import SparHeadless
import SparProtocol
import Testing

/// A view with its own state, to show whether its identity survived.
private struct Tally: View {
    @State private var count = 0

    var body: some View {
        VStack {
            Text("Count: \(count)")
            Button("Add") { count += 1 }
        }
    }
}

/// Shows a tally under an id the buttons change.
private struct Identified: View {
    @State private var key = 1

    var body: some View {
        VStack {
            Tally().id(key)
            Button("Same") { key = 1 }
            Button("Other") { key = 2 }
            Button("Next") { key += 1 }
        }
    }
}

/// A tally under an explicit id, among siblings.
private struct Row: View {
    @State private var key = "a"

    var body: some View {
        VStack {
            Text("first")
            Tally().id(key)
            Text("last")
            Button("Change") { key = "b" }
        }
    }
}

/// An id that is a different type after the change.
private struct MixedTypes: View {
    @State private var useNumber = false

    var body: some View {
        VStack {
            if useNumber {
                Tally().id(1)
            } else {
                Tally().id("1")
            }
            Button("Switch") { useNumber = true }
        }
    }
}

@MainActor
@Suite struct ExplicitIdentityTests {
    private func counts(in host: HeadlessHost) -> [HeadlessNode] {
        host.findAll { $0.isText && $0.text?.hasPrefix("Count:") == true }
    }

    @Test func anEqualIdKeepsStateAndElements() throws {
        let host = HeadlessHost()
        try host.mount(Identified())
        try host.click(host.find(text: "Add"))
        try host.click(host.find(text: "Add"))
        let id = counts(in: host).first?.id
        #expect(counts(in: host).first?.text == "Count: 2")

        try host.click(host.find(text: "Same"))
        #expect(counts(in: host).first?.text == "Count: 2")
        #expect(counts(in: host).first?.id == id)
        #expect(host.warnings.isEmpty)
    }

    @Test func aChangedIdRemountsWithFreshState() throws {
        let host = HeadlessHost()
        try host.mount(Identified())
        try host.click(host.find(text: "Add"))
        try host.click(host.find(text: "Add"))
        let id = counts(in: host).first?.id

        try host.click(host.find(text: "Other"))
        #expect(counts(in: host).first?.text == "Count: 0", "state starts over")
        #expect(counts(in: host).first?.id != id, "the elements are new")

        try host.click(host.find(text: "Add"))
        #expect(counts(in: host).map(\.text) == ["Count: 1"], "the new instance works")
    }

    @Test func eachNewIdStartsOver() throws {
        let host = HeadlessHost()
        try host.mount(Identified())
        for round in 1...3 {
            try host.click(host.find(text: "Add"))
            #expect(counts(in: host).first?.text == "Count: 1", "round \(round)")
            try host.click(host.find(text: "Next"))
            #expect(counts(in: host).first?.text == "Count: 0")
        }
    }

    @Test func remountingKeepsThePositionAmongSiblings() throws {
        let host = HeadlessHost()
        try host.mount(Row())
        try host.click(host.find(text: "Add"))
        try host.click(host.find(text: "Change"))
        let texts = host.findAll { $0.isText }.compactMap(\.text)
        #expect(texts == ["first", "Count: 0", "Add", "last", "Change"])
    }

    @Test func idsOfDifferentTypesAreDifferentIdentities() throws {
        let host = HeadlessHost()
        try host.mount(MixedTypes())
        try host.click(host.find(text: "Add"))
        #expect(counts(in: host).first?.text == "Count: 1")
        try host.click(host.find(text: "Switch"))
        #expect(counts(in: host).first?.text == "Count: 0")
    }

    @Test func theModifierAddsNoElementOfItsOwn() throws {
        let plain = HeadlessHost()
        try plain.mount(Tally())
        let identified = HeadlessHost()
        try identified.mount(Tally().id("x"))
        #expect(identified.markup == plain.markup)
    }
}
