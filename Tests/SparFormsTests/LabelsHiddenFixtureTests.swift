import Foundation
import SparCore
import SparForms
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

/// Each control twice, with its label and without, then a container that hides its controls'
/// labels, and a table whose rows have a field with none, for the browser tests of
/// `.labelsHidden()`.
private struct LabelsHiddenFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 24) {
                Toggle("Shown toggle", isOn: .constant(true))
                Toggle("Hidden toggle", isOn: .constant(true)).labelsHidden()
                Toggle("Hidden checkbox", isOn: .constant(true)).toggleStyle(.checkbox)
                    .labelsHidden()
            }
            HStack(alignment: .top, spacing: 24) {
                Stepper("Shown stepper", value: .constant(3), in: 0...9)
                Stepper("Hidden stepper", value: .constant(3), in: 0...9).labelsHidden()
            }
            HStack(alignment: .top, spacing: 24) {
                CurrencyField("Shown currency", value: .constant(nil), currency: "USD")
                CurrencyField("Hidden currency", value: .constant(nil), currency: "USD")
                    .labelsHidden()
            }
            HStack(alignment: .top, spacing: 24) {
                PercentField("Shown percent", value: .constant(nil))
                PercentField("Hidden percent", value: .constant(nil)).labelsHidden()
            }
            HStack(alignment: .top, spacing: 24) {
                NumberField("Shown number", value: Binding<Int?>.constant(nil))
                NumberField("Hidden number", value: Binding<Int?>.constant(nil)).labelsHidden()
            }
            HStack(alignment: .top, spacing: 24) {
                DateField("Shown date", value: .constant(nil))
                DateField("Hidden date", value: .constant(nil)).labelsHidden()
            }
            HStack(alignment: .top, spacing: 24) {
                TextField("Shown text", text: .constant(""))
                TextField("Hidden text", text: .constant("")).labelsHidden()
                SecureField("Hidden secure", text: .constant("")).labelsHidden()
                SearchField("Hidden search", text: .constant("")).labelsHidden()
            }
            HStack(alignment: .top, spacing: 24) {
                Slider("Hidden slider", value: .constant(0.5), in: 0...1).labelsHidden()
                Picker("Hidden menu", selection: .constant("a"), options: ["a", "b"]) {
                    PickerOption($0)
                }.labelsHidden()
                Picker("Hidden segments", selection: .constant("a"), options: ["a", "b"]) {
                    PickerOption($0)
                }.pickerStyle(.segmented).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 8) {
                CurrencyField("Inside currency", value: .constant(nil), currency: "USD")
                Toggle("Inside toggle", isOn: .constant(false))
                Stepper("Inside stepper", value: .constant(1), in: 0...9)
            }
            .labelsHidden()
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Groceries")
                    CurrencyField("Groceries", value: .constant(nil), currency: "USD")
                        .labelsHidden()
                }
                GridRow {
                    Text("Rent")
                    CurrencyField("Rent", value: .constant(nil), currency: "USD")
                        .labelsHidden()
                }
            }
        }
        .padding()
    }
}

/// Keeps `Tests/VisualFixtures/labels-hidden.bin` in step with the runtime; the browser tests
/// apply it with the built stylesheet and the Forms plugin's renderer.
///
/// Run with `SPAR_REGENERATE_FIXTURES=1` to rewrite it after an intended change.
@MainActor
@Suite struct LabelsHiddenFixtureTests {
    @Test func fixtureMatchesTheRuntime() throws {
        let host = HeadlessHost(plugins: [FormsPlugin.self])
        try host.mount(LabelsHiddenFixture())
        let bytes = try #require(host.frames.first).encoded()
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("VisualFixtures/labels-hidden.bin")
        if ProcessInfo.processInfo.environment["SPAR_REGENERATE_FIXTURES"] == "1" {
            try Data(bytes).write(to: file)
        }
        #expect(try [UInt8](Data(contentsOf: file)) == bytes, "labels-hidden.bin is stale")
        #expect(host.warnings.isEmpty)
    }
}
