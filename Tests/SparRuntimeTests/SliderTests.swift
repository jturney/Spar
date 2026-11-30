import Foundation
import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Suite struct SliderTests {
    private func attribute(_ node: HeadlessNode?, _ name: String) -> String? {
        node?.attributes[name]?.description
    }

    private func slider(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.find(kind: "input"))
    }

    // MARK: Number text

    @Test func numbersWriteAsPlainDecimalText() {
        #expect(1e-5.numericText == "0.00001")
        #expect(50.0.numericText == "50")
        #expect(0.1.numericText == "0.1")
        #expect((-2.5e3).numericText == "-2500")
        #expect(1e16.numericText == "10000000000000000")
        #expect(Float(0.25).numericText == "0.25")
        #expect((-0.0).numericText == "0")
        #expect(42.numericText == "42")
        #expect(Decimal(string: "12.50", locale: nil)!.numericText == "12.5")
        #expect(Decimal(string: "0.0000001", locale: nil)!.numericText == "0.0000001")
    }

    @Test func onlyPlainNumbersAreRead() {
        for text in ["0", "-12", "+3", "0.25", ".5", "5.", "3.5e2", "1E-3"] {
            #expect(isPlainNumber(text), "\(text)")
        }
        for text in [
            "", "-", ".", "e3", "1e", "1,5", " 3", "0x10", "nan", "inf", "1.5.5", "--1", "1e+",
        ] {
            #expect(!isPlainNumber(text), "\(text)")
        }
        #expect(Double(plainText: "nan") == nil)
        #expect(Int(plainText: "50.5") == nil)
        #expect(Int(plainText: "50") == 50)
        #expect(Decimal(plainText: "0.1") == Decimal(string: "0.1", locale: nil))
        #expect(Decimal(plainText: "1,5") == nil)
    }

    // MARK: Clamping and snapping

    @Test func anIntegerIsClampedAndSnapped() {
        #expect(snapped(150, in: 0...100, step: 1) == 100)
        #expect(snapped(-5, in: 0...100, step: 1) == 0)
        #expect(snapped(47, in: 0...100, step: 10) == 50)
        #expect(snapped(44, in: 0...100, step: 10) == 40)
        #expect(snapped(45, in: 0...100, step: 10) == 50, "a tie goes up")
        #expect(snapped(100, in: 0...95, step: 10) == 90, "the upper bound is off the grid")
        #expect(snapped(7, in: 3...20, step: 5) == 8, "the grid starts at the lower bound")
        #expect(snapped(Int.max, in: 0...Int.max, step: 1) == Int.max)
        #expect(snapped(Int.min, in: Int.min...Int.max, step: 1) == Int.min)
    }

    @Test func aDoubleIsClampedAndSnapped() {
        #expect(snapped(0.34, in: 0...1, step: 0.1) == 0.3, "no binary noise from 3 * 0.1")
        #expect(snapped(0.36, in: 0...1, step: 0.1) == 0.4)
        #expect(snapped(0.37, in: 0...1, step: nil) == 0.37, "no step keeps the value")
        #expect(snapped(2, in: 0...1, step: 0.25) == 1)
        #expect(snapped(0.7, in: 0.05...1, step: 0.05) == 0.7)
        #expect(snapped(Float(0.34), in: 0...1, step: Float(0.1)) == Float(0.3))
        #expect(snapped(0.5, in: 0...1, step: 0) == 0.5, "a step that is zero is ignored")
    }

    @Test func aDecimalSnapsExactly() throws {
        let tenth = try #require(Decimal(string: "0.1", locale: nil))
        let value = try #require(Decimal(string: "0.34", locale: nil))
        let result = snapped(value, in: 0...1, step: tenth)
        #expect(result == Decimal(string: "0.3", locale: nil))
        #expect(result.numericText == "0.3")
        let money = try #require(Decimal(string: "12.345", locale: nil))
        #expect(
            snapped(money, in: 0...100, step: Decimal(string: "0.01", locale: nil))
                == Decimal(string: "12.35", locale: nil), "a tie goes up, with no binary error")
    }

    // MARK: Rendering

    @Test func aSliderIsOneRangeInput() throws {
        let host = HeadlessHost()
        try host.mount(Slider("Volume", value: .constant(30), in: 0...100))
        let input = try slider(host)
        #expect(input.classes.first == "spar-slider")
        #expect(attribute(input, "type") == "range")
        #expect(attribute(input, "min") == "0")
        #expect(attribute(input, "max") == "100")
        #expect(attribute(input, "step") == "1", "an integer slider steps by one")
        #expect(attribute(input, "aria-label") == "Volume")
        #expect(input.inputValue == "30")
        #expect(host.warnings.isEmpty)
    }

    @Test func aContinuousSliderHasStepAny() throws {
        let host = HeadlessHost()
        try host.mount(Slider("Level", value: .constant(0.25), in: 0...1))
        let input = try slider(host)
        #expect(attribute(input, "step") == "any")
        #expect(input.inputValue == "0.25")
        #expect(attribute(input, "min") == "0")
        #expect(attribute(input, "max") == "1")
    }

    @Test func aSteppedSliderSendsItsStep() throws {
        let host = HeadlessHost()
        try host.mount(Slider("Level", value: .constant(0.5), in: 0...1, step: 0.05))
        #expect(attribute(try slider(host), "step") == "0.05")
    }

    @Test func aValueOutsideTheRangeShowsAtTheNearestEnd() throws {
        let host = HeadlessHost()
        try host.mount(Slider("Level", value: .constant(500), in: 0...100))
        #expect(try slider(host).inputValue == "100")
    }

    @Test func aBadStepWarnsAndIsIgnored() throws {
        for step in [0, -2, 500] {
            let host = HeadlessHost()
            try host.mount(Slider("Volume", value: .constant(30), in: 0...100, step: step))
            #expect(attribute(try slider(host), "step") == "1")
            #expect(host.warnings.count == 1, "step \(step)")
            #expect(host.warnings.first?.contains("Volume") == true)
        }
        let host = HeadlessHost()
        try host.mount(Slider("Level", value: .constant(0.5), in: 0...1, step: 2.0))
        #expect(attribute(try slider(host), "step") == "any")
        #expect(host.warnings.count == 1)
    }

    @Test func aDecimalSliderSendsExactText() throws {
        let host = HeadlessHost()
        let price = try #require(Decimal(string: "19.99", locale: nil))
        try host.mount(
            Slider(
                "Price", value: .constant(price), in: 0...100,
                step: Decimal(string: "0.01", locale: nil)))
        let input = try slider(host)
        #expect(input.inputValue == "19.99")
        #expect(attribute(input, "step") == "0.01")
    }

    @Test func labelsMakeARowAroundTheInput() throws {
        let host = HeadlessHost()
        try host.mount(
            Slider(
                "Volume", value: .constant(30), in: 0...100,
                minimumValueLabel: { Text("Quiet") }, maximumValueLabel: { Text("Loud") }))
        let row = try #require(host.findAll { $0.classes.contains("spar-slider-row") }.first)
        #expect(row.kind == "div")
        #expect(host.find(text: "Quiet") != nil)
        #expect(host.find(text: "Loud") != nil)
        let input = try slider(host)
        #expect(attribute(input, "aria-label") == "Volume")
        #expect(host.findAll { $0.classes.contains("spar-slider-min") }.count == 1)
        #expect(host.findAll { $0.classes.contains("spar-slider-max") }.count == 1)
        #expect(attribute(row, "aria-label") == nil)
    }

    @Test func aSingleLabelHasNoOtherPlaceholder() throws {
        let host = HeadlessHost()
        try host.mount(
            Slider(
                "Volume", value: .constant(30), in: 0...100,
                minimumValueLabel: { Text("0") }, maximumValueLabel: { EmptyView() }))
        #expect(host.findAll { $0.classes.contains("spar-slider-min") }.count == 1)
        #expect(host.findAll { $0.classes.contains("spar-slider-max") }.isEmpty)
    }

    @Test func aDisabledSliderDisablesTheInput() throws {
        let host = HeadlessHost()
        try host.mount(
            Slider(
                "Volume", value: .constant(30), in: 0...100,
                minimumValueLabel: { Text("0") }, maximumValueLabel: { Text("1") }
            ).disabled(true))
        #expect(try slider(host).attributes["disabled"] != nil)
        let row = try #require(host.findAll { $0.classes.contains("spar-slider-row") }.first)
        #expect(row.attributes["disabled"] == nil)
    }

    // MARK: Modifiers reach the input

    @Test func theSpokenValueReachesTheInput() throws {
        let host = HeadlessHost()
        try host.mount(
            Slider("Volume", value: .constant(30), in: 0...100).accessibilityValue("30 percent"))
        #expect(attribute(try slider(host), "aria-valuetext") == "30 percent")
        #expect(host.warnings.isEmpty)
    }

    @Test func theSpokenValueReachesTheInputInsideALabeledRow() throws {
        let host = HeadlessHost()
        try host.mount(
            Slider(
                "Volume", value: .constant(30), in: 0...100,
                minimumValueLabel: { Text("Quiet") }, maximumValueLabel: { Text("Loud") }
            )
            .accessibilityValue("a third")
            .accessibilityLabel("Speaker volume")
            .accessibilityHint("Drag to change"))
        let input = try slider(host)
        #expect(attribute(input, "aria-valuetext") == "a third")
        #expect(attribute(input, "aria-label") == "Speaker volume")
        #expect(attribute(input, "aria-description") == "Drag to change")
        let row = try #require(host.findAll { $0.classes.contains("spar-slider-row") }.first)
        #expect(row.attributes["aria-valuetext"] == nil)
        #expect(row.attributes["aria-label"] == nil)
        for label in host.findAll(where: { $0.classes.contains("spar-slider-min") }) {
            #expect(label.attributes["aria-valuetext"] == nil)
        }
        #expect(host.warnings.isEmpty)
    }

    @Test func helpReachesTheInputOfALabeledSlider() throws {
        let host = HeadlessHost()
        try host.mount(
            Slider(
                "Volume", value: .constant(30), in: 0...100,
                minimumValueLabel: { Text("Quiet") }, maximumValueLabel: { Text("Loud") }
            ).help("Louder"))
        #expect(attribute(try slider(host), "data-spar-help") == "Louder")
    }

    @Test func aControlSizeLandsOnTheFirstElement() throws {
        let host = HeadlessHost()
        try host.mount(Slider("Volume", value: .constant(30), in: 0...100).controlSize(.large))
        #expect(try slider(host).classes.contains("spar-control-size-large"))
    }

    @Test func theFocusBindingReachesTheInput() throws {
        struct Labeled: View {
            @FocusState private var isFocused: Bool
            var body: some View {
                VStack {
                    Slider(
                        "Volume", value: .constant(30), in: 0...100,
                        minimumValueLabel: { Text("Quiet") }, maximumValueLabel: { Text("Loud") }
                    ).focused($isFocused)
                    Text(isFocused ? "focused" : "idle")
                    Button("Focus") { isFocused = true }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Labeled())
        try host.click(host.find(text: "Focus"))
        #expect(host.find(text: "focused") != nil)
        #expect(host.tree.focused == host.find(kind: "input")?.id)
        try host.focus(host.findAll { $0.kind == "button" }.first)
        #expect(host.find(text: "idle") != nil)
    }

    // MARK: Events

    @Test func aReportWritesTheBindingAndEditingIsReportedInOrder() throws {
        struct Dragging: View {
            @State var value = 10
            @State var log: [String] = []
            var body: some View {
                VStack {
                    Slider(
                        "Volume", value: $value, in: 0...100,
                        onEditingChanged: { log.append($0 ? "begin" : "end") })
                    Text("value \(value) log \(log.joined(separator: ","))")
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Dragging())
        let input = try slider(host)
        try host.send(EventPayload(kind: "spar-editing", value: "begin"), to: input)
        try host.type("40", into: input)
        try host.type("55", into: input)
        try host.send(EventPayload(kind: "spar-editing", value: "end"), to: input)
        try host.flushUpdates()
        #expect(host.find(text: "value 55 log begin,end") != nil)
    }

    @Test func theBindingReceivesTheSnappedValue() throws {
        struct Quarters: View {
            @State var value = 0.0
            var body: some View {
                VStack {
                    Slider("Level", value: $value, in: 0...1, step: 0.25)
                    Text("value \(value)")
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Quarters())
        try host.type("0.62", into: slider(host))
        try host.flushUpdates()
        #expect(host.find(text: "value 0.5") != nil)
        // The page showed 0.62, so Swift answers with the value it chose.
        #expect(try slider(host).inputValue == "0.5")
    }

    @Test func aDecimalValueNeverPassesThroughADouble() throws {
        let value = State(wrappedValue: Decimal(0))
        let host = HeadlessHost()
        try host.mount(
            Slider(
                "Price", value: value.projectedValue, in: 0...100,
                step: Decimal(string: "0.01", locale: nil)))
        try host.type("19.99", into: slider(host))
        try host.flushUpdates()
        #expect(value.wrappedValue == Decimal(string: "19.99", locale: nil))
        #expect(value.wrappedValue.description == "19.99")
    }

    @Test func textThatIsNotANumberIsIgnoredWithAWarningThatDoesNotQuoteIt() throws {
        let value = State(wrappedValue: 5)
        let host = HeadlessHost()
        try host.mount(Slider("Volume", value: value.projectedValue, in: 0...100))
        try host.type("canary-text", into: slider(host))
        try host.type("canary-text", into: slider(host))
        try host.flushUpdates()
        #expect(value.wrappedValue == 5)
        #expect(host.warnings.count == 1, "reported once")
        #expect(host.warnings.allSatisfy { !$0.contains("canary") && $0.contains("Volume") })
    }

    @Test func anEditingEventOfAnotherKindIsIgnored() throws {
        var log: [Bool] = []
        let host = HeadlessHost()
        try host.mount(
            Slider(
                "Volume", value: .constant(5), in: 0...100, onEditingChanged: { log.append($0) }))
        try host.send(EventPayload(kind: "spar-editing", value: "other"), to: slider(host))
        try host.send(EventPayload(kind: "spar-editing"), to: slider(host))
        #expect(log.isEmpty)
    }

    @Test func changingTheValueFromSwiftMovesTheThumb() throws {
        let host = HeadlessHost()
        try host.mount(Slider("Volume", value: .constant(10), in: 0...100))
        let id = try slider(host).id.rawValue
        try host.update(Slider("Volume", value: .constant(60), in: 0...100))
        #expect(host.lastOps == ["setInputValue \(id) \"60\" seq 0"])
    }

    @Test func aSnappedAnswerCarriesTheLatestSeqAndANewerDragWins() throws {
        struct Quantized: View {
            @State var value = 0.0
            var body: some View {
                Slider("Level", value: $value, in: 0...1, step: 0.25)
            }
        }
        let host = HeadlessHost(delivery: .manual)
        try host.mount(Quantized())
        try host.deliverFrames()
        let input = try slider(host)
        let id = input.id.rawValue

        try host.type("0.3", into: input)
        try host.deliverEvents()
        #expect(host.hasFramesInFlight)
        // The user keeps dragging while Swift's answer to the first report is in flight.
        try host.type("0.62", into: input)

        try host.deliverFrames()
        #expect(host.lastOps == ["setInputValue \(id) \"0.25\" seq 1"])
        #expect(try slider(host).inputValue == "0.62", "the newer position survives")

        try host.deliverEvents()
        try host.deliverFrames()
        #expect(host.lastOps == ["setInputValue \(id) \"0.5\" seq 2"])
        #expect(try slider(host).inputValue == "0.5")
    }
}
