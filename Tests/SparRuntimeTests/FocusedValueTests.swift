import Observation
import SparCore
import SparHeadless
import SparRuntime
import Testing

private struct NoteKey: FocusedValueKey { typealias Value = String }

extension FocusedValues {
    fileprivate var note: String? {
        get { self[NoteKey.self] }
        set { self[NoteKey.self] = newValue }
    }
}

@MainActor
@Suite struct FocusedValueTests {
    struct Screen: View {
        @State private var showsDetail = false
        @State private var listNote = "list"
        @State private var touches = 0

        var body: some View {
            VStack {
                Text("touches \(touches)")
                if showsDetail {
                    Text("detail").focusedSceneValue(\.note, "detail")
                }
                Button("Detail") { showsDetail.toggle() }
                Button("Rename") { listNote = "renamed" }
                Button("Touch") { touches += 1 }
            }
            .focusedSceneValue(\.note, listNote)
        }
    }

    private func note(_ store: FocusedValueStore) -> String? {
        store.values[NoteKey.self]
    }

    @Test func theMostRecentPublisherWinsAndTheEarlierOneComesBack() throws {
        let store = FocusedValueStore()
        let host = HeadlessHost(focusedValues: store)
        try host.mount(Screen())
        #expect(note(store) == "list")
        try host.click(host.find(text: "Detail"))
        #expect(note(store) == "detail", "the newer view's value is current")
        try host.click(host.find(text: "Rename"))
        #expect(note(store) == "detail", "the list's change stays underneath")
        try host.click(host.find(text: "Detail"))
        #expect(note(store) == "renamed", "the list's value comes back, as it is now")
    }

    @Test func anEqualValueIsntAChange() throws {
        let store = FocusedValueStore()
        let host = HeadlessHost(focusedValues: store)
        try host.mount(Screen())
        // Observation calls back on the thread that changed the value: here, the main actor.
        final class Changes: @unchecked Sendable { var count = 0 }
        let changes = Changes()
        withObservationTracking {
            _ = store.values
        } onChange: {
            changes.count += 1
        }
        try host.click(host.find(text: "Touch"))
        #expect(changes.count == 0, "re-rendering with the same value notifies nothing")
        try host.click(host.find(text: "Rename"))
        #expect(changes.count == 1)
    }
}
