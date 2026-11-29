import SparCore
import SparProtocol
import Testing

@testable import SparRuntime

/// Files opened and saved through a page, with the page played by the test: it records each
/// call and answers when the test says.
@MainActor
@Suite struct PageFilesTests {
    @MainActor
    private final class Page {
        var calls: [(method: String, arguments: [PatchBatchBuilder.Value])] = []
        // Weak: a reader the test is done with lets its file go after the test has ended.
        lazy var files = PageFiles { [weak self] method, arguments in
            self?.calls.append((method, arguments))
        }

        /// The id of the latest call to `method`, its first argument.
        func id(of method: String) -> Int? {
            guard case .int(let id)? = calls.last(where: { $0.method == method })?.arguments.first
            else { return nil }
            return Int(id)
        }

        func answer(_ json: String) {
            files.receive(json)
        }
    }

    /// Waits until the page has had `count` calls, as reads and writes hop off the main actor
    /// and back before they call.
    private func calls(_ count: Int, on page: Page, _ what: String = #function) async {
        for _ in 0..<2000 where page.calls.count < count {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(page.calls.count >= count, "waiting for \(count) calls in \(what)")
    }

    @Test func aChosenFileIsReadASliceAtATimeAsTheAppAsks() async throws {
        let page = Page()
        let (openFiles, _) = page.files.actions
        let opening = Task { await openFiles(types: ["csv"], allowsMultiple: false) }
        await calls(1, on: page)
        let choose = try #require(page.id(of: "chooseFiles"))
        #expect(page.calls.last?.arguments.dropFirst() == [.string("csv"), .bool(false)])
        page.answer(#"{"id":\#(choose),"files":[{"file":7,"name":"log.csv","size":6}]}"#)
        let file = try #require(await opening.value.first)
        #expect(file.name == "log.csv")
        #expect(file.size == 6)

        // Nothing is read until the app asks.
        #expect(page.calls.count == 1)
        let reading = Task { try await file.data(upTo: 100) }
        await calls(2, on: page)
        let read = try #require(page.id(of: "readFile"))
        #expect(page.calls.last?.arguments.dropFirst() == [.int(7), .int(0), .int(256 * 1024)])
        // "a,b\n" then the end of the file.
        page.answer(#"{"id":\#(read),"bytes":"YSxiCg=="}"#)
        await calls(3, on: page)
        let end = try #require(page.id(of: "readFile"))
        #expect(page.calls.last?.arguments.dropFirst() == [.int(7), .int(4), .int(256 * 1024)])
        page.answer(#"{"id":\#(end),"bytes":""}"#)
        #expect(try await reading.value == Array("a,b\n".utf8))
    }

    @Test func aReadThePageCantAnswerThrows() async throws {
        let page = Page()
        let (openFiles, _) = page.files.actions
        let opening = Task { await openFiles(types: [], allowsMultiple: false) }
        await calls(1, on: page)
        page.answer(
            #"{"id":\#(try #require(page.id(of: "chooseFiles"))),"files":[{"file":1,"name":"a"}]}"#)
        let file = try #require(await opening.value.first)
        #expect(file.size == nil)
        let reading = Task { try await file.data(upTo: 10) }
        await calls(2, on: page)
        page.answer(#"{"id":\#(try #require(page.id(of: "readFile"))),"error":"gone"}"#)
        await #expect(throws: FileError.unavailable("gone")) { try await reading.value }
    }

    @Test func aSaveKeepsFourChunksOnTheirWayAndWaitsForThePage() async throws {
        let page = Page()
        let (_, saveFile) = page.files.actions
        let choosing = Task { await saveFile(suggestedName: "out.txt", types: ["txt"]) }
        await calls(1, on: page)
        let save = try #require(page.id(of: "saveFile"))
        page.answer(#"{"id":\#(save),"name":"Field notes.txt"}"#)
        let destination = try #require(await choosing.value)
        #expect(destination.name == "Field notes.txt")

        var written = 0
        let writing = Task {
            for chunk in 0..<6 {
                try await destination.write([UInt8(chunk)])
                written += 1
            }
        }
        await calls(5, on: page)
        // Give a fifth write every chance to go out too soon.
        try await Task.sleep(for: .milliseconds(20))
        // Four on their way, and the fifth waits.
        let writes = page.calls.filter { $0.method == "writeFile" }
        #expect(writes.count == 4)
        #expect(written == 4)
        #expect(writes.first?.arguments.dropFirst() == [.int(Int64(save)), .bytes([0])])

        // The page takes the first: the fifth goes; then the rest.
        let first = try #require(
            writes.first.flatMap { if case .int(let id) = $0.arguments[0] { Int(id) } else { nil } }
        )
        page.answer(#"{"id":\#(first)}"#)
        await calls(6, on: page)
        #expect(page.calls.filter { $0.method == "writeFile" }.count == 5)
        for call in page.calls.filter({ $0.method == "writeFile" }).dropFirst() {
            if case .int(let id) = call.arguments[0] { page.answer(#"{"id":\#(id)}"#) }
        }
        await calls(7, on: page)
        for call in page.calls.filter({ $0.method == "writeFile" }).suffix(1) {
            if case .int(let id) = call.arguments[0] { page.answer(#"{"id":\#(id)}"#) }
        }
        try await writing.value
        #expect(written == 6)

        let finishing = Task { try await destination.finish() }
        await calls(8, on: page)
        page.answer(#"{"id":\#(try #require(page.id(of: "finishFile")))}"#)
        try await finishing.value
    }

    @Test func aWriteThePageCantTakeFailsTheSaveWhenItsFinished() async throws {
        let page = Page()
        let (_, saveFile) = page.files.actions
        let choosing = Task { await saveFile(suggestedName: "", types: []) }
        await calls(1, on: page)
        page.answer(#"{"id":\#(try #require(page.id(of: "saveFile"))),"name":"x"}"#)
        let destination = try #require(await choosing.value)
        try await destination.write([1])
        let write = try #require(page.id(of: "writeFile"))
        let finishing = Task { try await destination.finish() }
        try await Task.sleep(for: .milliseconds(20))
        page.answer(#"{"id":\#(write),"error":"disk full"}"#)
        await #expect(throws: FileError.unavailable("disk full")) { try await finishing.value }
        // The page is told to let it go.
        #expect(page.calls.last?.method == "cancelFile")
    }

    @Test func aCancelledSaveIsLetGoAndAChooserTheUserCancelledSavesNothing() async throws {
        let page = Page()
        let (_, saveFile) = page.files.actions
        let cancelled = Task { await saveFile(suggestedName: "", types: []) }
        await calls(1, on: page)
        page.answer(#"{"id":\#(try #require(page.id(of: "saveFile")))}"#)
        #expect(await cancelled.value == nil)

        let choosing = Task { await saveFile(suggestedName: "", types: []) }
        await calls(2, on: page)
        let save = try #require(page.id(of: "saveFile"))
        page.answer(#"{"id":\#(save),"name":"x"}"#)
        let destination = try #require(await choosing.value)
        await destination.cancel()
        #expect(page.calls.last?.method == "cancelFile")
        #expect(page.calls.last?.arguments == [.int(Int64(save))])
        await #expect(throws: FileError.self) { try await destination.write([1]) }
    }

    @Test func base64DecodesWhatBrowsersWriteAndRefusesTheRest() {
        #expect(Base64.decode("") == [])
        #expect(Base64.decode("YQ==") == Array("a".utf8))
        #expect(Base64.decode("YWI=") == Array("ab".utf8))
        #expect(Base64.decode("YWJj") == Array("abc".utf8))
        #expect(Base64.decode("/+8A") == [0xFF, 0xEF, 0x00])
        for invalid in ["Y", "YQ=", "Y=Q=", "YQ==YQ==", "Y!==", "=AAA"] {
            #expect(Base64.decode(invalid) == nil, "\(invalid)")
        }
    }
}
