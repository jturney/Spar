import SparCore
import Testing

/// Static types of representative `body` results: every structure stays in the type.
@MainActor
@Suite struct ViewBuilderTypeTests {
    struct Empty: View {
        var body: some View {}
    }

    struct Single: View {
        var body: some View { Text("a") }
    }

    struct Pair: View {
        var body: some View {
            Text("a")
            Spacer()
        }
    }

    struct Twelve: View {
        var body: some View {
            Text("1")
            Text("2")
            Text("3")
            Text("4")
            Text("5")
            Text("6")
            Text("7")
            Text("8")
            Text("9")
            Text("10")
            Text("11")
            Spacer()
        }
    }

    struct IfOnly: View {
        let flag: Bool
        var body: some View {
            if flag {
                Text("on")
            }
        }
    }

    struct IfElse: View {
        let flag: Bool
        var body: some View {
            if flag {
                Text("on")
            } else {
                Button("Turn on") {}
            }
        }
    }

    struct IfElseIfElse: View {
        let value: Int
        var body: some View {
            if value < 0 {
                Text("negative")
            } else if value == 0 {
                Spacer()
            } else {
                EmptyView()
            }
        }
    }

    enum Step { case one, two, three }

    struct Switch: View {
        let step: Step
        var body: some View {
            switch step {
            case .one: Text("one")
            case .two: Spacer()
            case .three: EmptyView()
            }
        }
    }

    struct Mixed: View {
        let flag: Bool
        var body: some View {
            HStack {
                Text("label")
                if flag {
                    Text("detail")
                } else {
                    Spacer()
                }
                if flag {
                    Button("Edit") {}
                }
            }
        }
    }

    @Test func emptyBlockIsEmptyView() {
        expectType(Empty().body, is: EmptyView.self)
    }

    @Test func singleViewPassesThrough() {
        expectType(Single().body, is: Text.self)
    }

    @Test func severalViewsMakeATupleView() {
        expectType(Pair().body, is: TupleView<Text, Spacer>.self)
    }

    @Test func moreThanTenChildren() {
        expectType(
            Twelve().body,
            is: TupleView<
                Text, Text, Text, Text, Text, Text, Text, Text, Text, Text, Text, Spacer
            >.self)
    }

    @Test func ifWithoutElseIsOptional() {
        expectType(IfOnly(flag: true).body, is: Text?.self)
        #expect(IfOnly(flag: true).body as? Text? == .some(Text("on")))
        #expect(IfOnly(flag: false).body as? Text? == .some(nil))
    }

    @Test func ifElseIsATypedBranch() {
        expectType(IfElse(flag: true).body, is: ConditionalView<Text, Button<Text>>.self)
        expectType(IfElse(flag: false).body, is: ConditionalView<Text, Button<Text>>.self)
        typealias Branch = ConditionalView<Text, Button<Text>>
        guard case .trueContent(let text) = (IfElse(flag: true).body as? Branch)?.storage,
            case .falseContent = (IfElse(flag: false).body as? Branch)?.storage
        else {
            Issue.record("the branches are not the ones taken")
            return
        }
        #expect(text == Text("on"))
    }

    @Test func elseIfNestsConditionalViews() {
        typealias Expected = ConditionalView<ConditionalView<Text, Spacer>, EmptyView>
        expectType(IfElseIfElse(value: -1).body, is: Expected.self)
        expectType(IfElseIfElse(value: 0).body, is: Expected.self)
        expectType(IfElseIfElse(value: 1).body, is: Expected.self)
    }

    @Test func switchNestsConditionalViews() {
        typealias Expected = ConditionalView<ConditionalView<Text, Spacer>, EmptyView>
        expectType(Switch(step: .one).body, is: Expected.self)
        expectType(Switch(step: .three).body, is: Expected.self)
    }

    @Test func structuresComposeInsideStacks() {
        expectType(
            Mixed(flag: true).body,
            is: HStack<TupleView<Text, ConditionalView<Text, Spacer>, Button<Text>?>>.self)
    }

    @Test func modifiersWrapInModifiedContent() {
        expectType(Spacer().font(.title), is: ModifiedContent<Spacer, FontModifier>.self)
        expectType(
            Spacer().font(.title).font(.caption),
            is: ModifiedContent<ModifiedContent<Spacer, FontModifier>, FontModifier>.self)
    }

    @Test func textModifiersOnTextReturnText() {
        // The Text overloads win over the view modifiers of the same name, as in SwiftUI.
        expectType(Text("a").font(.title), is: Text.self)
        expectType(Text("a").foregroundStyle(.secondary).font(.caption).bold(), is: Text.self)
        expectType(
            Text("a").font(.title).padding(),
            is: ModifiedContent<Text, PaddingModifier>.self)
    }

    @Test func forEachKeepsItsElementAndIDTypes() {
        let rows = ForEach(["a", "b"], id: \.self) { Text($0) }
        expectType(rows, is: ForEach<[String], String, Text>.self)
        #expect(rows.data.map { rows.content($0) } == [Text("a"), Text("b")])
    }
}
