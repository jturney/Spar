import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

/// What the views under test saw, kept outside them so a test can read it.
@MainActor
private final class Log {
    var taps: [String] = []
}

/// A card that is tapped as a whole, with its own menu and button inside.
private struct Card: View {
    let log: Log

    var body: some View {
        VStack {
            Text("A note")
            Menu("More") { Button("Copy") { log.taps.append("copy") } }
            Button("Pin") { log.taps.append("pin") }
        }
        .onTapGesture { log.taps.append("card") }
    }
}

@MainActor
@Suite struct TapGestureTests {
    @Test func aTapMarksTheElementWithItsCountAndListensForTheRenderersTap() throws {
        let host = HeadlessHost()
        let log = Log()
        try host.mount(Card(log: log))
        let card = try #require(host.find(kind: "div"))
        #expect(card.attributes["data-spar-tap"]?.description == "1")
        #expect(card.listeners["spar-tap"] != nil)
        // No click listener of its own: the page decides what is a tap.
        #expect(card.listeners["click"] == nil)
        #expect(host.warnings.isEmpty)
    }

    @Test func theActionRunsForATapOfItsCountOnly() throws {
        let host = HeadlessHost()
        let log = Log()
        try host.mount(Card(log: log))
        let card = try #require(host.find(kind: "div"))
        try host.send(EventPayload(kind: "spar-tap", value: "1"), to: card)
        #expect(log.taps == ["card"])
        try host.send(EventPayload(kind: "spar-tap", value: "2"), to: card)
        #expect(log.taps == ["card"])
    }

    @Test func theButtonsInsideStillRunTheirOwnActionsAlone() throws {
        let host = HeadlessHost()
        let log = Log()
        try host.mount(Card(log: log))
        try host.click(host.findAll { $0.kind == "button" && host.text(of: $0) == "Pin" }.first)
        #expect(log.taps == ["pin"])
    }

    @Test func aDoubleAndASingleTapOnOneViewEachHearTheirOwnCount() throws {
        let host = HeadlessHost()
        let log = Log()
        try host.mount(
            Text("Photo")
                .onTapGesture(count: 2) { log.taps.append("double") }
                .onTapGesture { log.taps.append("single") })
        let photo = try #require(host.find(text: "Photo"))
        let counts = photo.attributes["data-spar-tap"]?.description.split(separator: " ")
        #expect(counts.map(Set.init) == ["1", "2"])
        try host.send(EventPayload(kind: "spar-tap", value: "2"), to: photo)
        #expect(log.taps == ["double"])
        try host.send(EventPayload(kind: "spar-tap", value: "1"), to: photo)
        #expect(log.taps == ["double", "single"])
    }

    @Test func aCountBelowOneIsIgnoredWithAWarning() throws {
        let host = HeadlessHost()
        let log = Log()
        try host.mount(Text("Never").onTapGesture(count: 0) { log.taps.append("never") })
        let text = try #require(host.find(text: "Never"))
        #expect(text.attributes["data-spar-tap"] == nil)
        #expect(text.listeners["spar-tap"] == nil)
        #expect(host.warnings == ["onTapGesture count 0 is less than 1; ignoring it"])
    }
}
