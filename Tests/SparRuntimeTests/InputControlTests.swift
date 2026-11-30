import Foundation
import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Suite struct InputControlTests {
    private func attribute(_ node: HeadlessNode?, _ name: String) -> String? {
        node?.attributes[name]?.description
    }

    // MARK: Toggle style

    @Test func aToggleIsASwitchByDefault() throws {
        let host = HeadlessHost()
        try host.mount(Toggle("Wi-Fi", isOn: .constant(true)))
        let toggle = try #require(host.find(role: "switch"))
        #expect(toggle.classes == ["spar-toggle"])
        #expect(attribute(toggle, "aria-checked") == "true")
    }

    @Test func aCheckboxToggleHasTheCheckboxRoleAndClass() throws {
        let isOn = State(wrappedValue: false)
        let host = HeadlessHost()
        try host.mount(Toggle("Agree", isOn: isOn.projectedValue).toggleStyle(.checkbox))
        #expect(host.find(role: "switch") == nil)
        let toggle = try #require(host.find(role: "checkbox"))
        #expect(toggle.kind == "button")
        #expect(toggle.classes == ["spar-toggle", "spar-toggle-checkbox"])
        #expect(attribute(toggle, "type") == "button")
        #expect(attribute(toggle, "aria-checked") == "false")
        #expect(host.text(of: toggle) == "Agree")

        try host.click(toggle)
        #expect(isOn.wrappedValue)
    }

    @Test func clickingACheckboxUpdatesAriaChecked() throws {
        struct Form: View {
            @State var agreed = false
            var body: some View {
                Toggle("Agree", isOn: $agreed).toggleStyle(.checkbox)
            }
        }
        let host = HeadlessHost()
        try host.mount(Form())
        try host.click(host.find(role: "checkbox"))
        try host.flushUpdates()
        #expect(attribute(host.find(role: "checkbox"), "aria-checked") == "true")
    }

    @Test func aDisabledCheckboxIsDisabled() throws {
        let host = HeadlessHost()
        try host.mount(
            Toggle("Agree", isOn: .constant(false)).toggleStyle(.checkbox).disabled(true))
        #expect(host.find(role: "checkbox")?.attributes["disabled"] != nil)
    }

    @Test func theNearestToggleStyleWins() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Toggle("A", isOn: .constant(true)).toggleStyle(.switch)
                Toggle("B", isOn: .constant(true))
                Toggle("C", isOn: .constant(true)).toggleStyle(.switch).toggleStyle(.checkbox)
            }.toggleStyle(.checkbox))
        let roles = host.findAll { $0.classes.contains("spar-toggle") }.map {
            attribute($0, "role")
        }
        #expect(roles == ["switch", "checkbox", "switch"])
    }

    @Test func theStyleReachesToggleThroughCompositeViews() throws {
        struct Row: View {
            var body: some View { Toggle("In a row", isOn: .constant(false)) }
        }
        let host = HeadlessHost()
        try host.mount(Row().toggleStyle(.checkbox))
        #expect(host.find(role: "checkbox") != nil)
    }

    @Test func changingTheStyleChangesTheRole() throws {
        struct Settings: View {
            var checkbox: Bool
            var body: some View {
                Toggle("Opt in", isOn: .constant(true)).toggleStyle(checkbox ? .checkbox : .switch)
            }
        }
        let host = HeadlessHost()
        try host.mount(Settings(checkbox: false))
        #expect(host.find(role: "switch") != nil)
        try host.update(Settings(checkbox: true))
        #expect(host.find(role: "checkbox") != nil)
        #expect(host.find(role: "switch") == nil)
    }

    @Test func aToggleInAMenuIgnoresTheStyle() throws {
        let host = HeadlessHost()
        try host.mount(
            Menu("View") {
                Toggle("Show grid", isOn: .constant(true))
            }.toggleStyle(.checkbox))
        #expect(host.find(role: "checkbox") == nil)
        #expect(host.warnings.isEmpty)
    }

    // MARK: Control size

    @Test func controlSizeAddsAClass() throws {
        let host = HeadlessHost()
        try host.mount(
            HStack {
                Button("S") {}.controlSize(.small)
                Button("L") {}.controlSize(.large)
                Button("R") {}.controlSize(.regular)
            })
        let sizes = host.findAll { $0.kind == "button" }.map { $0.classes.last }
        #expect(
            sizes == [
                "spar-control-size-small", "spar-control-size-large", "spar-control-size-regular",
            ])
    }

    @Test func theNearestControlSizeWins() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Button("In") {}.controlSize(.small)
                Button("Out") {}
            }.controlSize(.large))
        // The outer size is on the stack; the inner one is on its own button, below it.
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.classes.contains("spar-control-size-large"))
        let buttons = host.findAll { $0.kind == "button" }
        #expect(buttons[0].classes.last == "spar-control-size-small")
        #expect(buttons[1].classes.allSatisfy { !$0.hasPrefix("spar-control-size-") })
    }
}
