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

    // MARK: Stepper

    private func buttons(_ host: HeadlessHost) -> (down: HeadlessNode, up: HeadlessNode) {
        let all = host.findAll { $0.classes.contains("spar-stepper-button") }
        return (all[0], all[1])
    }

    @Test func aStepperIsAGroupOfATitleAndTwoButtons() throws {
        let host = HeadlessHost()
        try host.mount(Stepper("Quantity", value: .constant(3)))
        let group = try #require(host.find(role: "group"))
        #expect(group.classes == ["spar-stepper"])
        #expect(attribute(group, "aria-label") == "Quantity")
        #expect(host.text(of: host.find(text: "Quantity")!) == "Quantity")
        let (down, up) = buttons(host)
        #expect(down.kind == "button" && up.kind == "button")
        #expect(attribute(down, "aria-label") == "Decrease Quantity")
        #expect(attribute(up, "aria-label") == "Increase Quantity")
        #expect(host.text(of: down) == "\u{2212}")
        #expect(host.text(of: up) == "+")
        #expect(down.attributes["aria-disabled"] == nil)
        #expect(up.attributes["aria-disabled"] == nil)
    }

    @Test func clicksStepTheValue() throws {
        let value = State(wrappedValue: 5)
        let host = HeadlessHost()
        try host.mount(Stepper("N", value: value.projectedValue, step: 2))
        try host.click(buttons(host).up)
        #expect(value.wrappedValue == 7)
        try host.click(buttons(host).down)
        try host.click(buttons(host).down)
        #expect(value.wrappedValue == 3)
    }

    @Test func twoClicksInOneFrameBothCount() throws {
        let value = State(wrappedValue: 0)
        let host = HeadlessHost()
        try host.mount(Stepper("N", value: value.projectedValue))
        let up = buttons(host).up
        try host.deliverTogether {
            try host.click(up)
            try host.click(up)
        }
        #expect(value.wrappedValue == 2)
    }

    @Test func aStepClampsToTheRange() throws {
        let value = State(wrappedValue: 9)
        let host = HeadlessHost()
        try host.mount(Stepper("N", value: value.projectedValue, in: 0...10, step: 5))
        try host.click(buttons(host).up)
        #expect(value.wrappedValue == 10, "a step larger than the room goes to the bound")
        value.wrappedValue = 3
        try host.click(buttons(host).down)
        #expect(value.wrappedValue == 0)
    }

    @Test func aBoundButtonIsAriaDisabledAndIgnoresTheClick() throws {
        struct Counter: View {
            @State var value = 1
            var body: some View { Stepper("N", value: $value, in: 0...1) }
        }
        let host = HeadlessHost()
        try host.mount(Counter())
        #expect(attribute(buttons(host).up, "aria-disabled") == "true")
        #expect(buttons(host).up.attributes["disabled"] == nil, "a focused button keeps its focus")
        #expect(buttons(host).down.attributes["aria-disabled"] == nil)
        try host.click(buttons(host).up)
        try host.flushUpdates()
        #expect(host.find(text: "N") != nil)
        try host.click(buttons(host).down)
        try host.flushUpdates()
        #expect(attribute(buttons(host).down, "aria-disabled") == "true")
        #expect(attribute(buttons(host).up, "aria-disabled") == nil)
    }

    @Test func aDecimalStepIsExact() throws {
        let value = State(wrappedValue: Decimal(string: "0.1")!)
        let host = HeadlessHost()
        try host.mount(
            Stepper("Rate", value: value.projectedValue, step: Decimal(string: "0.1")!))
        for _ in 0..<2 { try host.click(buttons(host).up) }
        #expect(value.wrappedValue == Decimal(string: "0.3")!)
    }

    @Test func aDisabledStepperDisablesItsButtons() throws {
        let host = HeadlessHost()
        try host.mount(Stepper("N", value: .constant(1)).disabled(true))
        let (down, up) = buttons(host)
        #expect(down.attributes["disabled"] != nil && up.attributes["disabled"] != nil)
    }

    @Test func aStepThatIsNotPositiveWarnsAndDoesNothing() throws {
        let value = State(wrappedValue: 1)
        let host = HeadlessHost()
        try host.mount(Stepper("N", value: value.projectedValue, step: 0))
        #expect(host.warnings.count == 1)
        #expect(attribute(buttons(host).up, "aria-disabled") == "true")
        try host.click(buttons(host).up)
        #expect(value.wrappedValue == 1)
    }

    @Test func aStepperTakesAnAccessibilityLabel() throws {
        let host = HeadlessHost()
        try host.mount(Stepper("N", value: .constant(1)).accessibilityLabel("Count"))
        #expect(attribute(host.find(role: "group"), "aria-label") == "Count")
    }

    // MARK: ProgressView

    @Test func aDeterminateBarHasValuesAndAFill() throws {
        let host = HeadlessHost()
        try host.mount(ProgressView("Upload", value: 40, total: 100))
        let bar = try #require(host.find(role: "progressbar"))
        #expect(bar.classes == ["spar-progress", "spar-progress-linear", "spar-fill-h"])
        #expect(attribute(bar, "aria-label") == "Upload")
        #expect(attribute(bar, "aria-valuemin") == "0")
        #expect(attribute(bar, "aria-valuemax") == "100")
        #expect(attribute(bar, "aria-valuenow") == "40")
        #expect(bar.styles["--spar-progress"]?.description == "40")
        #expect(host.find(text: "Upload")?.classes == ["spar-progress-title"])
        #expect(host.findAll { $0.classes == ["spar-progress-fill"] }.count == 1)
        #expect(host.warnings.isEmpty)
    }

    @Test func theFillTakesTheFractionOfTheTotal() throws {
        let host = HeadlessHost()
        try host.mount(ProgressView(value: 1, total: 3).progressViewStyle(.linear))
        let bar = try #require(host.find(role: "progressbar"))
        #expect(bar.styles["--spar-progress"]?.description == "33.33")
        #expect(bar.attributes["aria-label"] == nil)
    }

    @Test func changingTheValueSendsOnlyTheNewValue() throws {
        let host = HeadlessHost()
        try host.mount(ProgressView(value: 0.25))
        try host.update(ProgressView(value: 0.5))
        let node = try #require(host.find(role: "progressbar")).id
        #expect(
            host.lastOps == [
                "setProp \(node.rawValue) \"aria-valuenow\"=\"0.5\"",
                "setStyle \(node.rawValue) \"--spar-progress\"=\"50\"",
            ])
    }

    @Test func anIndeterminateViewHasNoValue() throws {
        let host = HeadlessHost()
        try host.mount(ProgressView("Loading"))
        let bar = try #require(host.find(role: "progressbar"))
        #expect(bar.attributes["aria-valuenow"] == nil)
        #expect(bar.styles["--spar-progress"] == nil)
        #expect(bar.classes.contains("spar-progress-indeterminate"))
    }

    @Test func automaticIsCircularWhileIndeterminateAndLinearOtherwise() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                ProgressView("Wait")
                ProgressView("Done", value: 0.5)
            })
        let bars = host.findAll { $0.attributes["role"]?.description == "progressbar" }
        #expect(bars[0].classes.contains("spar-progress-circular"))
        #expect(bars[1].classes.contains("spar-progress-linear"))
    }

    @Test func aCircularViewDrawsTwoCirclesWithPathLength() throws {
        let host = HeadlessHost()
        try host.mount(ProgressView("Sync", value: 0.5).progressViewStyle(.circular))
        let bar = try #require(host.find(role: "progressbar"))
        #expect(bar.classes == ["spar-progress", "spar-progress-circular"])
        let svg = try #require(host.find(kind: "svg"))
        #expect(attribute(svg, "viewBox") == "0 0 24 24")
        let circles = host.findAll { $0.kind == "svg:circle" }
        #expect(circles.count == 2)
        #expect(circles.allSatisfy { attribute($0, "r") == "10" })
        #expect(attribute(circles[1], "pathLength") == "100")
        #expect(host.find(text: "Sync") != nil)
    }

    @Test func theNearestProgressStyleWins() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                ProgressView(value: 0.5).progressViewStyle(.linear)
                ProgressView(value: 0.5)
            }.progressViewStyle(.circular))
        let bars = host.findAll { $0.attributes["role"]?.description == "progressbar" }
        #expect(bars[0].classes.contains("spar-progress-linear"))
        #expect(bars[1].classes.contains("spar-progress-circular"))
    }

    @Test func aValueOutsideTheRangeIsClampedWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                ProgressView("High", value: 1.5)
                ProgressView("Low", value: -1)
            })
        let bars = host.findAll { $0.attributes["role"]?.description == "progressbar" }
        #expect(attribute(bars[0], "aria-valuenow") == "1")
        #expect(attribute(bars[1], "aria-valuenow") == "0")
        #expect(host.warnings.count == 2)
    }

    @Test func aTotalThatIsNotPositiveIsIndeterminateWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(ProgressView(value: 1, total: 0))
        let bar = try #require(host.find(role: "progressbar"))
        #expect(bar.attributes["aria-valuenow"] == nil)
        #expect(bar.classes.contains("spar-progress-indeterminate"))
        #expect(host.warnings.count == 1)
    }

    @Test func aProgressViewTakesAnAccessibilityValue() throws {
        let host = HeadlessHost()
        try host.mount(
            ProgressView("Steps", value: 3, total: 10).accessibilityValue("3 of 10 steps"))
        let bar = try #require(host.find(role: "progressbar"))
        #expect(attribute(bar, "aria-valuetext") == "3 of 10 steps")
        #expect(host.warnings.isEmpty)
    }
}
