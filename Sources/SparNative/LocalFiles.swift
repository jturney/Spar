// Files a desktop app opens and saves on its own machine: the system's panels choose them, and
// they're read and written a chunk at a time (docs/files.md).

#if !os(WASI)
    import Foundation
    import SparCore

    #if os(Windows)
        import WinSDK
    #endif

    /// Opening and saving files on the machine the app runs on, through its panels.
    package enum LocalFiles {
        /// The file actions a window's views see: the host's panels choose, and the files are
        /// read and written here.
        package static func actions(
            openPanel: OpenPanelAction, savePanel: SavePanelAction
        ) -> (OpenFilesAction, SaveFileAction) {
            (
                OpenFilesAction { types, allowsMultiple in
                    await openPanel(types: types, allowsMultiple: allowsMultiple).map(open)
                },
                SaveFileAction { name, types in
                    await savePanel(suggestedName: name, types: types).map(save)
                }
            )
        }

        /// A file to read.
        package static func open(_ path: String) -> OpenedFile {
            let url = URL(fileURLWithPath: path)
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size])
                .flatMap { ($0 as? NSNumber)?.intValue }
            return OpenedFile(name: url.lastPathComponent, size: size, reader: LocalFileReader(url))
        }

        /// A place to save a file.
        package static func save(_ path: String) -> SaveDestination {
            let url = URL(fileURLWithPath: path)
            return SaveDestination(name: url.lastPathComponent, writer: LocalFileWriter(url))
        }
    }

    /// Reads a file on this machine, a slice at a time.
    package actor LocalFileReader: FileReader {
        private let url: URL
        private var handle: FileHandle?

        package init(_ url: URL) {
            self.url = url
        }

        deinit {
            try? handle?.close()
        }

        package func read(offset: Int, length: Int) async throws -> [UInt8] {
            do {
                let handle = try self.handle ?? FileHandle(forReadingFrom: url)
                self.handle = handle
                try handle.seek(toOffset: UInt64(max(0, offset)))
                return try handle.read(upToCount: max(0, length)).map(Array.init) ?? []
            } catch {
                throw FileError.unavailable("\(url.lastPathComponent) can't be read: \(error)")
            }
        }
    }

    /// Writes a file on this machine: into a hidden file beside the destination, which takes the
    /// destination's place only when it's finished, so a save that's cancelled or fails leaves
    /// what was there before.
    package actor LocalFileWriter: FileWriter {
        private let destination: URL
        private let partial: URL
        private var handle: FileHandle?
        private var isDone = false

        package init(_ destination: URL) {
            self.destination = destination
            partial = destination.deletingLastPathComponent().appendingPathComponent(
                ".\(destination.lastPathComponent).\(UUID().uuidString).part")
        }

        deinit {
            // Neither finished nor cancelled: what was written goes, and the destination stays.
            if !isDone {
                try? handle?.close()
                try? FileManager.default.removeItem(at: partial)
            }
        }

        package func write(_ data: [UInt8]) async throws {
            guard !isDone else {
                throw FileError.unavailable("\(destination.lastPathComponent) is already saved")
            }
            do {
                try openedHandle().write(contentsOf: Data(data))
            } catch {
                throw FileError.unavailable(
                    "\(destination.lastPathComponent) can't be written: \(error)")
            }
        }

        package func finish() async throws {
            guard !isDone else { return }
            do {
                let handle = try openedHandle()
                try handle.synchronize()
                try handle.close()
                self.handle = nil
                try Self.replace(destination, with: partial)
                isDone = true
            } catch {
                await cancel()
                throw FileError.unavailable(
                    "\(destination.lastPathComponent) can't be saved: \(error)")
            }
        }

        /// Puts the finished file in the destination's place, replacing what was there, in one step.
        private static func replace(_ destination: URL, with finished: URL) throws {
            #if os(Windows)
                // Foundation's `replaceItemAt` isn't implemented on Windows; `MoveFileExW`
                // replaces in one step on the same volume, where the hidden file is.
                let moved = finished.withUnsafeFileSystemRepresentation { from in
                    destination.withUnsafeFileSystemRepresentation { to in
                        guard let from, let to else { return false }
                        return String(cString: from).withCString(encodedAs: UTF16.self) { from in
                            String(cString: to).withCString(encodedAs: UTF16.self) { to in
                                MoveFileExW(
                                    from, to,
                                    DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
                                ).boolValue
                            }
                        }
                    }
                }
                guard moved else {
                    throw CocoaError(
                        .fileWriteUnknown,
                        userInfo: [NSLocalizedDescriptionKey: "error \(GetLastError())"])
                }
            #else
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: finished)
                } else {
                    try FileManager.default.moveItem(at: finished, to: destination)
                }
            #endif
        }

        package func cancel() async {
            isDone = true
            try? handle?.close()
            handle = nil
            try? FileManager.default.removeItem(at: partial)
        }

        /// The hidden file, made on the first write, or on finishing a file nothing was written
        /// to, which is saved empty.
        private func openedHandle() throws -> FileHandle {
            if let handle { return handle }
            guard FileManager.default.createFile(atPath: partial.path, contents: nil) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let handle = try FileHandle(forWritingTo: partial)
            self.handle = handle
            return handle
        }
    }
#endif
