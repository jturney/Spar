import Observation
import SparCore
import SparHeadless
import Testing

/// Counts body evaluations by name.
@MainActor
final class BodyLog {
    private(set) var counts: [String: Int] = [:]

    func record(_ name: String) {
        counts[name, default: 0] += 1
    }

    subscript(name: String) -> Int { counts[name] ?? 0 }
}

@MainActor
@Suite struct StateTests {
    struct Counter: View {
        @State private var count = 0

        var body: some View {
            VStack {
                Text("Count: \(count)")
                Button("Increment") { count += 1 }
            }
        }
    }

    @Test func aButtonTapUpdatesStateAndTheTextThatReadsIt() throws {
        let host = HeadlessHost()
        try host.mount(Counter())
        try host.click(host.find(text: "Increment"))
        #expect(host.find(text: "Count: 1") != nil)
        #expect(host.lastOps == ["setText 4 \"Count: 1\""])
        try host.click(host.find(text: "Increment"))
        #expect(host.find(text: "Count: 2") != nil)
        #expect(host.passCount == 2)
    }

    struct Reader: View {
        let name: String
        @Binding var value: Int
        let log: BodyLog

        var body: some View {
            let _ = log.record(name)
            Text("\(name): \(value)")
        }
    }

    struct Static: View {
        let log: BodyLog

        var body: some View {
            let _ = log.record("static")
            Text("static")
        }
    }

    struct Panel: View {
        let log: BodyLog
        @State private var a = 0
        @State private var b = 0

        var body: some View {
            let _ = log.record("panel")
            VStack {
                Reader(name: "a", value: $a, log: log)
                Reader(name: "b", value: $b, log: log)
                Static(log: log)
                Button("a+") { a += 1 }
                Button("both") {
                    a += 1
                    b += 1
                    a += 1
                }
                Button("same") { b = 0 }
            }
        }
    }

    @Test func onlyViewsThatReadTheChangedValueRerun() throws {
        let log = BodyLog()
        let host = HeadlessHost()
        try host.mount(Panel(log: log))
        #expect(log.counts == ["panel": 1, "a": 1, "b": 1, "static": 1])
        try host.click(host.find(text: "a+"))
        #expect(log.counts == ["panel": 1, "a": 2, "b": 1, "static": 1])
        #expect(host.find(text: "a: 1") != nil)
        #expect(host.lastOps.count == 1)
    }

    @Test func severalChangesInOneTurnMakeOnePass() throws {
        let log = BodyLog()
        let host = HeadlessHost()
        try host.mount(Panel(log: log))
        let frames = host.frames.count
        try host.click(host.find(text: "both"))
        #expect(host.passCount == 1)
        #expect(host.frames.count == frames + 1)
        #expect(log["a"] == 2 && log["b"] == 2, "each reader ran once")
        #expect(host.find(text: "a: 2") != nil && host.find(text: "b: 1") != nil)
    }

    @Test func writingAnEqualValueChangesNothing() throws {
        let log = BodyLog()
        let host = HeadlessHost()
        try host.mount(Panel(log: log))
        let frames = host.frames.count
        try host.click(host.find(text: "same"))
        #expect(host.passCount == 0)
        #expect(host.frames.count == frames)
        #expect(log["b"] == 1)
    }

    struct Child: View {
        @State private var count = 0

        var body: some View {
            Button("child \(count)") { count += 1 }
        }
    }

    struct Parent: View {
        @State private var title = "first"
        @State private var showChild = true

        var body: some View {
            VStack {
                Text(title)
                if showChild {
                    Child()
                } else {
                    Text("hidden")
                }
                Button("rename") { title += "!" }
                Button("flip") { showChild.toggle() }
            }
        }
    }

    @Test func stateSurvivesAParentRerender() throws {
        let host = HeadlessHost()
        try host.mount(Parent())
        try host.click(host.find(text: "child 0"))
        try host.click(host.find(text: "child 1"))
        try host.click(host.find(text: "rename"))
        #expect(host.find(text: "first!") != nil, "the parent re-rendered")
        #expect(host.find(text: "child 2") != nil, "the child kept its count")
        try host.click(host.find(text: "child 2"))
        #expect(host.find(text: "child 3") != nil, "the child's state still works")
    }

    @Test func stateResetsWhenIdentityChanges() throws {
        let host = HeadlessHost()
        try host.mount(Parent())
        try host.click(host.find(text: "child 0"))
        try host.click(host.find(text: "flip"))
        #expect(host.find(text: "hidden") != nil)
        try host.click(host.find(text: "flip"))
        #expect(host.find(text: "child 0") != nil, "a new identity starts from the initial value")
    }

    struct Items: View {
        @State private var ids = [1, 2]

        var body: some View {
            VStack {
                ForEach(ids, id: \.self) { _ in Child() }
                Button("drop first") { ids.removeFirst() }
                Button("re-add 1") { ids.insert(1, at: 0) }
            }
        }
    }

    @Test func forEachItemsKeepStateByIDAndResetWhenRemoved() throws {
        let host = HeadlessHost()
        try host.mount(Items())
        let buttons = host.findAll { $0.classes.contains("spar-button") }
        try host.click(buttons[1])
        try host.click(host.find(text: "child 1"))
        #expect(host.find(text: "child 2") != nil)
        try host.click(host.find(text: "drop first"))
        #expect(host.find(text: "child 2") != nil, "item 2 kept its state when item 1 left")
        try host.click(host.find(text: "re-add 1"))
        let labels = host.findAll { $0.classes.contains("spar-button") }.prefix(2).map {
            host.text(of: $0)
        }
        #expect(labels == ["child 0", "child 2"], "item 1 came back fresh")
    }

    struct Labeled: View {
        @State private var isOn = false
        @State private var name = ""

        var body: some View {
            VStack {
                Toggle("Enabled", isOn: $isOn)
                TextField("Name", text: $name)
                Text("Hello, \(name)")
            }
        }
    }

    @Test func controlsBoundToStateUpdateWhatReadsIt() throws {
        let host = HeadlessHost()
        try host.mount(Labeled())
        try host.click(host.find(role: "switch"))
        #expect(host.lastOps == ["setProp 3 \"aria-checked\"=\"true\""])
        try host.type("Ada", into: host.find(kind: "input"))
        #expect(host.find(text: "Hello, Ada") != nil)
        #expect(!host.lastOps.contains { $0.hasPrefix("setInputValue") }, "no echo of typed text")
    }

    struct WritesInBody: View {
        @State private var renders = 0

        var body: some View {
            let _ = renders < 3 ? (renders += 1) : ()
            Text("renders \(renders)")
        }
    }

    @Test func aWriteDuringABodyWarnsAndWaitsForTheNextPass() throws {
        let host = HeadlessHost()
        try host.mount(WritesInBody())
        #expect(host.warnings.contains { $0.contains("while a body was being evaluated") })
        #expect(host.hasPendingUpdates)
        try host.flushUpdates()
        #expect(host.find(text: "renders 3") != nil, "it settles once the body stops writing")
    }
}

// MARK: Environment

private struct AccentKey: EnvironmentKey {
    static let defaultValue = "blue"
}

extension EnvironmentValues {
    fileprivate var accent: String {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

@MainActor
@Suite struct EnvironmentTests {
    /// `Equatable`, so a parent's re-render skips it: only an environment change can re-run it.
    struct AccentReader: View, Equatable {
        nonisolated static func == (lhs: AccentReader, rhs: AccentReader) -> Bool {
            lhs.name == rhs.name
        }
        let name: String
        let log: BodyLog
        @Environment(\.accent) private var accent

        var body: some View {
            let _ = log.record(name)
            Text("\(name) \(accent)")
        }
    }

    struct Quiet: View, Equatable {
        nonisolated static func == (lhs: Quiet, rhs: Quiet) -> Bool { true }
        let log: BodyLog

        var body: some View {
            let _ = log.record("quiet")
            AccentReader(name: "deep", log: log)
        }
    }

    struct Themed: View {
        let log: BodyLog
        @State private var accent = "green"

        var body: some View {
            VStack {
                VStack {
                    AccentReader(name: "inside", log: log)
                    AccentReader(name: "nested", log: log).environment(\.accent, "gold")
                    Quiet(log: log)
                }
                .environment(\.accent, accent)
                AccentReader(name: "outside", log: log)
                Button("red") { accent = "red" }
            }
        }
    }

    @Test func overridesApplyOnlyToTheirSubtree() throws {
        let log = BodyLog()
        let host = HeadlessHost()
        try host.mount(Themed(log: log))
        #expect(host.find(text: "inside green") != nil)
        #expect(host.find(text: "nested gold") != nil, "the innermost override wins")
        #expect(host.find(text: "deep green") != nil)
        #expect(host.find(text: "outside blue") != nil, "outside the subtree, the default")
    }

    @Test func changingAnOverrideRerendersOnlyItsReaders() throws {
        let log = BodyLog()
        let host = HeadlessHost()
        try host.mount(Themed(log: log))
        try host.click(host.find(text: "red"))
        #expect(host.find(text: "inside red") != nil)
        #expect(host.find(text: "deep red") != nil, "a reader under a skipped Equatable view")
        #expect(host.find(text: "nested gold") != nil)
        #expect(log["inside"] == 2 && log["deep"] == 2, "readers below the change re-ran")
        #expect(log["nested"] == 1, "a reader under an unchanged inner override did not")
        #expect(log["quiet"] == 1, "the Equatable view between was not re-run")
        #expect(log["outside"] == 1, "the reader outside the subtree was not re-run")
        #expect(host.passCount == 1)
    }

    @Test func everyKeyHasADefault() {
        #expect(EnvironmentValues().accent == "blue")
        let property = Environment(\.accent)
        #expect(property.wrappedValue == "blue", "unmounted, a property reads the default")
    }
}

// MARK: Observation

@MainActor
@Observable
final class Profile {
    var first = "Ada"
    var last = "Lovelace"
}

@MainActor
@Suite struct ObservationTests {
    struct FirstName: View {
        let profile: Profile
        let log: BodyLog

        var body: some View {
            let _ = log.record("first")
            Text("first \(profile.first)")
        }
    }

    struct LastName: View {
        let profile: Profile
        let log: BodyLog

        var body: some View {
            let _ = log.record("last")
            Text("last \(profile.last)")
        }
    }

    struct Card: View {
        let profile: Profile
        let log: BodyLog
        var showFirst = true

        var body: some View {
            let _ = log.record("card")
            VStack {
                if showFirst {
                    FirstName(profile: profile, log: log)
                }
                LastName(profile: profile, log: log)
            }
        }
    }

    @Test func aModelChangeRerunsOnlyViewsThatReadTheProperty() async throws {
        let profile = Profile()
        let log = BodyLog()
        let host = HeadlessHost()
        try host.mount(Card(profile: profile, log: log))
        profile.first = "Grace"
        try await host.settle()
        #expect(host.find(text: "first Grace") != nil)
        #expect(log.counts == ["card": 1, "first": 2, "last": 1])
        #expect(host.lastOps.count == 1)
    }

    @Test func severalModelChangesInOneTurnMakeOnePass() async throws {
        let profile = Profile()
        let log = BodyLog()
        let host = HeadlessHost()
        try host.mount(Card(profile: profile, log: log))
        profile.first = "Grace"
        profile.last = "Hopper"
        profile.first = "Grace B."
        try await host.settle()
        #expect(host.passCount == 1)
        #expect(log.counts == ["card": 1, "first": 2, "last": 2])
        #expect(host.find(text: "first Grace B.") != nil && host.find(text: "last Hopper") != nil)
    }

    @Test func changesAfterAViewIsUnmountedAreIgnored() async throws {
        let profile = Profile()
        let log = BodyLog()
        let host = HeadlessHost()
        try host.mount(Card(profile: profile, log: log))
        try host.update(Card(profile: profile, log: log, showFirst: false))
        let frames = host.frames.count
        profile.first = "Grace"
        try await host.settle()
        #expect(host.frames.count == frames)
        #expect(log["first"] == 1)
    }
}

@MainActor
@Observable final class EditableProfile {
    var name = "Ada"
    var subscribed = false
}

@MainActor
@Suite struct BindableTests {
    struct Editor: View {
        @Bindable var profile: EditableProfile

        var body: some View {
            VStack {
                TextField("Name", text: $profile.name)
                Toggle("Subscribed", isOn: Bindable(profile).subscribed)
                Text("Hello, \(profile.name)")
            }
        }
    }

    @Test func bindingsWriteTheModelAndViewsThatReadItUpdate() async throws {
        let profile = EditableProfile()
        let host = HeadlessHost()
        try host.mount(Editor(profile: profile))
        #expect(host.find(kind: "input")?.inputValue == "Ada")

        try host.type("Grace", into: host.find(kind: "input"))
        #expect(profile.name == "Grace")
        try await host.settle()
        #expect(host.find(text: "Hello, Grace") != nil)

        try host.click(host.find(role: "switch"))
        #expect(profile.subscribed)
        try await host.settle()
        #expect(host.find(role: "switch")?.attributes["aria-checked"] == .string("true"))
    }

    @Test func aChangeToTheModelReachesTheField() async throws {
        let profile = EditableProfile()
        let host = HeadlessHost()
        try host.mount(Editor(profile: profile))
        profile.name = "Grace"
        try await host.settle()
        #expect(host.find(kind: "input")?.inputValue == "Grace")
    }
}
