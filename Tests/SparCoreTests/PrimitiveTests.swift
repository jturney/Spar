import SparCore
import Testing

@MainActor
@Suite struct PrimitiveTests {
    @Test func stacksDefaultToCenteredWithTokenSpacing() {
        let vstack = VStack { Text("a") }
        #expect(vstack.alignment == .center)
        #expect(vstack.spacing == nil)
        let hstack = HStack(alignment: .top, spacing: 8) { Text("a") }
        #expect(hstack.alignment == .top)
        #expect(hstack.spacing == 8)
    }

    @Test func spacerMinLength() {
        #expect(Spacer().minLength == nil)
        #expect(Spacer(minLength: 16).minLength == 16)
    }

    @Test func fontsNameTokens() {
        #expect(Font.title != Font.body)
        #expect(Font.body.monospacedDigit() != Font.body)
        #expect(Font.body.monospacedDigit().style == .body)
        #expect(Font.body.monospacedDigit().monospacedDigits)
    }

    @Test func customModifierWrapsContent() {
        struct Card: ViewModifier {
            func body(content: Content) -> some View {
                VStack { content }
            }
        }
        expectType(Text("a").modifier(Card()), is: ModifiedContent<Text, Card>.self)
    }
}
