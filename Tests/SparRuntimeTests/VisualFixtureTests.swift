import Foundation
import SparCore
import SparProtocol
import SparRuntime
import Testing

/// Every primitive in its usual states, for the browser screenshot tests.
private struct Gallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Large title").font(.largeTitle)
            Text("Title").font(.title)
            Text("Headline").font(.headline)
            Text("Body text, the default style, as it reads in a sentence.")
            Text("Caption, for secondary details").font(.caption)
            VStack(alignment: .trailing, spacing: 4) {
                Text("1,234.50").font(.body.monospacedDigit())
                Text("98,111.07").font(.body.monospacedDigit())
            }
            HStack(spacing: 8) {
                Button("Save") {}
                Button("Cancel") {}
                Button("Delete") {}.disabled(true)
            }
            Toggle("Notifications", isOn: .constant(false))
            Toggle("Monthly summary", isOn: .constant(true))
            TextField("Placeholder", text: .constant(""))
            TextField("Name", text: .constant("Ada Lovelace"))
            TextField("Locked", text: .constant("Read only")).disabled(true)
            Divider()
            HStack {
                Text("Leading")
                Spacer()
                Text("Trailing")
            }
        }
        .padding()
        .frame(width: 420)
    }
}

/// Keeps `Tests/VisualFixtures/` in step with the runtime. The browser tests apply the frames
/// with the built stylesheet and compare screenshots.
///
/// Run with `SPAR_REGENERATE_FIXTURES=1` to rewrite them after an intended change.
@MainActor
@Suite struct VisualFixtureTests {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("VisualFixtures")

    @Test func galleryMatchesTheRuntime() throws {
        var frames: [PatchFrame] = []
        let runtime = Runtime(
            scheduler: ManualFrameScheduler(), sink: { frames.append($0) },
            onWarning: { Issue.record("warning: \($0)") })
        runtime.mount(Gallery())
        let bytes = try #require(frames.first).encoded()
        let file = Self.directory.appendingPathComponent("gallery.bin")
        if ProcessInfo.processInfo.environment["SPAR_REGENERATE_FIXTURES"] == "1" {
            try FileManager.default.createDirectory(
                at: Self.directory, withIntermediateDirectories: true)
            try Data(bytes).write(to: file)
        }
        #expect(try [UInt8](Data(contentsOf: file)) == bytes, "gallery.bin is stale")
    }
}
