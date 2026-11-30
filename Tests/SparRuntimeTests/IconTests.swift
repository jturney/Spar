import SparCore
import SparHeadless
import Testing

@MainActor
@Suite struct IconTests {
    @Test func anIconIsADecorativeSvgThatUsesItsSymbol() throws {
        let host = HeadlessHost()
        try host.mount(Icon(.gear))
        let icon = try #require(host.find(kind: "svg"))
        #expect(icon.classes == ["spar-icon"])
        #expect(icon.attributes["viewBox"] == .string("0 0 24 24"))
        #expect(icon.attributes["aria-hidden"] == .string("true"))
        #expect(icon.attributes["role"] == nil)
        #expect(icon.attributes["aria-label"] == nil)
        let use = try #require(host.find(kind: "svg:use"))
        #expect(use.attributes["href"] == .string("#spar-icon-gear"))
    }

    @Test func aLabelledIconIsAnImageWithThatName() throws {
        let host = HeadlessHost()
        try host.mount(Icon(.warning, label: "Warning"))
        let icon = try #require(host.find(kind: "svg"))
        #expect(icon.attributes["role"] == .string("img"))
        #expect(icon.attributes["aria-label"] == .string("Warning"))
        #expect(icon.attributes["aria-hidden"] == nil)
    }

    @Test func aDirectionalIconCarriesTheMirroringClass() throws {
        let host = HeadlessHost()
        try host.mount(
            HStack {
                Icon(.chevronRight)
                Icon(.plus)
            })
        let icons = host.findAll { $0.kind == "svg" }
        #expect(icons.map(\.classes) == [["spar-icon", "spar-icon-directional"], ["spar-icon"]])
    }

    @Test func iconNamesHaveTheirSymbolIds() {
        #expect(IconName.chevronRight.id == "chevron-right")
        #expect(IconName.chevronRight.isDirectional)
        #expect(!IconName.gear.isDirectional)
        #expect(Set([IconName.gear, .plus]).count == 2)
    }
}

@MainActor
@Suite struct LabelTests {
    private func part(_ host: HeadlessHost, _ name: String) -> HeadlessNode? {
        host.findAll { $0.classes.contains(name) }.first
    }

    @Test func aLabelIsAnIconThenATitleInARow() throws {
        let host = HeadlessHost()
        try host.mount(Label("Settings", icon: .gear))
        let row = try #require(host.find(kind: "div"))
        #expect(row.classes.contains("spar-hstack"))
        let icon = part(host, "spar-label-icon")
        let title = part(host, "spar-label-title")
        #expect(icon?.attributes["aria-hidden"] == .string("true"))
        #expect(title?.attributes["aria-hidden"] == nil)
        #expect(title?.classes.contains("spar-visually-hidden") == false)
        #expect(host.find(text: "Settings") != nil)
        let order = host.findAll {
            $0.classes.contains("spar-label-icon") || $0.classes.contains("spar-label-title")
        }
        #expect(order.map { $0.classes.first } == ["spar-label-icon", "spar-label-title"])
    }

    @Test func iconOnlyKeepsTheTitleForAssistiveTechnology() throws {
        let host = HeadlessHost()
        try host.mount(Label("Settings", icon: .gear).labelStyle(.iconOnly))
        #expect(part(host, "spar-label-icon") != nil)
        #expect(part(host, "spar-label-title")?.classes.contains("spar-visually-hidden") == true)
        #expect(host.find(text: "Settings") != nil, "the title is still on the page")
    }

    @Test func titleOnlyLeavesTheIconOut() throws {
        let host = HeadlessHost()
        try host.mount(Label("Settings", icon: .gear).labelStyle(.titleOnly))
        #expect(part(host, "spar-label-icon") == nil)
        #expect(part(host, "spar-label-title")?.classes.contains("spar-visually-hidden") == false)
        #expect(host.find(kind: "svg") == nil)
    }

    @Test func theStyleReachesEveryLabelInASubtreeAndChangesWithIt() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Label("One", icon: .plus)
                Label("Two", icon: .minus)
            }.labelStyle(.iconOnly))
        #expect(host.findAll { $0.classes.contains("spar-visually-hidden") }.count == 2)
        try host.update(
            VStack {
                Label("One", icon: .plus)
                Label("Two", icon: .minus)
            }.labelStyle(.titleAndIcon))
        #expect(host.findAll { $0.classes.contains("spar-visually-hidden") }.isEmpty)
    }

    @Test func aLabelTakesAnyTitleAndIconViews() throws {
        let host = HeadlessHost()
        try host.mount(
            Label(
                title: { Text("Custom") },
                icon: { Icon(.star, label: "Starred") }))
        #expect(host.find(text: "Custom") != nil)
        #expect(host.find(role: "img") != nil)
    }

    @Test func aLabelInAButtonNamesIt() throws {
        let host = HeadlessHost()
        try host.mount(Button(action: {}) { Label("Save", icon: .save) }.labelStyle(.iconOnly))
        let button = try #require(host.find(kind: "button"))
        #expect(host.text(of: button) == "Save")
    }
}
