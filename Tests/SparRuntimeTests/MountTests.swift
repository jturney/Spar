import SparCore
import SparHeadless
import Testing

@MainActor
@Suite struct MountTests {
    struct Form: View {
        @State var enabled = true
        @State var name = "Ada"

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Profile").font(.title)
                Toggle("Enabled", isOn: $enabled)
                TextField("Name", text: $name)
                HStack {
                    Spacer(minLength: 8)
                    Button("Save") {}
                }
            }
        }
    }

    @Test func initialMountBuildsTheExpectedTree() throws {
        let host = HeadlessHost()
        try host.mount(Form())
        #expect(
            host.markup
                == #"<div class="spar-vstack spar-align-leading spar-fill-h spar-compress-h" style="gap:12px">"#
                + #"<span class="spar-text spar-font-title spar-compress-h">Profile</span>"#
                + #"<button class="spar-toggle" aria-checked="true" role="switch" type="button">Enabled</button>"#
                + #"<input class="spar-textfield spar-fill-h" aria-label="Name" autocomplete="off" placeholder="Name" type="text"></input>"#
                + #"<div class="spar-hstack spar-align-center spar-fill-h">"#
                + #"<div class="spar-spacer" style="--spar-min-length:8px"></div>"#
                + #"<button class="spar-button" type="button"><span class="spar-text spar-compress-h">Save</span></button>"#
                + "</div></div>")
        #expect(host.find(kind: "input")?.inputValue == "Ada")
        #expect(host.frames.count == 1)
        #expect(host.warnings.isEmpty)
    }

    @Test func aSubtreeIsAssembledBeforeItIsAttached() throws {
        let host = HeadlessHost()
        try host.mount(VStack { Text("a") })
        #expect(
            host.lastOps == [
                "listen 1 \"popstate\"",
                "create 2 \"div\"",
                "create 3 \"span\"",
                "createText 4 \"a\"",
                "insert 4 into 3 before 0",
                "setClass 3 \"spar-text spar-compress-h\"",
                "insert 3 into 2 before 0",
                "setClass 2 \"spar-vstack spar-align-center spar-compress-h\"",
                "insert 2 into 1 before 0",
            ])
    }

    @Test func fragmentsContributeTheirElementsInOrder() throws {
        struct Row: View {
            var body: some View {
                Text("a")
                Text("b")
            }
        }
        let host = HeadlessHost()
        try host.mount(
            HStack {
                Row()
                EmptyView()
                Text?.none
                Row()
            })
        #expect(host.find(kind: "div").map { host.text(of: $0) } == "abab")
    }

    @Test func buttonsAndTogglesRunTheirActions() throws {
        let host = HeadlessHost()
        let taps = State(wrappedValue: 0)
        try host.mount(Button("Tap") { taps.wrappedValue += 1 })
        try host.click(host.find(kind: "button"))
        try host.click(host.find(kind: "button"))
        #expect(taps.wrappedValue == 2)

        let isOn = State(wrappedValue: false)
        try host.mount(Toggle("Dark mode", isOn: isOn.projectedValue))
        try host.click(host.find(role: "switch"))
        #expect(isOn.wrappedValue)
    }

    @Test func typingWritesTheBindingWithoutEchoingTheValue() throws {
        let name = State(wrappedValue: "")
        let host = HeadlessHost()
        try host.mount(TextField("Name", text: name.projectedValue))
        try host.type("Grace", into: host.find(kind: "input"))
        #expect(name.wrappedValue == "Grace")
        let framesBefore = host.frames.count
        try host.update(TextField("Name", text: name.projectedValue))
        #expect(host.frames.count == framesBefore, "the renderer already shows the typed value")
    }

    @Test func customModifiersRenderTheirContentInPlace() throws {
        struct Card: ViewModifier {
            func body(content: Content) -> some View {
                VStack(spacing: 4) {
                    Text("Card")
                    content
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Text("inside").modifier(Card()))
        #expect(
            host.markup
                == #"<div class="spar-vstack spar-align-center spar-compress-h" style="gap:4px">"#
                + #"<span class="spar-text spar-compress-h">Card</span><span class="spar-text spar-compress-h">inside</span></div>"#
        )
    }

    @Test func builtInModifiersApplyToEveryTopLevelElement() throws {
        struct Pair: View {
            var body: some View {
                Text("a")
                Spacer()
            }
        }
        let host = HeadlessHost()
        try host.mount(VStack { Pair().font(.caption.monospacedDigit()) })
        #expect(
            host.findAll { $0.classes.contains("spar-font-caption") }.map(\.kind) == [
                "span", "div",
            ])
        #expect(host.findAll { $0.classes.contains("spar-tabular-nums") }.count == 2)
        #expect(host.find(kind: "div")?.classes.contains("spar-font-caption") == false)
    }

    @Test func aGroupBoxIsOneSurfaceWithItsLabelFirstInTheHeadlineFont() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                GroupBox("Accounts") {
                    Text("Checking")
                    Divider()
                    Text("Reserve")
                }
                GroupBox { Text("Unlabelled") }
            })
        let boxes = host.findAll { $0.classes.contains("spar-groupbox") }
        #expect(boxes.count == 2)
        let box = try #require(boxes.first)
        #expect(box.classes.contains("spar-vstack"))
        #expect(box.classes.contains("spar-align-leading"))
        let children = box.children.compactMap { host.tree.nodes[$0] }
        #expect(children.map { host.text(of: $0) } == ["Accounts", "Checking", "", "Reserve"])
        #expect(children.first?.classes.contains("spar-font-headline") == true)
        #expect(children[2].classes.contains("spar-divider"))
        // Without a label, the content is all there is.
        #expect(boxes.last.map { host.text(of: $0) } == "Unlabelled")
    }

    @Test func foregroundStylesNameTheirTokensClass() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("Since last month").foregroundStyle(.secondary)
                Text("↑ $504").foregroundStyle(.positive)
                Text("↓ $12").foregroundStyle(.negative)
                Text("Total").foregroundStyle(.primary)
            })
        for (text, style) in [
            ("Since last month", "secondary"), ("↑ $504", "positive"), ("↓ $12", "negative"),
            ("Total", "primary"),
        ] {
            let element = try #require(host.find(text: text))
            #expect(element.classes.contains("spar-foreground-\(style)"), "\(text)")
        }
    }
}
