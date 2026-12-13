import SparCore
import SparHeadless
import Testing

@testable import SparRuntime

@MainActor
@Suite struct ViewThatFitsTests {
    private struct Row: View {
        var axes: Axis.Set = [.horizontal, .vertical]

        var body: some View {
            ViewThatFits(in: axes) {
                HStack {
                    Text("wide")
                    Text("chart")
                }
                HStack { Text("medium") }
                VStack { Text("narrow") }
            }
        }
    }

    private func container(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.findAll { $0.classes.contains("spar-fits") }.first)
    }

    @Test func theRuntimeSendsEveryChildAndNamesTheAxes() throws {
        let host = HeadlessHost()
        try host.mount(Row())
        let fits = try container(host)
        #expect(fits.attributes["data-spar-fits"]?.description == "horizontal vertical")
        #expect(fits.children.count == 3, "every child is built and sent")
        for text in ["wide", "chart", "medium", "narrow"] {
            #expect(host.find(text: text) != nil, "\(text) is in the tree")
        }
        #expect(host.warnings.isEmpty)
    }

    @Test func eachAxisSetNamesItsAxes() throws {
        let cases: [(Axis.Set, String)] = [
            (.horizontal, "horizontal"), (.vertical, "vertical"),
            ([.horizontal, .vertical], "horizontal vertical"),
        ]
        for (axes, name) in cases {
            let host = HeadlessHost()
            try host.mount(Row(axes: axes))
            #expect(try container(host).attributes["data-spar-fits"]?.description == name)
        }
    }

    @Test func noAxesMeasuresBothWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(Row(axes: []))
        #expect(
            try container(host).attributes["data-spar-fits"]?.description == "horizontal vertical")
        #expect(host.warnings.count == 1)
    }

    @Test func itIsFlexibleOnTheAxesItMeasures() throws {
        let cases: [(Axis.Set, [String], [String])] = [
            (.horizontal, ["spar-fill-h"], ["spar-fill-v"]),
            (.vertical, ["spar-fill-v"], ["spar-fill-h"]),
            ([.horizontal, .vertical], ["spar-fill-h", "spar-fill-v"], []),
        ]
        for (axes, present, absent) in cases {
            let host = HeadlessHost()
            try host.mount(Row(axes: axes))
            let fits = try container(host)
            for name in present { #expect(fits.classes.contains(name), "\(axes) has \(name)") }
            for name in absent { #expect(!fits.classes.contains(name), "\(axes) lacks \(name)") }
        }
    }

    @Test func acrossAnAxisItDoesNotMeasureItIsFlexibleWhereAChildIs() throws {
        let host = HeadlessHost()
        try host.mount(
            ViewThatFits(in: .horizontal) {
                VStack { Text("a") }
                HStack {
                    Text("b")
                    Spacer()
                }
            })
        let fits = try container(host)
        #expect(fits.classes.contains("spar-fill-h"))
        #expect(!fits.classes.contains("spar-fill-v"))

        let plain = HeadlessHost()
        try plain.mount(
            ViewThatFits(in: .vertical) {
                Text("a")
                Text("b")
            })
        let vertical = try container(plain)
        #expect(vertical.classes.contains("spar-fill-v"))
        #expect(!vertical.classes.contains("spar-fill-h"))
    }

    @Test func itMakesTheStackAroundItFlexible() throws {
        let host = HeadlessHost()
        try host.mount(VStack { Row() })
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.classes.contains("spar-fill-h"))
    }

    private final class Journal {
        var entries: [String] = []
    }

    private struct Appearing: View {
        let journal: Journal

        var body: some View {
            ViewThatFits(in: .horizontal) {
                Text("first").onAppear { journal.entries.append("first appears") }
                Text("second").onAppear { journal.entries.append("second appears") }
            }
        }
    }

    @Test func everyChildAppearsWhenTheContainerDoesNotWhenItIsShown() throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Appearing(journal: journal))
        #expect(journal.entries == ["first appears", "second appears"])
        try host.update(Appearing(journal: journal))
        #expect(journal.entries.count == 2, "an update is not an appearance")
    }
}
