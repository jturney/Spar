#if !os(WASI)
    import Foundation
    import SparCore
    import Testing

    @testable import SparNative

    @MainActor
    @Suite struct LocalFilesTests {
        private let folder: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-files-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        private func file(_ name: String, _ contents: Data) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try contents.write(to: url)
            return url
        }

        /// Everything in the folder, hidden files included.
        private func names() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        }

        @Test func aFileIsReadAChunkAtATimeAsTheLoopAsks() async throws {
            let contents = Data((0..<10_000).map { UInt8($0 % 251) })
            let opened = LocalFiles.open(try file("readings.bin", contents).path)
            #expect(opened.name == "readings.bin")
            #expect(opened.size == 10_000)
            var chunks: [[UInt8]] = []
            for try await chunk in opened.bytes(chunkSize: 4096) {
                chunks.append(chunk)
            }
            #expect(chunks.map(\.count) == [4096, 4096, 1808])
            #expect(Data(chunks.joined()) == contents)
            #expect(try await opened.data(upTo: 10_000) == Array(contents))
            await #expect(throws: FileError.tooLarge(limit: 9_999)) {
                try await opened.data(upTo: 9_999)
            }
        }

        @Test func aFileThatsGoneCantBeRead() async throws {
            let url = try file("gone.txt", Data("x".utf8))
            let opened = LocalFiles.open(url.path)
            try FileManager.default.removeItem(at: url)
            await #expect(throws: FileError.self) {
                for try await _ in opened.bytes() {}
            }
        }

        @Test func aSavedFileAppearsOnlyOnceItsFinished() async throws {
            let destination = LocalFiles.save(folder.appendingPathComponent("report.csv").path)
            #expect(destination.name == "report.csv")
            try await destination.write(Array("date,amount\n".utf8))
            try await destination.write(Array("2026-11-29,12\n".utf8))
            #expect(try !names().contains("report.csv"), "not until it's finished")
            try await destination.finish()
            #expect(try names() == ["report.csv"], "and nothing else is left behind")
            #expect(
                try String(contentsOf: folder.appendingPathComponent("report.csv"), encoding: .utf8)
                    == "date,amount\n2026-11-29,12\n")
            await #expect(throws: FileError.self) {
                try await destination.write(Array("more".utf8))
            }
        }

        @Test func aCancelledSaveLeavesTheFileThatWasThere() async throws {
            let existing = try file("report.csv", Data("old".utf8))
            let destination = LocalFiles.save(existing.path)
            try await destination.write(Array("new".utf8))
            await destination.cancel()
            #expect(try names() == ["report.csv"])
            #expect(try Data(contentsOf: existing) == Data("old".utf8))

            // A finished save replaces it.
            let again = LocalFiles.save(existing.path)
            try await again.write(Array("new".utf8))
            try await again.finish()
            #expect(try Data(contentsOf: existing) == Data("new".utf8))
        }

        @Test func savingAllAtOnceWritesAndFinishes() async throws {
            let path = folder.appendingPathComponent("all.txt").path
            let (_, saveFile) = LocalFiles.actions(
                openPanel: OpenPanelAction { _, _ in [] },
                savePanel: SavePanelAction { _, _ in path })
            #expect(try await saveFile(Array("whole".utf8), suggestedName: "all.txt"))
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data("whole".utf8))
            // The user cancelling the panel saves nothing.
            let (_, cancelled) = LocalFiles.actions(
                openPanel: OpenPanelAction { _, _ in [] },
                savePanel: SavePanelAction { _, _ in nil })
            #expect(try await !cancelled(Array("x".utf8), suggestedName: "x.txt"))
        }

        @Test func aSaveThatFailsLeavesNothingBehind() async throws {
            // A folder that isn't there can't be saved into.
            let destination = LocalFiles.save(
                folder.appendingPathComponent("missing/report.csv").path)
            await #expect(throws: FileError.self) {
                try await destination.write(Array("x".utf8))
            }
            await destination.cancel()
            #expect(try names().isEmpty)
        }
    }
#endif
