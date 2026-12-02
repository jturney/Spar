import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

/// What the views under test saw, kept outside them so a test can read it.
@MainActor
private final class Log {
    var hovers: [Bool] = []
}

/// Two elements and no element of its own.
private struct Pair: View {
    var body: some View {
        Text("One")
        Text("Two")
    }
}

/// A row that can be removed with a button, as a view under the pointer can.
private struct Removable: View {
    let log: Log
    @State private var shown = true

    var body: some View {
        VStack {
            if shown {
                Text("Row").onHover { log.hovers.append($0) }
            }
            Button("Remove") { shown = false }
        }
    }
}

@MainActor
@Suite struct HoverTests {
    @Test func theHandlerListensForPointerEnterAndLeave() throws {
        let host = HeadlessHost()
        try host.mount(Text("Row").onHover { _ in })
        let row = try #require(host.find(text: "Row"))
        #expect(row.listeners["pointerenter"] != nil)
        #expect(row.listeners["pointerleave"] != nil)
        #expect(host.warnings.isEmpty)
    }

    @Test func theHandlerGetsTrueOnEnterAndFalseOnLeave() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(Text("Row").onHover { log.hovers.append($0) })
        let row = try #require(host.find(text: "Row"))
        try host.send(EventPayload(kind: "pointerenter"), to: row)
        #expect(log.hovers == [true])
        try host.send(EventPayload(kind: "pointerleave"), to: row)
        #expect(log.hovers == [true, false])
        try host.send(EventPayload(kind: "pointerenter"), to: row)
        try host.send(EventPayload(kind: "pointerleave"), to: row)
        #expect(log.hovers == [true, false, true, false])
    }

    @Test func aRepeatedEnterOrLeaveIsReportedOnce() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(Text("Row").onHover { log.hovers.append($0) })
        let row = try #require(host.find(text: "Row"))
        try host.send(EventPayload(kind: "pointerleave"), to: row)
        #expect(log.hovers.isEmpty, "never entered")
        try host.send(EventPayload(kind: "pointerenter"), to: row)
        try host.send(EventPayload(kind: "pointerenter"), to: row)
        #expect(log.hovers == [true])
    }

    @Test func unmountingAHoveredViewCallsTheHandlerWithFalse() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(Removable(log: log))
        try host.send(EventPayload(kind: "pointerenter"), to: host.find(text: "Row"))
        #expect(log.hovers == [true])
        try host.click(host.find(text: "Remove"))
        try host.flushUpdates()
        #expect(host.find(text: "Row") == nil)
        #expect(log.hovers == [true, false])
        #expect(host.warnings.isEmpty)
    }

    @Test func unmountingAViewThatIsNotHoveredCallsNothing() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(Removable(log: log))
        try host.click(host.find(text: "Remove"))
        try host.flushUpdates()
        #expect(log.hovers.isEmpty)
    }

    @Test func aRenderedAgainViewCallsItsLatestHandler() throws {
        @MainActor final class Names { var seen: [String] = [] }
        let names = Names()
        let host = HeadlessHost()
        try host.mount(Text("Row").onHover { names.seen.append("first-\($0)") })
        try host.send(EventPayload(kind: "pointerenter"), to: host.find(text: "Row"))
        try host.update(Text("Row").onHover { names.seen.append("second-\($0)") })
        try host.send(EventPayload(kind: "pointerleave"), to: host.find(text: "Row"))
        #expect(names.seen == ["first-true", "second-false"])
    }

    @Test func theEffectIsAClassOnTheElement() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("Auto").hoverEffect()
                Text("Highlight").hoverEffect(.highlight)
                Text("Lift").hoverEffect(.lift)
                Text("Plain")
            })
        #expect(try #require(host.find(text: "Auto")).classes.contains("spar-hover-highlight"))
        #expect(
            try #require(host.find(text: "Highlight")).classes.contains("spar-hover-highlight"))
        #expect(try #require(host.find(text: "Lift")).classes.contains("spar-hover-lift"))
        let plain = try #require(host.find(text: "Plain"))
        #expect(!plain.classes.contains("spar-hover-highlight"))
        #expect(!plain.classes.contains("spar-hover-lift"))
        #expect(host.warnings.isEmpty)
    }

    @Test func hoverNeedsContentOfOneElement() throws {
        let host = HeadlessHost()
        try host.mount(Pair().onHover { _ in })
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("needs content that renders one") == true)
    }
}
