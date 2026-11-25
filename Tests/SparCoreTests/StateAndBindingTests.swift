import SparCore
import Testing

@MainActor
@Suite struct StateAndBindingTests {
    struct Point: Equatable {
        var x: Int
        var y: Int
    }

    @Test func stateReadsAndWritesItsValue() {
        let state = State(wrappedValue: 1)
        #expect(state.wrappedValue == 1)
        state.wrappedValue = 2
        #expect(state.wrappedValue == 2)
    }

    @Test func projectedBindingWritesThroughToState() {
        let state = State(wrappedValue: false)
        let binding = state.projectedValue
        binding.wrappedValue = true
        #expect(state.wrappedValue)
        state.wrappedValue = false
        #expect(binding.wrappedValue == false)
    }

    @Test func dynamicMemberBindingsWriteOneProperty() {
        let state = State(wrappedValue: Point(x: 1, y: 2))
        let x = state.projectedValue.x
        x.wrappedValue = 10
        #expect(state.wrappedValue == Point(x: 10, y: 2))
    }

    @Test func constantBindingIgnoresWrites() {
        let binding = Binding.constant("fixed")
        binding.wrappedValue = "changed"
        #expect(binding.wrappedValue == "fixed")
    }

    @Test func controlsHoldTheirBindings() {
        let text = State(wrappedValue: "")
        let field = TextField("Amount", text: text.projectedValue)
        field.text.wrappedValue = "12,500"
        #expect(text.wrappedValue == "12,500")
        #expect(field.prompt == "Amount")
    }

    @Test func buttonRunsItsAction() {
        let taps = State(wrappedValue: 0)
        let button = Button("Tap") { taps.wrappedValue += 1 }
        button.action()
        button.action()
        #expect(taps.wrappedValue == 2)
        #expect(button.label == Text("Tap"))
    }
}
