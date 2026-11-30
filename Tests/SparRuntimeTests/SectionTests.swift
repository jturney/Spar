import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Suite struct SectionTests {
    @Test func aSectionIsALeadingStackOfHeaderContentAndFooter() throws {
        let host = HeadlessHost()
        try host.mount(
            Section {
                Text("Body")
            } header: {
                Text("Head")
            } footer: {
                Text("Foot")
            })
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.classes.starts(with: ["spar-vstack", "spar-align-leading", "spar-section"]))
        let children = stack.children.compactMap { host.tree.nodes[$0] }
        #expect(children.map { host.text(of: $0) } == ["Head", "Body", "Foot"])
        #expect(children[0].classes.contains("spar-font-headline"))
        #expect(!children[1].classes.contains("spar-font-headline"))
        #expect(!children[1].classes.contains("spar-font-caption"))
        #expect(children[2].classes.contains("spar-font-caption"))
        #expect(host.warnings.isEmpty)
    }

    @Test func aStringTitleNamesTheGroup() throws {
        let host = HeadlessHost()
        try host.mount(Section("Profile") { Text("Body") })
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.attributes["aria-label"]?.description == "Profile")
        #expect(stack.attributes["role"]?.description == "group")
        #expect(host.find(text: "Profile")?.classes.contains("spar-font-headline") == true)
        #expect(host.warnings.isEmpty)
    }

    @Test func aViewHeaderLeavesTheSectionWithoutARoleOrLabel() throws {
        let host = HeadlessHost()
        try host.mount(
            Section {
                Text("Body")
            } header: {
                Text("Head")
            })
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.attributes["role"] == nil)
        #expect(stack.attributes["aria-label"] == nil)
    }

    @Test func aSectionWithoutHeaderOrFooterHoldsOnlyItsContent() throws {
        let host = HeadlessHost()
        try host.mount(Section { Text("Body") })
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.children.count == 1)
        #expect(host.warnings.isEmpty)
    }

    @Test func aFooterAloneAndATitleWithAFooterAreBuilt() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Section {
                    Text("A body")
                } footer: {
                    Text("A foot")
                }
                Section("B") {
                    Text("B body")
                } footer: {
                    Text("B foot")
                }
            })
        #expect(host.find(text: "A foot")?.classes.contains("spar-font-caption") == true)
        #expect(host.find(text: "B foot")?.classes.contains("spar-font-caption") == true)
        #expect(host.find(text: "B")?.classes.contains("spar-font-headline") == true)
        #expect(host.warnings.isEmpty)
    }

    @Test func everySectionCarriesTheClassThatSpacesItFromTheOneBefore() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Section("One") { Text("a") }
                Section("Two") { Text("b") }
            })
        #expect(host.findAll { $0.classes.contains("spar-section") }.count == 2)
    }

    @Test func aLabelModifierOnASectionReplacesItsTitleAsTheName() throws {
        let host = HeadlessHost()
        try host.mount(Section("Profile") { Text("Body") }.accessibilityLabel("Your profile"))
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.attributes["aria-label"]?.description == "Your profile")
    }
}
