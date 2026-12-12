import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Suite struct LayersTests {
    private func children(of node: HeadlessNode, in host: HeadlessHost) -> [HeadlessNode] {
        node.children.compactMap { host.tree.nodes[$0] }
    }

    // MARK: ZStack

    @Test func aZStackIsOneElementWithItsAlignmentClass() throws {
        let host = HeadlessHost()
        try host.mount(
            ZStack(alignment: .topTrailing) {
                Text("Below")
                Text("Above")
            })
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.classes == ["spar-zstack", "spar-zalign-top-trailing", "spar-compress-h"])
        #expect(children(of: stack, in: host).map { host.text(of: $0) } == ["Below", "Above"])
        #expect(host.warnings.isEmpty)
    }

    @Test func aZStackIsCenteredByDefault() throws {
        let host = HeadlessHost()
        try host.mount(ZStack { Text("a") })
        #expect(
            host.find(kind: "div")?.classes == [
                "spar-zstack", "spar-zalign-center", "spar-compress-h",
            ])
    }

    @Test func aZStackIsFlexibleWhereAChildIs() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                ZStack { Text("fixed") }
                ZStack {
                    Text("fixed")
                    Text("wide").frame(maxWidth: .infinity)
                }
                ZStack {
                    Text("tall").frame(maxHeight: .infinity)
                }
            })
        let stacks = host.findAll { $0.classes.contains("spar-zstack") }
        #expect(stacks.count == 3)
        #expect(!stacks[0].classes.contains("spar-fill-h"))
        #expect(!stacks[0].classes.contains("spar-fill-v"))
        #expect(stacks[1].classes.contains("spar-fill-h"))
        #expect(!stacks[1].classes.contains("spar-fill-v"))
        #expect(stacks[2].classes.contains("spar-fill-v"))
        #expect(!stacks[2].classes.contains("spar-fill-h"))
    }

    @Test func aSpacerInAZStackMakesNothingFlexible() throws {
        let host = HeadlessHost()
        try host.mount(
            ZStack {
                Text("a")
                Spacer()
            })
        let stack = try #require(host.find(kind: "div"))
        #expect(!stack.classes.contains("spar-fill-h"))
        #expect(!stack.classes.contains("spar-fill-v"))
    }

    // MARK: Overlay and background

    @Test func aBackgroundViewComesBeforeTheBaseAndAnOverlayAfter() throws {
        let host = HeadlessHost()
        try host.mount(
            Text("Base")
                .background(alignment: .topLeading) { Text("Back") }
                .overlay(alignment: .bottomTrailing) { Text("Front") })
        let outer = try #require(host.find(kind: "div"))
        #expect(outer.classes == ["spar-layers", "spar-compress-h"])
        let parts = children(of: outer, in: host)
        #expect(parts.count == 2)
        // The overlay wraps the background's wrapper and a layer after it.
        #expect(parts[0].classes == ["spar-layers", "spar-compress-h"])
        #expect(
            parts[1].classes == [
                "spar-layer", "spar-layer-front", "spar-frame", "spar-frame-bottom-trailing",
            ])
        let inner = children(of: parts[0], in: host)
        #expect(
            inner[0].classes == [
                "spar-layer", "spar-layer-back", "spar-frame", "spar-frame-top-leading",
            ])
        #expect(host.text(of: inner[1]) == "Base")
        #expect(host.warnings.isEmpty)
    }

    @Test func aLayerIsCenteredByDefault() throws {
        let host = HeadlessHost()
        try host.mount(Text("Base").overlay { Text("Dot") })
        let layer = try #require(host.findAll { $0.classes.contains("spar-layer") }.first)
        #expect(layer.classes.contains("spar-frame-center"))
    }

    @Test func theWrapperIsFlexibleWhereTheBaseIs() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("fixed").background { Text("b") }
                Text("wide").frame(maxWidth: .infinity).background { Text("b") }
            })
        let wrappers = host.findAll { $0.classes.contains("spar-layers") }
        #expect(!wrappers[0].classes.contains("spar-fill-h"))
        #expect(wrappers[1].classes.contains("spar-fill-h"))
        #expect(!wrappers[1].classes.contains("spar-fill-v"))
    }

    @Test func aFlexibleLayerDoesNotChangeTheWrapper() throws {
        let host = HeadlessHost()
        try host.mount(
            Text("fixed").overlay {
                Text("big").frame(maxWidth: .infinity, maxHeight: .infinity)
            })
        let wrapper = try #require(host.find(kind: "div"))
        #expect(wrapper.classes == ["spar-layers", "spar-compress-h"])
        let layer = try #require(host.findAll { $0.classes.contains("spar-layer") }.first)
        #expect(!layer.classes.contains("spar-fill-h"))
        #expect(!layer.classes.contains("spar-fill-v"))
    }

    @Test func aWrapperTakesTheClassesOfTheModifiersAboveIt() throws {
        let host = HeadlessHost()
        try host.mount(Text("Base").background { Text("b") }.opacity(0.5))
        let wrapper = try #require(host.find(kind: "div"))
        #expect(wrapper.classes.first == "spar-layers")
        #expect(wrapper.styles["opacity"]?.description == "0.5")
    }

    // MARK: Background styles

    @Test func eachBackgroundStyleIsAClassOnTheFirstElement() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("s").background(.surface)
                Text("e").background(.elevated)
                Text("c").background(.control)
                Text("l").background(.selection)
                Text("a").background(.accent)
                Text("d").background(.destructive)
            })
        let expected = [
            "s": "surface", "e": "elevated", "c": "control", "l": "selection", "a": "accent",
            "d": "destructive",
        ]
        for (text, name) in expected {
            let element = try #require(host.find(text: text))
            #expect(
                element.classes == ["spar-text", "spar-bg-\(name)", "spar-compress-h"], "\(text)")
        }
        #expect(host.warnings.isEmpty)
    }

    @Test func aCategoryBackgroundWrapsOntoSixColors() throws {
        let cases: [(Int, Int)] = [
            (0, 1), (1, 2), (5, 6), (6, 1), (7, 2), (-1, 6), (-6, 1), (-7, 6), (1_000_003, 2),
            (Int.min, 5), (Int.max, 2),
        ]
        for (index, color) in cases {
            let host = HeadlessHost()
            try host.mount(Text("t").background(.category(index)))
            let element = try #require(host.find(text: "t"))
            #expect(
                element.classes == ["spar-text", "spar-bg-category-\(color)", "spar-compress-h"],
                "\(index)")
        }
        #expect(BackgroundStyle.category(6) == .category(0))
        #expect(BackgroundStyle.category(1) != .category(2))
    }

    @Test func aBackgroundStyleAddsNoElement() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").background(.surface))
        #expect(host.findAll { $0.kind == "div" }.isEmpty)
    }

    @Test func aBackgroundStyleGoesOnEachTopLevelElement() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Group2 {
                    Text("a")
                    Text("b")
                }.background(.surface)
            })
        #expect(host.find(text: "a")?.classes.contains("spar-bg-surface") == true)
        #expect(host.find(text: "b")?.classes.contains("spar-bg-surface") == true)
    }

    @Test func changingTheStyleSendsOnlySetClass() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").background(.surface))
        try host.update(Text("a").background(.selection))
        #expect(host.lastOps.count == 1)
        #expect(host.lastOps.first?.hasPrefix("setClass") == true)
    }
}

/// Several views that add no element of their own.
private struct Group2<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View { content }
}
