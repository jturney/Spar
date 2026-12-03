import SparCore
import SparHeadless
import Testing

@testable import SparRuntime

extension AppStorageKey where Value == Int {
    fileprivate static let clicks = AppStorageKey("test.clicks", default: 0)
}

/// Counts with a button.
private struct Counter: View {
    @AppStorage(.clicks) private var clicks

    var body: some View {
        Button("Add") { clicks += 1 }
    }
}

/// Shows the same count, in a view of its own.
private struct Readout: View {
    @AppStorage(.clicks) private var clicks

    var body: some View {
        Text("Clicks \(clicks)")
    }
}

private struct Both: View {
    var body: some View {
        VStack {
            Counter()
            Readout()
        }
    }
}

/// Views of one key and the backend they share, which no other suite uses.
@MainActor
@Suite(.serialized) struct AppStorageViewTests {
    @Test func aWriteInOneViewReachesAnotherInTheSameFrame() async throws {
        let backend = InMemorySettings()
        SettingsBackend.current = backend
        let host = HeadlessHost()
        try host.mount(Both())
        #expect(host.find(text: "Clicks 0") != nil)
        let passes = host.passCount
        try host.click(host.find(text: "Add"))
        try await host.settle()
        #expect(host.find(text: "Clicks 1") != nil)
        #expect(host.passCount == passes + 1, "one pass, not one per view")
        try host.click(host.find(text: "Add"))
        try await host.settle()
        #expect(host.find(text: "Clicks 2") != nil)
        #expect(backend.get("test.clicks") == .int(2))
    }

    @Test func aNewMountStartsFromWhatWasSaved() throws {
        SettingsBackend.current = InMemorySettings(["test.clicks": .int(41)])
        let host = HeadlessHost()
        try host.mount(Readout())
        #expect(host.find(text: "Clicks 41") != nil)
    }

    @Test func aWrongTypedValueShowsTheDefault() throws {
        SettingsBackend.current = InMemorySettings(["test.clicks": .string("many")])
        let host = HeadlessHost()
        try host.mount(Readout())
        #expect(host.find(text: "Clicks 0") != nil)
    }
}
