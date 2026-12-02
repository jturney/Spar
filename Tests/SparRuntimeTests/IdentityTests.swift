import Observation
import SparCore
import SparHeadless
import SparProtocol
import Testing

/// A view with its own state, to show whether its identity survived.
private struct Counter: View {
    @State private var count = 0

    var body: some View {
        VStack {
            Text("Count: \(count)")
            Button("Increment") { count += 1 }
        }
    }
}

/// A custom modifier that wraps its content in an element.
private struct Card: ViewModifier {
    func body(content: Content) -> some View {
        HStack { content }
    }
}

/// A custom modifier whose body is a fragment: the content and a sibling after it.
private struct Badge: ViewModifier {
    func body(content: Content) -> some View {
        content
        Text("badge")
    }
}

/// A custom modifier with state of its own.
private struct Taps: ViewModifier {
    @State private var taps = 0

    func body(content: Content) -> some View {
        VStack {
            content
            Button("Taps: \(taps)") { taps += 1 }
        }
    }
}

/// A custom modifier that doesn't show its content.
private struct Hide: ViewModifier {
    func body(content: Content) -> some View {
        Text("hidden")
    }
}

/// Puts a counter between two fixed siblings, with a conditional modifier and a switch.
private struct Toggled<Modifier: ViewModifier>: View {
    let modifier: Modifier
    @State private var isOn = false

    var body: some View {
        VStack {
            Text("before")
            Counter().modifier(modifier, when: isOn)
            Text("after")
            Button("Switch") { isOn.toggle() }
        }
    }
}

private struct ToneKey: EnvironmentKey {
    static let defaultValue = "plain"
}

extension EnvironmentValues {
    fileprivate var tone: String {
        get { self[ToneKey.self] }
        set { self[ToneKey.self] = newValue }
    }
}

private struct ToneReader: View {
    @Environment(\.tone) private var tone
    @State private var count = 0

    var body: some View {
        Button("\(tone) \(count)") { count += 1 }
    }
}

@MainActor
@Suite struct ConditionalModifierTests {
    /// The counter's text, with the id of the node that shows it.
    private func counter(in host: HeadlessHost) -> (text: String, id: NodeID?) {
        let node = host.findAll { $0.isText && $0.text?.hasPrefix("Count:") == true }.first
        return (node?.text ?? "", node?.id)
    }

    /// The text of every element, in document order, so moves show.
    private func texts(in host: HeadlessHost) -> [String] {
        host.findAll { $0.isText }.compactMap(\.text)
    }

    @Test func turningAWrappingModifierOnAndOffKeepsTheContentsState() throws {
        let host = HeadlessHost()
        try host.mount(Toggled(modifier: Card()))
        try host.click(host.find(text: "Increment"))
        try host.click(host.find(text: "Increment"))
        let before = counter(in: host)
        #expect(before.text == "Count: 2")

        try host.click(host.find(text: "Switch"))
        #expect(counter(in: host).text == "Count: 2")
        #expect(counter(in: host).id == before.id, "the content was moved, not remounted")
        #expect(
            host.markup.contains(
                #"<div class="spar-hstack spar-align-center spar-compress-h"><div class="spar-vstack"#
            ),
            "the counter is inside the card")
        #expect(texts(in: host) == ["before", "Count: 2", "Increment", "after", "Switch"])

        try host.click(host.find(text: "Increment"))
        #expect(counter(in: host).text == "Count: 3", "the moved content still updates")

        try host.click(host.find(text: "Switch"))
        #expect(counter(in: host).text == "Count: 3")
        #expect(counter(in: host).id == before.id)
        #expect(!host.markup.contains("spar-hstack"), "the card is gone")
        #expect(texts(in: host) == ["before", "Count: 3", "Increment", "after", "Switch"])

        try host.click(host.find(text: "Increment"))
        #expect(counter(in: host).text == "Count: 4")
    }

    @Test func aFragmentBodyPutsTheContentAmongItsSiblings() throws {
        let host = HeadlessHost()
        try host.mount(Toggled(modifier: Badge()))
        try host.click(host.find(text: "Increment"))
        let id = counter(in: host).id

        try host.click(host.find(text: "Switch"))
        #expect(texts(in: host) == ["before", "Count: 1", "Increment", "badge", "after", "Switch"])
        #expect(counter(in: host).id == id)

        try host.click(host.find(text: "Switch"))
        #expect(texts(in: host) == ["before", "Count: 1", "Increment", "after", "Switch"])
        #expect(counter(in: host).id == id)
    }

    @Test func theModifiersOwnStateIsKeptWhileItIsOff() throws {
        let host = HeadlessHost()
        try host.mount(Toggled(modifier: Taps()))
        try host.click(host.find(text: "Switch"))
        try host.click(host.find(text: "Taps: 0"))
        try host.click(host.find(text: "Increment"))
        #expect(host.find(text: "Taps: 1") != nil)

        try host.click(host.find(text: "Switch"))
        #expect(host.find(text: "Taps: 1") == nil)
        try host.click(host.find(text: "Switch"))
        #expect(host.find(text: "Taps: 1") != nil)
        #expect(counter(in: host).text == "Count: 1")
    }

    @Test func aBodyWithoutTheContentHidesItAndShowsItFreshAfterwards() throws {
        let host = HeadlessHost()
        try host.mount(Toggled(modifier: Hide()))
        try host.click(host.find(text: "Increment"))
        try host.click(host.find(text: "Switch"))
        #expect(texts(in: host) == ["before", "hidden", "after", "Switch"])
        try host.click(host.find(text: "Switch"))
        #expect(counter(in: host).text == "Count: 0", "content that wasn't shown starts over")
    }

    @Test func aBuiltInModifierOnlyChangesClasses() throws {
        let host = HeadlessHost()
        try host.mount(Toggled(modifier: FontModifier(font: .headline)))
        try host.click(host.find(text: "Increment"))
        let id = counter(in: host).id

        try host.click(host.find(text: "Switch"))
        #expect(host.lastOps.allSatisfy { $0.hasPrefix("setClass") || $0.hasPrefix("setProp") })
        #expect(host.markup.contains("spar-font-headline"))
        #expect(counter(in: host).id == id)
        #expect(counter(in: host).text == "Count: 1")

        try host.click(host.find(text: "Switch"))
        #expect(!host.markup.contains("spar-font-headline"))
        #expect(counter(in: host).id == id)
    }

    @Test func anEnvironmentOverrideTurnsOnAndOffForItsReaders() throws {
        struct Screen: View {
            @State private var isOn = false

            var body: some View {
                VStack {
                    ToneReader()
                        .modifier(EnvironmentModifier(keyPath: \.tone, value: "loud"), when: isOn)
                    Button("Switch") { isOn.toggle() }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Screen())
        try host.click(host.find(text: "plain 0"))
        try host.click(host.find(text: "Switch"))
        #expect(
            host.find(text: "loud 1") != nil, "the reader sees the override and keeps its state")
        try host.click(host.find(text: "Switch"))
        #expect(host.find(text: "plain 1") != nil)
    }
}

@MainActor
@Observable private final class Tick {
    var value = 0
}

/// Reads the tick; not `Equatable`, so every render of its parent renders it too.
private struct TickReader: View {
    let tick: Tick
    let log: BodyLog

    var body: some View {
        let _ = log.record("reader")
        Text("tick \(tick.value)")
    }
}

/// A composite between the modifier and its content that also reads the tick.
private struct Frame<Content: View>: View {
    let tick: Tick
    let content: Content

    var body: some View {
        VStack {
            Text("frame \(tick.value)")
            content
        }
    }
}

private struct Framed: ViewModifier {
    let tick: Tick

    func body(content: Content) -> some View {
        Frame(tick: tick, content: content)
    }
}

extension ConditionalModifierTests {
    @Test func movedContentRendersOncePerPassAfterItsNewParent() async throws {
        struct Screen: View {
            let tick: Tick
            let log: BodyLog
            @State private var isOn = false

            var body: some View {
                VStack {
                    TickReader(tick: tick, log: log).modifier(Framed(tick: tick), when: isOn)
                    Button("Switch") { isOn.toggle() }
                }
            }
        }
        let tick = Tick()
        let log = BodyLog()
        let host = HeadlessHost()
        try host.mount(Screen(tick: tick, log: log))
        try host.click(host.find(text: "Switch"))
        let renders = log["reader"]

        // The frame and the reader both read the tick; the frame is the reader's ancestor now,
        // so the pass renders the frame first and the reader once, from there.
        tick.value = 1
        try await host.settle()
        #expect(host.find(text: "frame 1") != nil)
        #expect(host.find(text: "tick 1") != nil)
        #expect(log["reader"] == renders + 1)
    }
}

/// An item whose id is stored, as it should be.
private struct Row: Identifiable {
    let id: Int
    let name: String
}

/// Makes a new id on every call, standing in for `UUID()`. Only the main-actor tests use it.
private final class IDSource: @unchecked Sendable {
    private var next = 0

    func make() -> Int {
        next += 1
        return next
    }
}

/// An item whose id is computed fresh on every read.
private struct Unstored: Identifiable {
    let source: IDSource
    let name: String
    var id: Int { source.make() }
}

/// Rebuilds its rows in `body`, with new ids each time when `stable` is false.
private struct List: View {
    let names: [String]
    let stable: Bool
    let source: IDSource
    @State private var refreshes = 0

    var body: some View {
        let rows = names.enumerated().map { offset, name in
            Row(id: stable ? offset : source.make(), name: name)
        }
        VStack {
            ForEach(rows) { row in Text(row.name) }
            Button("Refresh \(refreshes)") { refreshes += 1 }
        }
    }
}

/// A window that shows a different page of rows on each refresh, as a scrolled or re-sorted
/// table does: every item changes at once, legitimately.
private struct Pages: View {
    let marked: Bool
    @State private var page = 0

    var body: some View {
        let rows = (0..<2).map { Row(id: page * 2 + $0, name: "row \(page * 2 + $0)") }
        VStack {
            if marked {
                ForEach(rows) { row in Text(row.name) }.replacingItemsFreely()
            } else {
                ForEach(rows) { row in Text(row.name) }
            }
            Button("Refresh \(page)") { page += 1 }
        }
    }
}

@MainActor
@Suite struct IdentityWarningTests {
    private func refresh(_ host: HeadlessHost, times: Int) throws {
        for _ in 0..<times {
            try host.click(host.findAll { $0.text?.hasPrefix("Refresh") == true }.first)
        }
    }

    @Test func idsCreatedInBodyAreReportedOnceAfterThreeUpdates() throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(List(names: ["a", "b"], stable: false, source: IDSource()))
        try refresh(host, times: 2)
        #expect(host.warnings.isEmpty)
        try refresh(host, times: 1)
        #expect(
            host.warnings == [
                "ForEach in List replaced every item on 3 updates in a row; its ids are probably "
                    + "unstable (for example, ids created in body)"
            ])
        try refresh(host, times: 3)
        #expect(host.warnings.count == 1, "each ForEach is reported once")
    }

    @Test func aWindowThatSaysItReplacesItsItemsIsNotReported() throws {
        let marked = HeadlessHost(diagnostics: .development)
        try marked.mount(Pages(marked: true))
        try refresh(marked, times: 4)
        #expect(marked.warnings.isEmpty)
        // The same window, unmarked, looks like unstable ids.
        let unmarked = HeadlessHost(diagnostics: .development)
        try unmarked.mount(Pages(marked: false))
        try refresh(unmarked, times: 4)
        #expect(unmarked.warnings.count == 1)
    }

    @Test func stableIDsAreNotReported() throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(List(names: ["a", "b"], stable: true, source: IDSource()))
        try refresh(host, times: 5)
        #expect(host.warnings.isEmpty)
    }

    @Test func replacingItemsWithADifferentCountIsNotReported() throws {
        let host = HeadlessHost(diagnostics: .development)
        let source = IDSource()
        for count in 1...5 {
            try host.update(
                List(names: Array(repeating: "x", count: count), stable: false, source: source))
        }
        #expect(host.warnings.isEmpty)
    }

    @Test func idsComputedOnEachReadAreReportedRightAway() throws {
        let source = IDSource()
        let items = [Unstored(source: source, name: "a")]
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(VStack { ForEach(items) { item in Text(item.name) } })
        #expect(
            host.warnings == [
                "ForEach at the root has ids that change each time they are read, so every update "
                    + "replaces its items and their state; use ids stored in the data"
            ])
    }

    @Test func checksAreOffWhenDiagnosticsAreOff() throws {
        let host = HeadlessHost(diagnostics: .off)
        try host.mount(List(names: ["a", "b"], stable: false, source: IDSource()))
        try refresh(host, times: 5)
        let source = IDSource()
        try host.update(VStack { ForEach([Unstored(source: source, name: "a")]) { Text($0.name) } })
        #expect(host.warnings.isEmpty)
    }

    @Test func theDefaultRunsChecksOnlyInDebugBuilds() throws {
        let host = HeadlessHost()
        try host.mount(List(names: ["a", "b"], stable: false, source: IDSource()))
        try refresh(host, times: 3)
        #if DEBUG
            #expect(host.warnings.count == 1)
        #else
            #expect(host.warnings.isEmpty)
        #endif
    }
}
