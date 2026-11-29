// What a desktop host saves of each window group's first window, so it reopens as it was, on
// hosts whose toolkit doesn't save it itself.

#if !os(WASI)
    import Foundation
    import SparCore

    /// Where a window was: its size, its position where the platform lets an app place windows
    /// (Windows, not GTK 4), and whether it was maximized. The size and position are the
    /// window's when it isn't maximized.
    package struct SavedWindowPlacement: Codable, Equatable, Sendable {
        package var x: Int?
        package var y: Int?
        package var width: Int
        package var height: Int
        package var isMaximized: Bool

        /// A size to open at, wherever the system places the window: `size` in points, as whole
        /// units of a host that counts in `scale` units a point, such as Windows' pixels on a
        /// display scaled to 150%.
        package init(_ size: Size, scale: Double = 1) {
            self.init(
                width: Int((size.width * scale).rounded()),
                height: Int((size.height * scale).rounded()))
        }

        package init(
            x: Int? = nil, y: Int? = nil, width: Int, height: Int, isMaximized: Bool = false
        ) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.isMaximized = isMaximized
        }
    }

    /// The saved placements of an app's windows, by window group id, in a JSON file.
    ///
    /// A missing or unreadable file starts empty; each change writes the file again.
    @MainActor
    package final class WindowPlacements {
        /// The file, or `nil` to keep placements only in memory.
        package let file: URL?
        private var sizes: [String: SavedWindowPlacement] = [:]

        package init(file: URL?) {
            self.file = file
            if let file, let data = try? Data(contentsOf: file),
                let saved = try? JSONDecoder().decode(
                    [String: SavedWindowPlacement].self, from: data)
            {
                sizes = saved
            }
        }

        package subscript(group: String) -> SavedWindowPlacement? {
            get { sizes[group] }
            set {
                sizes[group] = newValue
                save()
            }
        }

        private func save() {
            guard let file else { return }
            do {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                try encoder.encode(sizes).write(to: file, options: .atomic)
            } catch {
                FileHandle.standardError.write(
                    Data(
                        "[Spar] warning: couldn't save window placements to \(file.path): \(error)\n"
                            .utf8))
            }
        }

        /// Where an app keeps its window placements on Windows: `windows.json` in its directory
        /// under `%LOCALAPPDATA%`.
        package static func localAppDataFile(
            appName: String, environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> URL? {
            guard let local = environment["LOCALAPPDATA"], !local.isEmpty else { return nil }
            return URL(fileURLWithPath: local, isDirectory: true)
                .appendingPathComponent(appName, isDirectory: true)
                .appendingPathComponent("windows.json")
        }

        /// Where an app keeps its window placements on Linux: `windows.json` in its directory under
        /// `$XDG_STATE_HOME`, which defaults to `~/.local/state`.
        package static func stateFile(
            appName: String, environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> URL? {
            let state: URL
            if let home = environment["XDG_STATE_HOME"], home.hasPrefix("/") {
                state = URL(fileURLWithPath: home, isDirectory: true)
            } else if let home = environment["HOME"], !home.isEmpty {
                state = URL(fileURLWithPath: home, isDirectory: true)
                    .appendingPathComponent(".local/state", isDirectory: true)
            } else {
                return nil
            }
            return state.appendingPathComponent(appName, isDirectory: true)
                .appendingPathComponent("windows.json")
        }
    }
#endif
