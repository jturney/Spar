import Foundation
import Testing

@testable import SparNative

@MainActor
struct WindowSizesTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-sizes-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("windows.json")
    }

    @Test func sizesOutliveTheStoreThatSavedThem() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = WindowSizes(file: file)
        #expect(first["main"] == nil)
        first["main"] = SavedWindowSize(width: 700, height: 500)
        first["record"] = SavedWindowSize(width: 400, height: 300, isMaximized: true)

        let second = WindowSizes(file: file)
        #expect(second["main"] == SavedWindowSize(width: 700, height: 500))
        #expect(second["record"] == SavedWindowSize(width: 400, height: 300, isMaximized: true))
        second["record"] = nil
        #expect(WindowSizes(file: file)["record"] == nil)
    }

    @Test func anUnreadableFileStartsEmpty() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let sizes = WindowSizes(file: file)
        #expect(sizes["main"] == nil)
        sizes["main"] = SavedWindowSize(width: 10, height: 20)
        #expect(WindowSizes(file: file)["main"] == SavedWindowSize(width: 10, height: 20))
    }

    @Test func theFileFollowsXDGsStateDirectory() {
        #expect(
            WindowSizes.stateFile(
                appName: "Post", environment: ["XDG_STATE_HOME": "/s", "HOME": "/h"])?
                .path == "/s/Post/windows.json")
        #expect(
            WindowSizes.stateFile(appName: "Post", environment: ["HOME": "/h"])?.path
                == "/h/.local/state/Post/windows.json")
        #expect(
            WindowSizes.stateFile(
                appName: "Post", environment: ["XDG_STATE_HOME": "relative", "HOME": "/h"])?.path
                == "/h/.local/state/Post/windows.json",
            "XDG ignores a relative path")
        #expect(WindowSizes.stateFile(appName: "Post", environment: [:]) == nil)
    }
}
