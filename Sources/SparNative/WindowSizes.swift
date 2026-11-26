// What a desktop host saves of each window group's first window, so it reopens as it was, on
// hosts whose toolkit doesn't save it itself.

#if !os(WASI)
    import Foundation

    /// A window's saved size, and whether it was maximized.
    package struct SavedWindowSize: Codable, Equatable, Sendable {
        package var width: Int
        package var height: Int
        package var isMaximized: Bool

        package init(width: Int, height: Int, isMaximized: Bool = false) {
            self.width = width
            self.height = height
            self.isMaximized = isMaximized
        }
    }

    /// The saved sizes of an app's windows, by window group id, in a JSON file.
    ///
    /// A missing or unreadable file starts empty; each change writes the file again.
    @MainActor
    package final class WindowSizes {
        /// The file, or `nil` to keep sizes only in memory.
        package let file: URL?
        private var sizes: [String: SavedWindowSize] = [:]

        package init(file: URL?) {
            self.file = file
            if let file, let data = try? Data(contentsOf: file),
                let saved = try? JSONDecoder().decode([String: SavedWindowSize].self, from: data)
            {
                sizes = saved
            }
        }

        package subscript(group: String) -> SavedWindowSize? {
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
                        "[Spar] warning: couldn't save window sizes to \(file.path): \(error)\n"
                            .utf8))
            }
        }

        /// Where an app keeps its window sizes on Linux: `windows.json` in its directory under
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
