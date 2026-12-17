import SparCore
import SparHeadless
import Testing

private enum Page: Hashable, Codable {
    case a
    case b
}

/// A screen that notes when it appears and disappears, and starts a task that waits to be cancelled.
private struct Screen: View {
    let name: String
    let journal: Journal
    var next: Page?
    @State private var changes = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack {
                    Text("screen \(name)")
                    Text("end of \(name)").id("end")
                    if let next {
                        NavigationLink("Open \(next == .a ? "A" : "B")", value: next)
                    }
                    Button("Change \(name)") { changes += 1 }
                }
            }
            .onAppear {
                journal.note("\(name) appears")
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onDisappear { journal.note("\(name) disappears") }
            .task {
                journal.note("\(name) task starts")
                do {
                    try await Task.sleep(for: .seconds(60))
                } catch {
                    journal.note("\(name) task cancelled")
                }
            }
            .onChange(of: changes, initial: true) { journal.note("\(name) changes \(changes)") }
        }
    }
}

private struct Stack: View {
    let journal: Journal
    @State private var path: [Page]

    init(journal: Journal, path: [Page] = []) {
        self.journal = journal
        _path = State(wrappedValue: path)
    }

    var body: some View {
        VStack {
            Button("Pop") { _ = path.popLast() }
            NavigationStack(path: $path) {
                Screen(name: "root", journal: journal, next: .a)
            } destination: { page in
                switch page {
                case .a: Screen(name: "A", journal: journal, next: .b)
                case .b: Screen(name: "B", journal: journal)
                }
            }
        }
    }
}

@MainActor
@Suite struct StackLifecycleTests {
    private func link(_ path: [Page]) -> String {
        let names = path.map { $0 == .a ? #"{"a":{}}"# : #"{"b":{}}"# }
        return NavigationHistory.fragment(for: "[" + names.joined(separator: ",") + "]")
    }

    private func opened(_ journal: Journal) -> [String] {
        journal.entries.filter { !$0.contains("changes") }
    }

    @Test func aScreenBuiltHiddenAppearsWhenFirstShown() async throws {
        let journal = Journal()
        let host = HeadlessHost(location: link([.a, .b]))
        try host.mount(Stack(journal: journal))
        try await host.settle()
        let hidden = journal.entries.filter { $0.hasPrefix("A ") }
        #expect(hidden.isEmpty, "A is built hidden, so nothing of it runs: \(journal.entries)")
        #expect(journal.entries.contains("B appears"))
        #expect(journal.entries.contains("B task starts"))

        journal.entries = []
        try host.click(host.find(text: "Pop"))
        try await host.settle()
        #expect(
            opened(journal).prefix(2) == ["B disappears", "A appears"],
            "\(journal.entries)")
        #expect(journal.entries.contains("A task starts"))
        #expect(journal.entries.contains("A changes 0"), "the initial action runs when first shown")
        let scrolls = host.tree.scrollRequests.count
        #expect(scrolls >= 1, "A's scrollTo in onAppear reached the page")
    }

    @Test func coveringAScreenDisappearsItAndUncoveringAppearsItAgain() async throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Stack(journal: journal))
        try await host.settle()
        #expect(opened(journal) == ["root appears", "root task starts"])

        journal.entries = []
        try host.click(host.find(text: "Open A"))
        try await host.settle()
        await eventually { journal.entries.contains("root task cancelled") }
        #expect(journal.entries.contains("root disappears"))
        #expect(journal.entries.contains("root task cancelled"))
        #expect(journal.entries.contains("A appears"))
        #expect(journal.entries.contains("A task starts"))
        #expect(
            (journal.entries.firstIndex(of: "root disappears") ?? .max)
                < (journal.entries.firstIndex(of: "A appears") ?? .min))

        journal.entries = []
        try host.browserBack()
        try await host.settle()
        await eventually { journal.entries.contains("A task cancelled") }
        #expect(journal.entries.contains("A disappears"))
        #expect(journal.entries.contains("A task cancelled"))
        #expect(journal.entries.contains("root appears"), "the root appears again")
        #expect(journal.entries.contains("root task starts"), "and its task restarts")
        #expect(
            !journal.entries.contains { $0.hasPrefix("root changes") },
            "onChange's initial action ran once, not on each appearance")
    }

    @Test func aChangeWhileCoveredIsStillHeard() async throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Stack(journal: journal))
        try await host.settle()
        try host.click(host.find(text: "Open A"))
        try await host.settle()
        journal.entries = []
        // The root's own button is on a hidden screen, but state can still change under it.
        #expect(host.find(text: "Change root") != nil)
        try host.click(host.find(text: "Change A"))
        try await host.settle()
        #expect(journal.entries == ["A changes 1"])
    }

    @Test func aScreenThatLeavesWhileCoveredDoesNotDisappearAgain() async throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Stack(journal: journal))
        try await host.settle()
        try host.click(host.find(text: "Open A"))
        try host.click(host.find(text: "Open B"))
        try await host.settle()
        journal.entries = []
        // Going back twice removes B, then A (which was covered, so already disappeared).
        host.navigationHistory?.go(to: 0)
        try await host.settle()
        await eventually { journal.entries.contains("B task cancelled") }
        #expect(journal.entries.filter { $0 == "A disappears" }.isEmpty)
        #expect(journal.entries.filter { $0 == "B disappears" }.count == 1)
    }
}

@MainActor
private func eventually(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition(), ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
}
