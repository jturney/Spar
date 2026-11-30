import Observation
import SparCore
import SparHeadless
import Testing

@testable import SparRuntime

private enum Plan: String, CaseIterable, Hashable {
    case free, team, legacy

    var title: String { rawValue.capitalized }
}

@MainActor
@Observable
private final class PickerModel {
    var plan = Plan.free
    var owner: Plan?
}

/// A picker over a model, so a choice re-renders it.
private struct ModelPicker: View {
    let model: PickerModel
    var style = PickerStyle.menu

    var body: some View {
        Picker("Plan", selection: Bindable(model).plan, options: Plan.allCases) {
            PickerOption($0.title)
        }.pickerStyle(style)
    }
}

private struct OwnerPicker: View {
    let model: PickerModel

    var body: some View {
        Picker(
            "Owner", selection: Bindable(model).owner, options: Plan.allCases,
            placeholder: "Choose an owner", clearTitle: "None"
        ) { PickerOption($0.title) }
    }
}

@MainActor
@Suite struct PickerTests {
    private func attribute(_ node: HeadlessNode?, _ name: String) -> String? {
        node?.attributes[name]?.description
    }

    private func items(_ host: HeadlessHost) -> [HeadlessNode] {
        host.findAll { attribute($0, "role") == "menuitemradio" }
    }

    private func radios(_ host: HeadlessHost) -> [HeadlessNode] {
        host.findAll { attribute($0, "role") == "radio" }
    }

    private func placeholder(_ host: HeadlessHost) -> String? {
        host.findAll { $0.classes.contains("spar-picker-placeholder") }.first.map {
            host.text(of: $0)
        }
    }

    private func button(_ host: HeadlessHost) -> HeadlessNode? {
        host.findAll { $0.classes.contains("spar-picker-button") }.first
    }

    // MARK: Menu style

    @Test func aMenuPickerIsAFieldButtonAndARadioMenu() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: .constant(Plan.team), options: Plan.allCases) {
                PickerOption($0.title)
            })
        let button = try #require(button(host))
        #expect(button.kind == "button")
        #expect(button.classes == ["spar-picker-button"])
        #expect(attribute(button, "aria-haspopup") == "menu")
        #expect(attribute(button, "aria-expanded") == "false")
        #expect(attribute(button, "aria-label") == "Plan: Team")
        #expect(host.findAll { $0.classes.contains("spar-picker-value") }.count == 1)
        let sizers = host.findAll { $0.classes.contains("spar-picker-sizer") }
        #expect(sizers.map { host.text(of: $0) } == ["Free", "Team", "Legacy"])
        #expect(sizers.allSatisfy { attribute($0, "aria-hidden") == "true" })

        let menu = try #require(host.find(role: "menu"))
        #expect(menu.classes == ["spar-menu"])
        #expect(items(host).map { host.text(of: $0) } == ["Free", "Team", "Legacy"])
        #expect(items(host).map { attribute($0, "aria-checked") } == ["false", "true", "false"])
        #expect(host.warnings.isEmpty)
    }

    @Test func choosingAnItemWritesTheBinding() async throws {
        let model = PickerModel()
        let host = HeadlessHost()
        try host.mount(ModelPicker(model: model))
        try host.click(items(host)[1])
        #expect(model.plan == .team)
        try await host.settle()
        #expect(items(host).map { attribute($0, "aria-checked") } == ["false", "true", "false"])
        #expect(attribute(button(host), "aria-label") == "Plan: Team")
    }

    @Test func aDisabledOptionIsUnavailableAndItsClickDoesNothing() throws {
        let plan = State(wrappedValue: Plan.free)
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: plan.projectedValue, options: Plan.allCases) {
                PickerOption($0.title, isEnabled: $0 != .legacy)
            })
        let legacy = items(host)[2]
        #expect(attribute(legacy, "aria-disabled") == "true")
        try? host.click(legacy)
        #expect(plan.wrappedValue == .free)
    }

    @Test func aDisabledOptionThatIsSelectedStillShowsAsSelected() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: .constant(Plan.legacy), options: Plan.allCases) {
                PickerOption($0.title, isEnabled: $0 != .legacy)
            })
        #expect(attribute(items(host)[2], "aria-checked") == "true")
        #expect(attribute(items(host)[2], "aria-disabled") == "true")
        #expect(attribute(button(host), "aria-label") == "Plan: Legacy")
    }

    @Test func aDisabledPickerDisablesItsButtonAndItems() throws {
        let plan = State(wrappedValue: Plan.free)
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: plan.projectedValue, options: Plan.allCases) {
                PickerOption($0.title)
            }.disabled(true))
        #expect(button(host)?.attributes["disabled"] != nil)
        #expect(items(host).allSatisfy { attribute($0, "aria-disabled") == "true" })
    }

    @Test func anOptionalPickerShowsThePlaceholderAndClears() async throws {
        let model = PickerModel()
        let host = HeadlessHost()
        try host.mount(OwnerPicker(model: model))
        #expect(host.findAll { $0.classes.contains("spar-picker-value") }.isEmpty)
        #expect(host.findAll { $0.classes.contains("spar-picker-placeholder") }.count == 1)
        #expect(placeholder(host) == "Choose an owner")
        #expect(items(host).map { host.text(of: $0) } == ["None", "Free", "Team", "Legacy"])
        #expect(
            items(host).map { attribute($0, "aria-checked") } == [
                "true", "false", "false", "false",
            ])
        #expect(host.warnings.isEmpty)

        try host.click(items(host)[2])
        #expect(model.owner == .team)
        try await host.settle()
        #expect(
            items(host).map { attribute($0, "aria-checked") } == [
                "false", "false", "true", "false",
            ])

        try host.click(items(host)[0])
        #expect(model.owner == nil)
    }

    @Test func anOptionalPickerWithoutAClearTitleHasNoClearItem() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Owner", selection: .constant(Plan?.none), options: Plan.allCases) {
                PickerOption($0.title)
            })
        #expect(items(host).count == 3)
        #expect(placeholder(host) == "Select")
    }

    @Test func aSelectionMissingFromTheOptionsWarnsAndShowsThePlaceholder() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: .constant(Plan.legacy), options: [Plan.free, .team]) {
                PickerOption($0.title)
            })
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("\"Plan\"") == true)
        #expect(host.warnings.first?.contains("2 options") == true)
        #expect(!(host.warnings.first?.contains("legacy") ?? true))
        #expect(placeholder(host) == "Select")
        #expect(items(host).allSatisfy { attribute($0, "aria-checked") == "false" })
    }

    @Test func duplicateOptionsWarnOnceAndShowTheFirst() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: .constant(1), options: [1, 2, 1, 1]) {
                PickerOption("Option \($0)")
            })
        #expect(host.warnings.count == 1)
        #expect(items(host).map { host.text(of: $0) } == ["Option 1", "Option 2"])
        try host.update(
            Picker("Plan", selection: .constant(2), options: [1, 2, 1, 1]) {
                PickerOption("Option \($0)")
            })
        #expect(host.warnings.count == 1)
    }

    @Test func aLongListIsNotSizedByItsOptions() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Number", selection: .constant(3), options: Array(0..<80)) {
                PickerOption("\($0)")
            })
        #expect(button(host)?.classes == ["spar-picker-button", "spar-picker-wide"])
        #expect(host.findAll { $0.classes.contains("spar-picker-sizer") }.isEmpty)
        #expect(items(host).count == 80)
    }

    // MARK: Radio styles

    @Test func aSegmentedPickerIsARadioGroupOfSegments() async throws {
        let model = PickerModel()
        model.plan = .team
        let host = HeadlessHost()
        try host.mount(ModelPicker(model: model, style: .segmented))
        let group = try #require(host.find(role: "radiogroup"))
        #expect(group.classes == ["spar-segmented"])
        #expect(attribute(group, "aria-label") == "Plan")
        #expect(host.find(role: "menu") == nil)
        let segments = radios(host)
        #expect(segments.allSatisfy { $0.kind == "button" && $0.classes == ["spar-segment"] })
        #expect(segments.map { host.text(of: $0) } == ["Free", "Team", "Legacy"])
        #expect(segments.map { attribute($0, "aria-checked") } == ["false", "true", "false"])
        #expect(segments.map { attribute($0, "tabindex") } == ["-1", "0", "-1"])

        try host.click(segments[0])
        #expect(model.plan == .free)
        try await host.settle()
        #expect(radios(host).map { attribute($0, "tabindex") } == ["0", "-1", "-1"])
        #expect(radios(host).map { attribute($0, "aria-checked") } == ["true", "false", "false"])
    }

    @Test func aRadioGroupHasRadioClasses() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: .constant(Plan.free), options: Plan.allCases) {
                PickerOption($0.title)
            }.pickerStyle(.radioGroup))
        #expect(host.find(role: "radiogroup")?.classes == ["spar-radiogroup"])
        #expect(radios(host).allSatisfy { $0.classes == ["spar-radio"] })
    }

    @Test func withNothingCheckedTheFirstAvailableRadioIsTheTabStop() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: .constant(Plan?.none), options: Plan.allCases) {
                PickerOption($0.title, isEnabled: $0 != .free)
            }.pickerStyle(.segmented))
        #expect(radios(host).map { attribute($0, "tabindex") } == ["-1", "0", "-1"])
        #expect(radios(host).map { attribute($0, "aria-checked") } == ["false", "false", "false"])
        #expect(attribute(radios(host)[0], "aria-disabled") == "true")
    }

    @Test func aDisabledSegmentIgnoresItsClick() throws {
        let plan = State(wrappedValue: Plan.free)
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: plan.projectedValue, options: Plan.allCases) {
                PickerOption($0.title, isEnabled: $0 != .legacy)
            }.pickerStyle(.segmented))
        try? host.click(radios(host)[2])
        #expect(plan.wrappedValue == .free)
    }

    @Test func aDisabledRadioGroupDisablesEachRadio() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: .constant(Plan.free), options: Plan.allCases) {
                PickerOption($0.title)
            }.pickerStyle(.radioGroup).disabled(true))
        #expect(radios(host).allSatisfy { $0.attributes["disabled"] != nil })
    }

    @Test func aSelectionMissingFromRadiosWarnsAndChecksNothing() throws {
        let host = HeadlessHost()
        try host.mount(
            Picker("Plan", selection: .constant(Plan.legacy), options: [Plan.free, .team]) {
                PickerOption($0.title)
            }.pickerStyle(.segmented))
        #expect(host.warnings.count == 1)
        #expect(radios(host).allSatisfy { attribute($0, "aria-checked") == "false" })
    }

    // MARK: Style through the context

    @Test func theNearestPickerStyleWins() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Picker("A", selection: .constant(1), options: [1, 2]) { PickerOption("\($0)") }
                    .pickerStyle(.radioGroup)
                Picker("B", selection: .constant(1), options: [1, 2]) { PickerOption("\($0)") }
                Picker("C", selection: .constant(1), options: [1, 2]) { PickerOption("\($0)") }
                    .pickerStyle(.radioGroup).pickerStyle(.segmented)
            }.pickerStyle(.segmented))
        let groups = host.findAll { attribute($0, "role") == "radiogroup" }.map(\.classes)
        #expect(groups == [["spar-radiogroup"], ["spar-segmented"], ["spar-radiogroup"]])
    }

    @Test func aPickerInsideACompositeViewReadsTheStyle() throws {
        struct Row: View {
            var body: some View {
                Picker("A", selection: .constant(1), options: [1, 2]) { PickerOption("\($0)") }
            }
        }
        let host = HeadlessHost()
        try host.mount(Row().pickerStyle(.segmented))
        #expect(host.find(role: "radiogroup") != nil)
    }

    @Test func changingTheStyleRemountsThePicker() throws {
        let host = HeadlessHost()
        let picker = Picker("A", selection: .constant(1), options: [1, 2]) {
            PickerOption("\($0)")
        }
        try host.mount(picker.pickerStyle(.menu))
        #expect(host.find(role: "radiogroup") == nil)
        try host.update(picker.pickerStyle(.segmented))
        #expect(host.find(role: "radiogroup") != nil)
        #expect(host.find(role: "menu") == nil)
        #expect(items(host).isEmpty)
        try host.update(picker.pickerStyle(.menu))
        #expect(items(host).count == 2)
        #expect(radios(host).isEmpty)
    }

    @Test func aMenuCommandsReaderStillReadsToggleAsACheckbox() throws {
        let host = HeadlessHost()
        try host.mount(
            Menu("Sort") {
                Toggle("Descending", isOn: .constant(true))
            })
        #expect(host.findAll { attribute($0, "role") == "menuitemcheckbox" }.count == 1)
    }
}
