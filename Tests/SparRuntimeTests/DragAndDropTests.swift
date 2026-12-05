import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

private struct Card: Identifiable, Equatable {
    var id: String
}

/// What the views under test saw, kept outside them so a test can read it.
@MainActor
private final class Log {
    var drops: [(list: String, cards: [String], point: Point)] = []
    var targeted: [(list: String, isTargeted: Bool)] = []
}

/// Two elements and no element of its own.
private struct Pair: View {
    var body: some View {
        Text("One")
        Text("Two")
    }
}

/// A view that is equal whenever its title is, so an update that changes only what is around
/// it skips its body.
private struct Title: View, Equatable {
    let title: String

    var body: some View { Text(title) }
}

/// Two lists of cards; a card dragged onto the other list moves there.
private struct Board: View {
    let log: Log
    @State private var lists: [String: [Card]] = [
        "First": [Card(id: "Card A"), Card(id: "Card B")], "Second": [Card(id: "Card C")],
    ]

    var body: some View {
        HStack {
            column("First")
            column("Second")
        }
    }

    private func column(_ name: String) -> some View {
        VStack {
            Text(name)
            ForEach(lists[name] ?? []) { card in
                Text(card.id).draggable(card)
            }
        }
        .dropDestination(for: Card.self) { cards, point in
            log.drops.append((name, cards.map(\.id), point))
            for card in cards {
                for key in lists.keys {
                    lists[key]?.removeAll { $0 == card }
                }
                lists[name, default: []].append(card)
            }
            return true
        } isTargeted: { isTargeted in
            log.targeted.append((name, isTargeted))
        }
        .accessibilityLabel(name)
    }
}

@MainActor
@Suite struct DragAndDropTests {
    private func list(_ host: HeadlessHost, _ name: String) throws -> HeadlessNode {
        try #require(host.findAll { $0.attributes["aria-label"] == .string(name) }.first)
    }

    private func cards(in host: HeadlessHost, _ name: String) throws -> [String] {
        let list = try list(host, name)
        return host.findAll { $0.attributes["data-spar-drag"] != nil }
            .filter { host.tree.descendants(of: list.id).contains($0) }
            .map { host.text(of: $0) }
    }

    @Test func theTypeTokenIsAnAttributeOnTheSourceAndTheDestination() throws {
        let host = HeadlessHost()
        try host.mount(Board(log: Log()))
        let token = dragTypeToken(Card.self)
        #expect(token.hasSuffix("Card"))
        #expect(token.contains("."), "module-qualified, so types of two modules don't collide")
        let card = try #require(host.find(text: "Card A"))
        #expect(card.attributes["data-spar-drag"] == .string(token))
        #expect(card.listeners["spar-dragstart"] != nil)
        #expect(card.listeners["spar-dragend"] != nil)
        let first = try list(host, "First")
        #expect(first.attributes["data-spar-drop"] == .string(token))
        for event in ["spar-dragenter", "spar-dragleave", "spar-drop"] {
            #expect(first.listeners[event] != nil, "listens for \(event)")
        }
        #expect(host.warnings.isEmpty)
    }

    @Test func aDropMovesTheCardAndTheDestinationFollowsTheDrag() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(Board(log: log))
        let card = try #require(host.find(text: "Card A"))
        try host.send(EventPayload(kind: "spar-dragstart"), to: card)
        try host.send(EventPayload(kind: "spar-dragenter"), to: list(host, "Second"))
        #expect(log.targeted.map(\.list) == ["Second"])
        #expect(log.targeted.map(\.isTargeted) == [true])
        try host.send(EventPayload(kind: "spar-drop", x: 12.5, y: 40), to: list(host, "Second"))
        #expect(log.drops.count == 1)
        #expect(log.drops.first?.list == "Second")
        #expect(log.drops.first?.cards == ["Card A"])
        #expect(log.drops.first?.point == Point(x: 12.5, y: 40))
        // The drop ends the drag in Swift: the destination is no longer targeted.
        #expect(log.targeted.map(\.isTargeted) == [true, false])
        // The source was removed by the move, so its end never arrives; nothing is left over.
        try host.send(
            EventPayload(kind: "spar-dragend", value: "dropped"), to: host.find(text: "Card A"))
        #expect(log.targeted.count == 2)
        #expect(try cards(in: host, "First") == ["Card B"])
        #expect(try cards(in: host, "Second") == ["Card C", "Card A"])
        #expect(host.warnings.isEmpty)
    }

    /// The page sends `spar-drop` and then `spar-dragend` back to back; the move the drop makes
    /// can remove the source, and its end then reaches a handler that has gone. That is how a
    /// drop ends, not a mistake to warn about.
    @Test func aDragEndForASourceTheDropRemovedIsNotAWarning() throws {
        let log = Log()
        let host = HeadlessHost(delivery: .manual)
        try host.mount(Board(log: log))
        try host.deliverFrames()
        let card = try #require(host.find(text: "Card A"))
        let second = try list(host, "Second")
        try host.send(EventPayload(kind: "spar-dragstart"), to: card)
        try host.send(EventPayload(kind: "spar-dragenter"), to: second)
        try host.deliverEvents()
        try host.deliverFrames()
        try host.send(EventPayload(kind: "spar-drop", x: 12.5, y: 40), to: second)
        try host.send(EventPayload(kind: "spar-dragend", value: "dropped"), to: card)
        try host.deliverEvents()
        try host.deliverFrames()
        #expect(log.drops.count == 1)
        #expect(host.warnings.isEmpty)
    }

    @Test func leavingADestinationUntargetsIt() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(Board(log: log))
        try host.send(EventPayload(kind: "spar-dragstart"), to: host.find(text: "Card A"))
        try host.send(EventPayload(kind: "spar-dragenter"), to: list(host, "Second"))
        try host.send(EventPayload(kind: "spar-dragleave"), to: list(host, "Second"))
        try host.send(EventPayload(kind: "spar-dragenter"), to: list(host, "First"))
        #expect(log.targeted.map(\.list) == ["Second", "Second", "First"])
        #expect(log.targeted.map(\.isTargeted) == [true, false, true])
    }

    @Test func aDragThatEndsWithoutADropMovesNothing() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(Board(log: log))
        let card = try #require(host.find(text: "Card A"))
        try host.send(EventPayload(kind: "spar-dragstart"), to: card)
        try host.send(EventPayload(kind: "spar-dragenter"), to: list(host, "Second"))
        try host.send(EventPayload(kind: "spar-dragend", value: "cancelled"), to: card)
        #expect(log.targeted.map(\.isTargeted) == [true, false], "the end untargets it")
        #expect(log.drops.isEmpty)
        // A drop after the end has no drag to take its payload from.
        try host.send(EventPayload(kind: "spar-drop", x: 1, y: 1), to: list(host, "Second"))
        #expect(log.drops.isEmpty)
        #expect(host.warnings == ["a drop arrived with no drag in progress; ignoring it"])
        #expect(try cards(in: host, "First") == ["Card A", "Card B"])
    }

    @Test func aNewDragReplacesOneWhoseEndWasLost() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(Board(log: log))
        try host.send(EventPayload(kind: "spar-dragstart"), to: host.find(text: "Card A"))
        try host.send(EventPayload(kind: "spar-dragenter"), to: list(host, "Second"))
        // The end of the first drag never came, as when a connection dropped.
        try host.send(EventPayload(kind: "spar-dragstart"), to: host.find(text: "Card B"))
        #expect(log.targeted.map(\.isTargeted) == [true, false])
        try host.send(EventPayload(kind: "spar-drop", x: 0, y: 0), to: list(host, "Second"))
        #expect(log.drops.first?.cards == ["Card B"])
        #expect(try cards(in: host, "Second") == ["Card C", "Card B"])
    }

    @Test func aDropOfAnotherTypeIsIgnoredWithAWarning() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(
            HStack {
                Text("Number").draggable(7)
                Board(log: log)
            })
        try host.send(EventPayload(kind: "spar-dragstart"), to: host.find(text: "Number"))
        // The page wouldn't send these for a drag of another type; the runtime checks anyway.
        try host.send(EventPayload(kind: "spar-dragenter"), to: list(host, "Second"))
        #expect(log.targeted.isEmpty)
        try host.send(EventPayload(kind: "spar-drop", x: 0, y: 0), to: list(host, "Second"))
        #expect(log.drops.isEmpty)
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("was given a Int") == true)
    }

    @Test func thePayloadIsReadWhenTheDragStarts() throws {
        @MainActor final class Counter { var reads = 0 }
        let counter = Counter()
        var received: [Int] = []
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("Source").draggable(
                    { () -> Int in
                        counter.reads += 1
                        return counter.reads
                    }())
                Text("Target").dropDestination(for: Int.self) { values, _ in
                    received += values
                    return true
                }
            })
        #expect(counter.reads == 0, "not while rendering")
        try host.send(EventPayload(kind: "spar-dragstart"), to: host.find(text: "Source"))
        #expect(counter.reads == 1)
        try host.send(EventPayload(kind: "spar-drop", x: 0, y: 0), to: host.find(text: "Target"))
        #expect(received == [1])
    }

    @Test func modifiersOnContentOfSeveralElementsAreIgnoredWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Pair().draggable(1)
            })
        for text in ["One", "Two"] {
            let node = try #require(host.find(text: text))
            #expect(node.attributes["data-spar-drag"] == nil)
            #expect(node.listeners["spar-dragstart"] == nil)
            #expect(node.listeners["spar-dragend"] == nil)
        }
        #expect(host.warnings.count == 1)
        #expect(
            host.warnings.first?.hasPrefix("data-spar-drag needs content that renders one") == true)
    }

    @Test func aModifiersHandlersJoinTheElementsOwn() throws {
        var clicks = 0
        var dropped: [String] = []
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Button("Go") { clicks += 1 }.draggable("go")
                Text("Here").dropDestination(for: String.self) { values, _ in
                    dropped += values
                    return true
                }
            })
        let button = try #require(host.find(kind: "button"))
        try host.click(button)
        try host.send(EventPayload(kind: "spar-dragstart"), to: button)
        try host.send(EventPayload(kind: "spar-drop", x: 0, y: 0), to: host.find(text: "Here"))
        #expect(clicks == 1)
        #expect(dropped == ["go"])
    }

    @Test func aViewThatSkipsItsBodyStillGetsTheNewHandlers() throws {
        var received: [Int] = []
        let host = HeadlessHost()
        func board(_ payload: Int) -> some View {
            VStack {
                Title(title: "Source").draggable(payload)
                Text("Target").dropDestination(for: Int.self) { values, _ in
                    received += values
                    return true
                }
            }
        }
        try host.mount(board(1))
        try host.update(board(2))
        try host.send(EventPayload(kind: "spar-dragstart"), to: host.find(text: "Source"))
        try host.send(EventPayload(kind: "spar-drop", x: 0, y: 0), to: host.find(text: "Target"))
        #expect(received == [2])
    }

    @Test func aTargetedDestinationRemovedMidDragIsUntargeted() throws {
        @MainActor final class Targets { var changes: [Bool] = [] }
        struct Removable: View {
            let targets: Targets
            @State private var shown = true

            var body: some View {
                VStack {
                    Text("Source").draggable(1)
                    if shown {
                        Text("Target").dropDestination(for: Int.self) { _, _ in
                            true
                        } isTargeted: {
                            targets.changes.append($0)
                        }
                    }
                    Button("Remove") { shown = false }
                }
            }
        }
        let targets = Targets()
        let host = HeadlessHost()
        try host.mount(Removable(targets: targets))
        try host.send(EventPayload(kind: "spar-dragstart"), to: host.find(text: "Source"))
        try host.send(EventPayload(kind: "spar-dragenter"), to: host.find(text: "Target"))
        #expect(targets.changes == [true])
        try host.click(host.find(text: "Remove"))
        try host.flushUpdates()
        #expect(host.find(text: "Target") == nil)
        #expect(targets.changes == [true, false])
        // The drag's end finds nothing left to untarget.
        try host.send(
            EventPayload(kind: "spar-dragend", value: "cancelled"), to: host.find(text: "Source"))
        #expect(targets.changes == [true, false])
        #expect(host.warnings.isEmpty)
    }

    @Test func aDestinationRemovedWhileNotTargetedCallsNothing() throws {
        @MainActor final class Targets { var changes: [Bool] = [] }
        struct Removable: View {
            let targets: Targets
            @State private var shown = true

            var body: some View {
                VStack {
                    if shown {
                        Text("Target").dropDestination(for: Int.self) { _, _ in
                            true
                        } isTargeted: {
                            targets.changes.append($0)
                        }
                    }
                    Button("Remove") { shown = false }
                }
            }
        }
        let targets = Targets()
        let host = HeadlessHost()
        try host.mount(Removable(targets: targets))
        try host.click(host.find(text: "Remove"))
        try host.flushUpdates()
        #expect(targets.changes.isEmpty)
    }

    @Test func aDestinationTheKeyboardCantNameIsReportedInDevelopment() throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(
            VStack {
                VStack {}.frame(width: 40, height: 40)
                    .dropDestination(for: Int.self) { _, _ in true }
                VStack {}.frame(width: 40, height: 40)
                    .dropDestination(for: Int.self) { _, _ in true }
                    .accessibilityLabel("Bin")
            })
        #expect(
            host.warnings == [
                "dropDestination has no accessibility label and no text, so the keyboard can't name it; give it accessibilityLabel(_:)"
            ])
    }
}
