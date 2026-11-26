import SparCore
import SparHeadless
import Testing

@MainActor
final class Journal {
    var entries: [String] = []
    /// Answers whether an element with this text is in the tree right now.
    var probe: (String) -> Bool = { _ in false }
    /// A task waiting here can only be let go by the test, not by cancellation.
    var gate: CheckedContinuation<Void, Never>?

    func note(_ entry: String) {
        entries.append(entry)
    }
}

/// Waits, up to five seconds, for what a task does on its own: `settle()` waits for frames,
/// but a cancelled task's cleanup, say, comes when its executor gets to it, which can be later
/// on a busy machine.
@MainActor
private func eventually(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition(), ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
@Suite struct LifecycleTests {
    struct Inner: View {
        let journal: Journal

        var body: some View {
            Text("inner").onAppear {
                journal.note("inner body, in tree: \(journal.probe("inner"))")
            }
        }
    }

    struct Outer: View {
        let journal: Journal

        var body: some View {
            VStack {
                Text("a").onAppear { journal.note("a, in tree: \(journal.probe("a"))") }
                Inner(journal: journal).onAppear { journal.note("inner") }
            }
            .onAppear { journal.note("outer") }
        }
    }

    @Test func appearRunsAfterTheFrameInMountOrder() throws {
        let journal = Journal()
        let host = HeadlessHost()
        journal.probe = { text in host.find(text: text) != nil }
        try host.mount(Outer(journal: journal))
        #expect(
            journal.entries == [
                "outer", "a, in tree: true", "inner", "inner body, in tree: true",
            ])
        try host.update(Outer(journal: journal))
        #expect(journal.entries.count == 4, "an update isn't an appearance")
    }

    struct Branches: View {
        let journal: Journal
        @State private var showsFirst = true
        @State private var items = [1, 2, 3]

        var body: some View {
            VStack {
                if showsFirst {
                    Text("first")
                        .onAppear { journal.note("first appears") }
                        .onDisappear { journal.note("first disappears") }
                } else {
                    Text("second")
                        .onAppear { journal.note("second appears") }
                        .onDisappear { journal.note("second disappears") }
                }
                ForEach(items, id: \.self) { item in
                    Text("item \(item)").onDisappear { journal.note("item \(item) disappears") }
                }
                Button("Switch") { showsFirst.toggle() }
                Button("Remove 2") { items.removeAll { $0 == 2 } }
            }
        }
    }

    @Test func disappearRunsAfterTheFrameThatRemovesTheView() throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Branches(journal: journal))
        journal.entries = []
        try host.click(host.find(text: "Switch"))
        #expect(journal.entries == ["first disappears", "second appears"])
        try host.click(host.find(text: "Remove 2"))
        #expect(journal.entries.last == "item 2 disappears")
        #expect(host.find(text: "item 2") == nil)
    }

    struct Loader: View {
        let journal: Journal
        @State private var selected = 1
        @State private var unrelated = 0
        @State private var shows = true

        var body: some View {
            VStack {
                if shows {
                    Text("record \(selected), \(unrelated)")
                        .task(id: selected) {
                            let loading = selected
                            journal.note("load \(loading)")
                            do {
                                try await Task.sleep(for: .seconds(60))
                            } catch {
                                journal.note("cancel \(loading)")
                            }
                        }
                }
                Button("Next") { selected += 1 }
                Button("Touch") { unrelated += 1 }
                Button("Hide") { shows = false }
            }
        }
    }

    @Test func aTaskRestartsWhenItsIDChangesAndStopsWhenItsViewGoes() async throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Loader(journal: journal))
        try await host.settle()
        #expect(journal.entries == ["load 1"])

        try host.click(host.find(text: "Touch"))
        try await host.settle()
        #expect(journal.entries == ["load 1"], "an equal id leaves the task running")

        // Cancellation is asynchronous: the old task's cleanup and the new task's start can run
        // in either order, so only what happened is checked, not its order.
        try host.click(host.find(text: "Next"))
        try await host.settle()
        await eventually { journal.entries.count >= 3 }
        #expect(Set(journal.entries) == ["load 1", "cancel 1", "load 2"])
        #expect(journal.entries.count == 3)

        try host.click(host.find(text: "Hide"))
        try await host.settle()
        await eventually { journal.entries.count >= 4 }
        #expect(Set(journal.entries) == ["load 1", "cancel 1", "load 2", "cancel 2"])
        #expect(journal.entries.count == 4)
    }

    struct Stubborn: View {
        let journal: Journal
        @State private var count = 0

        var body: some View {
            Text("count \(count)")
                .task {
                    // Waits in a way cancellation can't end, then writes anyway.
                    await withCheckedContinuation { journal.gate = $0 }
                    count += 1
                    journal.note("wrote")
                }
        }
    }

    struct Holder: View {
        let journal: Journal
        @State private var shows = true

        var body: some View {
            VStack {
                if shows {
                    Stubborn(journal: journal)
                }
                Button("Remove") { shows = false }
            }
        }
    }

    @Test func aWriteFromATaskWhoseViewIsGoneChangesNothing() async throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Holder(journal: journal))
        try await host.settle()
        #expect(journal.gate != nil, "the task is waiting")
        try host.click(host.find(text: "Remove"))
        let frames = host.frames.count
        let passes = host.passCount

        journal.gate?.resume()
        try await host.settle()
        await eventually { !journal.entries.isEmpty }
        #expect(journal.entries == ["wrote"], "the task did write")
        #expect(host.frames.count == frames, "no frame")
        #expect(host.passCount == passes, "no pass")
        #expect(host.warnings.isEmpty, "no warning")
    }
}

@MainActor
@Suite struct OnChangeTests {
    struct Watcher: View {
        let journal: Journal
        let initial: Bool
        @State private var value = 0
        @State private var other = 0

        var body: some View {
            VStack {
                Text("value \(value), other \(other)")
                    .onChange(of: value, initial: initial) {
                        journal.note(
                            "changed to \(value), in tree: \(journal.probe("value \(value), other \(other)"))"
                        )
                    }
                Button("Bump") { value += 1 }
                Button("Other") { other += 1 }
            }
        }
    }

    @Test func runsAfterTheFrameWhenTheValueChanges() throws {
        let journal = Journal()
        let host = HeadlessHost()
        journal.probe = { text in host.find(text: text) != nil }
        try host.mount(Watcher(journal: journal, initial: false))
        #expect(journal.entries.isEmpty, "not at appear without initial")
        try host.click(host.find(text: "Other"))
        #expect(journal.entries.isEmpty, "an unrelated change isn't a change of the value")
        try host.click(host.find(text: "Bump"))
        #expect(journal.entries == ["changed to 1, in tree: true"], "after the frame that shows it")
    }

    @Test func initialAlsoRunsAsTheViewAppears() throws {
        let journal = Journal()
        let host = HeadlessHost()
        try host.mount(Watcher(journal: journal, initial: true))
        #expect(journal.entries == ["changed to 0, in tree: false"])
    }
}
