import SparCore
import SparHeadless
import SparProtocol
import Testing

@MainActor
private final class Builds {
    var count = 0
}

private struct Bars: View {
    let builds: Builds

    var body: some View {
        VStack {
            Text("header")
            SizeReader { size in
                let _ = builds.count += 1
                Text("\(Int(size.width))×\(Int(size.height))")
            }
        }
    }
}

@MainActor
@Suite struct MeasurementTests {
    @Test func aSizeReaderMountsEmptyAtFullSizeThenBuildsItsContentInOnePass() throws {
        let builds = Builds()
        let host = HeadlessHost()
        try host.mount(Bars(builds: builds))
        let reader = try #require(host.watchedForSize.first)
        #expect(reader.classes == ["spar-measured", "spar-fill-h", "spar-fill-v"])
        #expect(reader.children.isEmpty, "no content until the size is known")
        #expect(builds.count == 0)

        let passes = host.passCount
        try host.reportSizes([(reader, Size(width: 320, height: 200))])
        #expect(host.find(text: "320×200") != nil)
        #expect(host.passCount == passes + 1, "settled in the second pass")
        #expect(builds.count == 1)

        try host.reportSizes([(reader, Size(width: 320, height: 200))])
        #expect(host.passCount == passes + 1, "the same size costs nothing")

        try host.reportSizes([(reader, Size(width: 480.5, height: 200))])
        #expect(host.find(text: "480×200") != nil)
        #expect(host.passCount == passes + 2, "a resize costs one pass")
        #expect(builds.count == 2)
    }

    @Test func sizesReportedTogetherCostOnePass() throws {
        let host = HeadlessHost()
        try host.mount(
            HStack {
                Bars(builds: Builds())
                Bars(builds: Builds())
            })
        let readers = host.watchedForSize
        #expect(readers.count == 2)
        let passes = host.passCount
        try host.reportSizes([
            (readers[0], Size(width: 100, height: 50)), (readers[1], Size(width: 200, height: 50)),
        ])
        #expect(host.passCount == passes + 1)
        #expect(host.find(text: "100×50") != nil)
        #expect(host.find(text: "200×50") != nil)
    }

    @Test func aRunOfResizesNeverAddsPassesOfItsOwn() throws {
        let host = HeadlessHost()
        try host.mount(Bars(builds: Builds()))
        let reader = try #require(host.watchedForSize.first)
        let passes = host.passCount
        for step in 0..<50 {
            try host.reportSizes([(reader, Size(width: Double(100 + step % 2), height: 10))])
        }
        #expect(host.passCount == passes + 50, "one pass per change, nothing more")
        #expect(!host.hasPendingUpdates)
        #expect(host.find(text: "101×10") != nil)
    }

    private func overlay(_ host: HeadlessHost) -> PatchValueText? {
        host.tree.root.attributes["data-spar-overlay"]
    }

    @Test func thePagesShortcutTogglesTheLayoutOverlayInDebugBuilds() throws {
        struct Page: View {
            @State var asking = true
            var body: some View {
                Text("page").alert("Busy", isPresented: $asking) {}
            }
        }
        let host = HeadlessHost(
            diagnostics: .development, focusedValues: nil, overlayShortcut: true)
        try host.mount(Page())
        #expect(overlay(host) == nil)
        #expect(host.topDialog != nil)
        #expect(try host.press("l", modifiers: ["alt", "ctrl", "meta"]), "even with a dialog open")
        #expect(overlay(host) == .string("layout"))
        #expect(host.layoutOverlay?.isShown == true)
        #expect(try host.press("l", modifiers: ["alt", "ctrl", "meta"]))
        #expect(overlay(host) == nil)

        // A host that shows it some other way, such as the desktop's menu, sets it directly.
        host.layoutOverlay?.isShown = true
        try host.flushUpdates()
        #expect(overlay(host) == .string("layout"))
    }

    @Test func releaseBuildsAndHostsWithMenusHaveNoOverlayShortcut() throws {
        for host in [
            HeadlessHost(diagnostics: .off, focusedValues: nil, overlayShortcut: true),
            HeadlessHost(diagnostics: .development, focusedValues: nil, overlayShortcut: false),
        ] {
            try host.mount(Text("page"))
            #expect(try !host.press("l", modifiers: ["alt", "ctrl", "meta"]))
            #expect(host.tree.root.attributes["data-spar-shortcuts"] == nil)
        }
    }
}
