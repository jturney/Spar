import Foundation
import SparCore
import SparHeadless
import Testing

/// A PDF with one empty page, as small as a viewer will open: enough to tell it from other bytes.
enum TinyPDF {
    static var bytes: Data {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] >>",
        ]
        var text = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (number, body) in objects.enumerated() {
            offsets.append(text.utf8.count)
            text += "\(number + 1) 0 obj\n\(body)\nendobj\n"
        }
        let table = text.utf8.count
        text += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            text +=
                String(repeating: "0", count: 10 - String(offset).count) + "\(offset) 00000 n \n"
        }
        text +=
            "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        return Data(text.utf8)
    }
}

@MainActor private final class Failures {
    var errors: [PDFViewerError] = []
}

/// A viewer inside a view with state, so a click renders it again.
@MainActor private struct Shelf: View {
    let data: Data
    let failures: Failures
    @State private var renders = 0
    @State private var page = 1
    @State private var other = false

    var body: some View {
        VStack {
            Button("Render \(renders)") { renders += 1 }
            Button("Next page") { page += 1 }
            Button("Other document") { other.toggle() }
            PDFViewer(data: other ? TinyPDF.bytes + Data([10]) : data, page: page) {
                failures.errors.append($0)
            }
        }
    }
}

/// An app that swaps one viewer for another.
@MainActor private struct Swap: View {
    @State private var missing = false
    @State private var told: [String] = []

    var body: some View {
        VStack {
            Button("Missing") { missing = true }
            Text("Told \(told.joined(separator: ","))")
            if missing {
                PDFViewer(url: URL(fileURLWithPath: "/no/such/file.pdf")) { told.append("\($0)") }
            } else {
                PDFViewer(data: TinyPDF.bytes) { told.append("\($0)") }
            }
        }
    }
}

/// An app that puts what it was told on the screen.
@MainActor private struct Report: View {
    @State private var good = false
    @State private var told: [String] = []

    var body: some View {
        VStack {
            Button("Break it") { good = false }
            Button("Mend it") { good = true }
            Text("Told \(told.joined(separator: ","))")
            PDFViewer(data: good ? TinyPDF.bytes : Data("no".utf8)) { told.append("\($0)") }
        }
    }
}

@MainActor
@Suite struct PDFViewerTests {
    private func viewer(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.findAll { $0.classes.contains("spar-pdf") }.first)
    }

    private func temporaryFile(_ bytes: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pdf-viewer-\(UUID().uuidString).pdf")
        try bytes.write(to: url)
        return url
    }

    @Test func aViewerIsAnElementTheFrameGoesInAndTheBytesFollowInChunks() throws {
        let host = HeadlessHost()
        let failures = Failures()
        try host.mount(PDFViewer(data: TinyPDF.bytes) { failures.errors.append($0) })
        let node = try viewer(host)
        #expect(node.kind == "div")
        #expect(node.attributes["data-spar-pdf"] == .string(""))
        #expect(host.tree.pdfDocuments[node.id] == Array(TinyPDF.bytes))
        #expect(host.tree.pdfChunkCount == 1)
        #expect(failures.errors.isEmpty)
        #expect(host.warnings.isEmpty)
    }

    @Test func aViewerTakesAllTheSpaceItIsOfferedOnBothAxes() throws {
        let host = HeadlessHost()
        try host.mount(PDFViewer(data: TinyPDF.bytes))
        let node = try viewer(host)
        #expect(node.classes.contains("spar-fill-h"))
        #expect(node.classes.contains("spar-fill-v"))
    }

    @Test func aPageIsTheElementsAttributeAndNeedsNoBytes() throws {
        let host = HeadlessHost()
        try host.mount(PDFViewer(data: TinyPDF.bytes, page: 3))
        #expect(try viewer(host).attributes["data-spar-pdf"] == .string("3"))
    }

    @Test func aPageBelowOneIsReportedAndIgnored() throws {
        let host = HeadlessHost()
        try host.mount(PDFViewer(data: TinyPDF.bytes, page: 0))
        #expect(try viewer(host).attributes["data-spar-pdf"] == .string(""))
        #expect(host.warnings.count == 1)
    }

    @Test func aBigDocumentGoesInChunksThatMakeTheWholeOfIt() throws {
        let host = HeadlessHost()
        var big = TinyPDF.bytes
        big.append(Data((0..<700_000).map { UInt8(truncatingIfNeeded: $0 &* 7) }))
        try host.mount(PDFViewer(data: big))
        let node = try viewer(host)
        #expect(host.tree.pdfDocuments[node.id] == Array(big))
        #expect(host.tree.pdfChunkCount == (big.count + 256 * 1024 - 1) / (256 * 1024))
    }

    @Test func aFileIsReadBySwiftAndSentLikeBytes() throws {
        let url = try temporaryFile(TinyPDF.bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        let host = HeadlessHost()
        try host.mount(PDFViewer(url: url, page: 2))
        let node = try viewer(host)
        #expect(host.tree.pdfDocuments[node.id] == Array(TinyPDF.bytes))
        #expect(node.attributes["data-spar-pdf"] == .string("2"))
    }

    @Test func aMissingFileCallsOnFailureAndSendsNothing() throws {
        let host = HeadlessHost()
        let failures = Failures()
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-such-\(UUID().uuidString).pdf")
        try host.mount(PDFViewer(url: missing) { failures.errors.append($0) })
        try host.flushUpdates()
        #expect(failures.errors.count == 1)
        guard case .unreadable(let reason)? = failures.errors.first else {
            Issue.record("expected unreadable, got \(failures.errors)")
            return
        }
        #expect(reason.contains(missing.lastPathComponent))
        #expect(host.tree.pdfChunkCount == 0)
        #expect(host.tree.pdfDocuments.isEmpty)
    }

    @Test func aFileThatIsNotAPDFCallsOnFailureAndSendsNothing() throws {
        let url = try temporaryFile(Data("just some text, not a document".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let host = HeadlessHost()
        let failures = Failures()
        try host.mount(PDFViewer(url: url) { failures.errors.append($0) })
        #expect(failures.errors == [.notAPDF])
        #expect(host.tree.pdfChunkCount == 0)
    }

    @Test func bytesThatDoNotStartWithThePDFSignatureAreNotAPDF() throws {
        let host = HeadlessHost()
        let failures = Failures()
        for bytes in [Data(), Data("%PDF".utf8), Data(" %PDF-1.4".utf8), Data("<html>".utf8)] {
            try host.mount(PDFViewer(data: bytes) { failures.errors.append($0) })
        }
        #expect(failures.errors == Array(repeating: .notAPDF, count: 4))
        #expect(host.tree.pdfChunkCount == 0)
    }

    @Test func aFailureIsReportedOnceNotOnEveryRender() throws {
        let host = HeadlessHost()
        let failures = Failures()
        try host.mount(Shelf(data: Data("nope".utf8), failures: failures))
        for count in 0..<3 {
            try host.click(host.find(text: "Render \(count)"))
        }
        #expect(failures.errors == [.notAPDF])
    }

    @Test func theSameBytesAreNotSentAgainWhenTheViewIsRenderedAgain() throws {
        let host = HeadlessHost()
        let failures = Failures()
        try host.mount(Shelf(data: TinyPDF.bytes, failures: failures))
        #expect(host.tree.pdfChunkCount == 1)
        let before = host.frames.count
        try host.click(host.find(text: "Render 0"))
        try host.click(host.find(text: "Render 1"))
        #expect(host.find(text: "Render 2") != nil)
        #expect(host.frames.count > before)
        #expect(host.tree.pdfChunkCount == 1)
        #expect(failures.errors.isEmpty)
    }

    @Test func equalBytesInOtherStorageAreNotSentAgainEither() throws {
        let host = HeadlessHost()
        try host.mount(PDFViewer(data: TinyPDF.bytes))
        try host.update(PDFViewer(data: Data(Array(TinyPDF.bytes))))
        #expect(host.tree.pdfChunkCount == 1)
    }

    @Test func changingOnlyThePageMovesTheViewerWithoutSendingBytes() throws {
        let host = HeadlessHost()
        try host.mount(Shelf(data: TinyPDF.bytes, failures: Failures()))
        try host.click(host.find(text: "Next page"))
        let node = try viewer(host)
        #expect(node.attributes["data-spar-pdf"] == .string("2"))
        #expect(host.tree.pdfChunkCount == 1)
        #expect(host.lastOps.contains { $0.contains("setProp") })
        #expect(!host.lastOps.contains { $0.contains("loadPDF") })
    }

    @Test func differentBytesAreSentAgain() throws {
        let host = HeadlessHost()
        try host.mount(Shelf(data: TinyPDF.bytes, failures: Failures()))
        try host.click(host.find(text: "Other document"))
        let node = try viewer(host)
        #expect(host.tree.pdfChunkCount == 2)
        #expect(host.tree.pdfDocuments[node.id] == Array(TinyPDF.bytes + Data([10])))
    }

    @Test func newBytesThatAreNotAPDFTakeTheOldDocumentAway() throws {
        let host = HeadlessHost()
        let failures = Failures()
        try host.mount(PDFViewer(data: TinyPDF.bytes) { failures.errors.append($0) })
        let node = try viewer(host)
        #expect(host.tree.pdfDocuments[node.id] != nil)
        try host.update(PDFViewer(data: Data("not a document".utf8)) { failures.errors.append($0) })
        #expect(host.tree.pdfDocuments[node.id] == nil)
        #expect(failures.errors == [.notAPDF])
        // Good bytes after that show again.
        try host.update(PDFViewer(data: TinyPDF.bytes))
        #expect(host.tree.pdfDocuments[node.id] == Array(TinyPDF.bytes))
    }

    @Test func aViewerSwappedForAnotherTellsTheAppToo() throws {
        let host = HeadlessHost()
        try host.mount(Swap())
        try host.click(host.find(text: "Missing"))
        try host.flushUpdates()
        #expect(host.markup.contains("Told unreadable"))
    }

    @Test func whatTheAppIsToldCanChangeItsOwnState() throws {
        let host = HeadlessHost()
        try host.mount(Report())
        try host.flushUpdates()
        #expect(host.find(text: "Told notAPDF") != nil)
        try host.click(host.find(text: "Mend it"))
        try host.click(host.find(text: "Break it"))
        #expect(host.find(text: "Told notAPDF,notAPDF") != nil)
    }

    @Test func aFileThatChangesOnDiskIsSentAgainAtTheNextRender() throws {
        let url = try temporaryFile(TinyPDF.bytes)
        defer { try? FileManager.default.removeItem(at: url) }
        let host = HeadlessHost()
        try host.mount(PDFViewer(url: url))
        try host.update(PDFViewer(url: url))
        #expect(host.tree.pdfChunkCount == 1)
        let longer = TinyPDF.bytes + Data("% a comment that makes it longer\n".utf8)
        try longer.write(to: url)
        try host.update(PDFViewer(url: url))
        #expect(host.tree.pdfChunkCount == 2)
        #expect(try host.tree.pdfDocuments[viewer(host).id] == Array(longer))
    }

    @Test func aRemountGivesTheNewPageTheDocumentAgain() throws {
        let host = HeadlessHost()
        try host.mount(PDFViewer(data: TinyPDF.bytes, page: 2))
        _ = try host.remount()
        let node = try viewer(host)
        #expect(host.tree.pdfDocuments[node.id] == Array(TinyPDF.bytes))
        #expect(node.attributes["data-spar-pdf"] == .string("2"))
    }
}
