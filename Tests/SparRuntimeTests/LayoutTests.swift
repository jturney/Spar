import SparCore
import SparHeadless
import Testing

extension HeadlessNode {
    /// The class list as the `class` attribute shows it.
    fileprivate var classText: String { classes.joined(separator: " ") }
    /// The inline styles as text.
    fileprivate var styleText: [String: String] { styles.mapValues(\.description) }
}

@MainActor
@Suite struct LayoutModifierTests {
    @Test func paddingWrapsItsContentWithLogicalEdges() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").padding())
        #expect(
            host.markup
                == #"<div class="spar-padding spar-compress-h" style="padding-block-end:var(--spar-space-4);"#
                + #"padding-block-start:var(--spar-space-4);padding-inline-end:var(--spar-space-4);"#
                + #"padding-inline-start:var(--spar-space-4)">"#
                + #"<span class="spar-text spar-compress-h">a</span></div>"#)
        try host.update(Text("a").padding(.horizontal, 10))
        #expect(
            host.markup
                == #"<div class="spar-padding spar-compress-h" style="padding-inline-end:10px;padding-inline-start:10px">"#
                + #"<span class="spar-text spar-compress-h">a</span></div>"#)
    }

    @Test func aFixedFrameSetsItsSizeAndAlignment() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").frame(width: 100, height: 40.5, alignment: .bottomTrailing))
        #expect(
            host.markup
                == #"<div class="spar-frame spar-frame-bottom-trailing spar-sized-h" style="height:40.5px;width:100px">"#
                + #"<span class="spar-text spar-compress-h">a</span></div>"#)
    }

    @Test func aMaximumMakesAFrameFillUpToIt() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").frame(maxWidth: .infinity))
        #expect(
            host.find(kind: "div")?.classText
                == "spar-frame spar-frame-center spar-fill-h spar-compress-h")
        #expect(host.find(kind: "div")?.styleText == [:])
        try host.update(Text("a").frame(minWidth: 50, maxWidth: 200, alignment: .leading))
        #expect(
            host.find(kind: "div")?.classText
                == "spar-frame spar-frame-leading spar-capped-h spar-fill-h spar-compress-h")
        #expect(host.find(kind: "div")?.styleText == ["min-width": "50px", "max-width": "200px"])
    }

    @Test func impossibleSizesAreReportedAndIgnored() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("a").frame(width: -1, height: 10)
                Text("b").frame(minWidth: 30, maxWidth: 20)
                Text("c").padding(.nan)
            })
        #expect(
            host.warnings == [
                "frame width of -1.0 is not a finite, non-negative length; ignoring the width",
                "frame minimum width 30.0 is above its maximum 20.0; ignoring the width",
                "padding of nan is not a finite, non-negative length; ignoring it",
            ])
        let frames = host.findAll { $0.classText.hasPrefix("spar-frame") }
        #expect(frames.map(\.styleText) == [["height": "10px"], [:]])
        #expect(
            host.findAll { $0.classText == "spar-padding spar-compress-h" }.first?.styleText == [:])
    }

    @Test func anInactiveConditionalLayoutModifierKeepsAnEmptyWrapper() throws {
        struct Screen: View {
            let isOn: Bool

            var body: some View {
                Text("a").modifier(PaddingModifier(edges: .all, length: 8), when: isOn)
            }
        }
        let host = HeadlessHost()
        try host.mount(Screen(isOn: false))
        #expect(
            host.markup
                == #"<div class="spar-padding spar-compress-h"><span class="spar-text spar-compress-h">a</span></div>"#
        )
        try host.update(Screen(isOn: true))
        #expect(host.lastOps.count == 4, "only the four padding styles change")
    }
}

@MainActor
@Suite struct FlexibilityTests {
    private func classes(_ host: HeadlessHost, _ prefix: String) -> [String] {
        host.findAll { $0.classText.hasPrefix(prefix) }.map(\.classText)
    }

    @Test func aSpacerMakesEveryContainerUpToTheRootFlexible() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                HStack {
                    Text("title")
                    Spacer()
                    Text("action")
                }
                .padding()
            })
        #expect(
            classes(host, "spar-vstack") == [
                "spar-vstack spar-align-center spar-fill-h spar-compress-h"
            ])
        #expect(classes(host, "spar-padding") == ["spar-padding spar-fill-h spar-compress-h"])
        #expect(
            classes(host, "spar-hstack") == [
                "spar-hstack spar-align-center spar-fill-h spar-compress-h"
            ])
        #expect(classes(host, "spar-spacer") == ["spar-spacer"])
        #expect(
            classes(host, "spar-text") == [
                "spar-text spar-compress-h", "spar-text spar-compress-h",
            ])
    }

    @Test func aSpacerCountsOnlyAlongItsStacksAxis() throws {
        let host = HeadlessHost()
        try host.mount(HStack { VStack { Spacer() } })
        #expect(classes(host, "spar-vstack") == ["spar-vstack spar-align-center spar-fill-v"])
        #expect(classes(host, "spar-hstack") == ["spar-hstack spar-align-center spar-fill-v"])
    }

    @Test func aFixedSizeStopsFlexibilityOnThatAxisOnly() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                HStack {
                    VStack { Spacer() }; Spacer()
                }.frame(width: 100)
            })
        #expect(
            classes(host, "spar-frame") == ["spar-frame spar-frame-center spar-sized-h spar-fill-v"]
        )
        #expect(classes(host, "spar-vstack").first == "spar-vstack spar-align-center spar-fill-v")
    }

    @Test func aFlexibleLabelMakesItsButtonFlexible() throws {
        let host = HeadlessHost()
        try host.mount(Button(action: {}) { Text("Save").frame(maxWidth: .infinity) })
        #expect(host.find(kind: "button")?.classText == "spar-button spar-fill-h")
    }

    @Test func flexibilityFollowsChangesWithOneClassChangePerElement() throws {
        struct Screen: View {
            @State private var showSpacer = false

            var body: some View {
                VStack {
                    HStack {
                        Text("title")
                        if showSpacer {
                            Spacer()
                        }
                    }
                    Text("fixed").padding()
                    Button("Toggle") { showSpacer.toggle() }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Screen())
        #expect(classes(host, "spar-vstack") == ["spar-vstack spar-align-center spar-compress-h"])

        try host.click(host.find(text: "Toggle"))
        let stack = try #require(host.find(kind: "div"))
        let row = try #require(host.findAll { $0.classText.hasPrefix("spar-hstack") }.first)
        let spacer = try #require(host.findAll { $0.classText == "spar-spacer" }.first)
        #expect(
            host.lastOps.filter { $0.hasPrefix("setClass") } == [
                "setClass \(spacer.id.rawValue) \"spar-spacer\"",
                "setClass \(row.id.rawValue) \"spar-hstack spar-align-center spar-fill-h spar-compress-h\"",
                "setClass \(stack.id.rawValue) \"spar-vstack spar-align-center spar-fill-h spar-compress-h\"",
            ])
        #expect(
            classes(host, "spar-padding") == ["spar-padding spar-compress-h"],
            "siblings are untouched")

        try host.click(host.find(text: "Toggle"))
        #expect(classes(host, "spar-vstack") == ["spar-vstack spar-align-center spar-compress-h"])
        #expect(classes(host, "spar-hstack") == ["spar-hstack spar-align-center spar-compress-h"])
        #expect(host.lastOps.filter { $0.hasPrefix("setClass") }.count == 2)
    }

    @Test func aChangeThatLeavesFlexibilityAloneSendsNoClassChange() throws {
        struct Screen: View {
            @State private var count = 1

            var body: some View {
                VStack {
                    HStack {
                        ForEach(Array(0..<count), id: \.self) { _ in Spacer() }
                    }
                    Button("More") { count += 1 }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Screen())
        try host.click(host.find(text: "More"))
        #expect(host.lastOps.allSatisfy { !$0.hasPrefix("setClass") || $0.contains("spar-spacer") })
    }

    @Test func movingContentIntoAConditionalWrapperUpdatesBothParents() throws {
        struct Card: ViewModifier {
            func body(content: Content) -> some View {
                HStack { content }
            }
        }
        struct Screen: View {
            @State private var isOn = false

            var body: some View {
                VStack {
                    Spacer().modifier(Card(), when: isOn)
                    Button("Switch") { isOn.toggle() }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Screen())
        #expect(classes(host, "spar-vstack") == ["spar-vstack spar-align-center spar-fill-v"])
        try host.click(host.find(text: "Switch"))
        // In the card's HStack, the Spacer is horizontal, so the stacks become horizontally
        // flexible instead.
        #expect(classes(host, "spar-hstack") == ["spar-hstack spar-align-center spar-fill-h"])
        #expect(classes(host, "spar-vstack") == ["spar-vstack spar-align-center spar-fill-h"])
        try host.click(host.find(text: "Switch"))
        #expect(classes(host, "spar-vstack") == ["spar-vstack spar-align-center spar-fill-v"])
    }
}
