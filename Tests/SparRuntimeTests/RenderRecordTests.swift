import Observation
import SparCore
import SparHeadless
import SparRuntime
import Testing

private struct ShadeKey: EnvironmentKey {
    static let defaultValue = "light"
}

extension EnvironmentValues {
    fileprivate var shade: String {
        get { self[ShadeKey.self] }
        set { self[ShadeKey.self] = newValue }
    }
}

@MainActor
@Observable final class Score {
    var points = 0
}

@MainActor
@Suite struct RenderRecordTests {
    struct Counter: View {
        @State private var count = 0

        var body: some View {
            VStack {
                Text("Count: \(count)")
                Button("Increment") { count += 1 }
                Label(text: "count is \(count)")
            }
        }
    }

    /// Not `Equatable`, so its parent's re-render runs its body too.
    struct Label: View {
        let text: String

        var body: some View { Text(text) }
    }

    @Test func aStateChangeNamesThePropertyAndTheChildrenItReached() throws {
        let host = HeadlessHost()
        try host.mount(Counter())
        #expect(host.renders.isEmpty, "mounting isn't re-rendering")
        try host.click(host.find(text: "Increment"))
        #expect(
            host.renders.map(\.description) == [
                "Counter: @State count changed", "Label: its parent re-rendered",
            ])
        #expect(host.renders.map(\.pass) == [2, 2], "both in the pass after mounting")
        #expect(host.renders.first?.description == "Counter: @State count changed")
    }

    struct ShadeReader: View, Equatable {
        @Environment(\.shade) private var shade

        var body: some View { Text(shade) }

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool { true }
    }

    struct Themed: View {
        @State private var dark = false

        var body: some View {
            VStack {
                ShadeReader().environment(\.shade, dark ? "dark" : "light")
                Button("Switch") { dark.toggle() }
            }
        }
    }

    @Test func anEnvironmentChangeNamesTheKey() throws {
        let host = HeadlessHost()
        try host.mount(Themed())
        try host.click(host.find(text: "Switch"))
        let reader = host.renders.first { $0.view == "ShadeReader" }
        #expect(reader?.reasons.count == 1)
        if case .environment(let key)? = reader?.reasons.first {
            // Named by its key, ShadeKey, the same on every platform.
            #expect(key == "shade")
        } else {
            Issue.record("expected an environment reason, got \(String(describing: reader))")
        }
    }

    struct ScoreView: View {
        let score: Score

        var body: some View { Text("Points: \(score.points)") }
    }

    @Test func anObservableChangeIsReported() async throws {
        let score = Score()
        let host = HeadlessHost()
        try host.mount(ScoreView(score: score))
        score.points = 3
        try await host.settle()
        #expect(host.renders.map(\.view) == ["ScoreView"])
        #expect(host.renders.map(\.reasons) == [[.observable]])
    }

    @Test func nothingIsCollectedWithoutAReceiver() throws {
        var frames = 0
        let runtime = Runtime(scheduler: ManualFrameScheduler(), sink: { _ in frames += 1 })
        runtime.mount(Counter())
        #expect(frames == 1)
    }
}
