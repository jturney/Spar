import Foundation
import SparCore
import Testing

@testable import SparNative

@MainActor
struct WindowPlacementsTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-sizes-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("windows.json")
    }

    @Test func aSizeInPointsBecomesWholeUnitsAtTheHostsScale() {
        let size = Size(width: 1000, height: 720)
        #expect(SavedWindowPlacement(size) == SavedWindowPlacement(width: 1000, height: 720))
        // Windows' pixels on a display scaled to 150% and 125%.
        #expect(
            SavedWindowPlacement(size, scale: 1.5)
                == SavedWindowPlacement(width: 1500, height: 1080))
        #expect(
            SavedWindowPlacement(Size(width: 801, height: 601), scale: 1.25)
                == SavedWindowPlacement(width: 1001, height: 751))
    }

    @Test func sizesOutliveTheStoreThatSavedThem() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = WindowPlacements(file: file)
        #expect(first["main"] == nil)
        first["main"] = SavedWindowPlacement(width: 700, height: 500)
        first["record"] = SavedWindowPlacement(
            x: 40, y: 60, width: 400, height: 300, isMaximized: true)

        let second = WindowPlacements(file: file)
        #expect(second["main"] == SavedWindowPlacement(width: 700, height: 500))
        #expect(
            second["record"]
                == SavedWindowPlacement(x: 40, y: 60, width: 400, height: 300, isMaximized: true))
        second["record"] = nil
        #expect(WindowPlacements(file: file)["record"] == nil)
    }

    @Test func anUnreadableFileStartsEmpty() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let sizes = WindowPlacements(file: file)
        #expect(sizes["main"] == nil)
        sizes["main"] = SavedWindowPlacement(width: 10, height: 20)
        #expect(WindowPlacements(file: file)["main"] == SavedWindowPlacement(width: 10, height: 20))
    }

    @Test func onWindowsTheFileIsInLocalAppData() {
        #expect(
            WindowPlacements.localAppDataFile(
                appName: "Post", environment: ["LOCALAPPDATA": "/local"])?.path
                == "/local/Post/windows.json")
        #expect(WindowPlacements.localAppDataFile(appName: "Post", environment: [:]) == nil)
    }

    @Test func theFileFollowsXDGsStateDirectory() {
        #expect(
            WindowPlacements.stateFile(
                appName: "Post", environment: ["XDG_STATE_HOME": "/s", "HOME": "/h"])?
                .path == "/s/Post/windows.json")
        #expect(
            WindowPlacements.stateFile(appName: "Post", environment: ["HOME": "/h"])?.path
                == "/h/.local/state/Post/windows.json")
        #expect(
            WindowPlacements.stateFile(
                appName: "Post", environment: ["XDG_STATE_HOME": "relative", "HOME": "/h"])?.path
                == "/h/.local/state/Post/windows.json",
            "XDG ignores a relative path")
        #expect(WindowPlacements.stateFile(appName: "Post", environment: [:]) == nil)
    }
}
