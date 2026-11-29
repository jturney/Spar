// Files the user chooses: opened and read a chunk at a time, or saved a chunk at a time, wherever
// the app runs: on the desktop, in the browser, or on a server (docs/files.md). Bytes are
// [UInt8], so the core needs no Foundation, which would grow every Wasm app.

/// Why reading or saving a file failed.
public enum FileError: Error, Equatable, Sendable {
    /// The file is larger than the app asked to hold in memory at once.
    case tooLarge(limit: Int)
    /// The file can't be read or written any more: it was closed, or its connection ended, with
    /// the reason.
    case unavailable(String)
}

/// Where an opened file's bytes come from: a host reads the slice the app asks for.
package protocol FileReader: Sendable {
    /// Up to `length` bytes from `offset`; fewer at the end of the file, and none past it.
    func read(offset: Int, length: Int) async throws -> [UInt8]
}

/// Where a saved file's bytes go: a host writes each chunk, in order.
package protocol FileWriter: Sendable {
    /// Writes the next chunk, returning once the far end has taken it, so a fast app waits for
    /// a slow destination instead of filling memory.
    func write(_ data: [UInt8]) async throws
    /// Completes the file: only now does it appear where the user chose.
    func finish() async throws
    /// Discards what was written; the place the user chose is left as it was.
    func cancel() async
}

/// A file the user chose to open, read a chunk at a time, as the app asks.
///
/// ```swift
/// for file in await openFiles(types: ["csv"]) {
///     for try await chunk in file.bytes() {
///         parser.feed(chunk)
///     }
/// }
/// ```
public struct OpenedFile: Sendable {
    /// The file's name, without its folder.
    public let name: String
    /// The file's size in bytes, when the platform says.
    public let size: Int?
    package let reader: any FileReader

    package init(name: String, size: Int?, reader: any FileReader) {
        self.name = name
        self.size = size
        self.reader = reader
    }

    /// The file's bytes, a chunk at a time, read only as the loop asks for them, so a file of
    /// any size takes about one chunk of memory.
    ///
    /// - Parameter chunkSize: The most bytes each chunk holds.
    public func bytes(chunkSize: Int = 256 * 1024) -> FileBytes {
        FileBytes(reader: reader, chunkSize: max(1, chunkSize))
    }

    /// The whole file, for a file the app is willing to hold in memory.
    ///
    /// - Parameter limit: The most bytes to hold; a larger file throws ``FileError/tooLarge(limit:)``
    ///   without reading past it.
    public func data(upTo limit: Int) async throws -> [UInt8] {
        if let size, size > limit {
            throw FileError.tooLarge(limit: limit)
        }
        var data: [UInt8] = []
        for try await chunk in bytes() {
            guard data.count + chunk.count <= limit else {
                throw FileError.tooLarge(limit: limit)
            }
            data.append(contentsOf: chunk)
        }
        return data
    }
}

/// An opened file's bytes, a chunk at a time, each `[UInt8]`. Make one with ``OpenedFile/bytes(chunkSize:)``.
public struct FileBytes: AsyncSequence, Sendable {
    /// A chunk of the file's bytes.
    public typealias Element = [UInt8]

    let reader: any FileReader
    let chunkSize: Int

    /// Starts reading at the file's beginning.
    public func makeAsyncIterator() -> Iterator {
        Iterator(reader: reader, chunkSize: chunkSize)
    }

    /// Reads the next chunk when asked.
    public struct Iterator: AsyncIteratorProtocol {
        let reader: any FileReader
        let chunkSize: Int
        var offset = 0
        var isAtEnd = false

        /// The next chunk, read now, or `nil` at the end of the file.
        public mutating func next() async throws -> [UInt8]? {
            guard !isAtEnd else { return nil }
            let chunk = try await reader.read(offset: offset, length: chunkSize)
            guard !chunk.isEmpty else {
                isAtEnd = true
                return nil
            }
            offset += chunk.count
            return chunk
        }
    }
}

/// Where the user chose to save a file, written a chunk at a time.
///
/// ```swift
/// if let destination = await saveFile(suggestedName: "Report.csv", types: ["csv"]) {
///     for row in rows {
///         try await destination.write(Array(row.utf8))
///     }
///     try await destination.finish()
/// }
/// ```
///
/// The file appears where the user chose only when ``finish()`` succeeds; ``cancel()``, or a
/// failed write, leaves that place as it was. An app that does neither leaves nothing there.
public struct SaveDestination: Sendable {
    /// The file's name, as the user chose it.
    public let name: String
    package let writer: any FileWriter

    package init(name: String, writer: any FileWriter) {
        self.name = name
        self.writer = writer
    }

    /// Writes the next chunk. It returns once the destination has taken it, so writing faster
    /// than the destination can take waits rather than filling memory.
    public func write(_ data: [UInt8]) async throws {
        try await writer.write(data)
    }

    /// Completes the file, which only now appears where the user chose.
    public func finish() async throws {
        try await writer.finish()
    }

    /// Discards what was written.
    public func cancel() async {
        await writer.cancel()
    }
}

/// Asks the user to choose files to open, from ``EnvironmentValues/openFiles``, and opens them
/// to be read a chunk at a time.
///
/// It works wherever the app runs: the system's open panel on the desktop, the browser's file
/// chooser, and on a server, the panel or chooser of the desktop app or browser that shows it.
/// Unlike ``OpenPanelAction``, which returns paths, it returns the files themselves.
public struct OpenFilesAction: Sendable {
    package let handler:
        @MainActor @Sendable (_ types: [String], _ allowsMultiple: Bool) async -> [OpenedFile]

    package init(
        handler: @escaping @MainActor @Sendable ([String], Bool) async -> [OpenedFile]
    ) {
        self.handler = handler
    }

    /// Asks for files.
    ///
    /// - Parameters:
    ///   - types: The file name extensions allowed, such as `"csv"`; empty allows any file.
    ///   - allowsMultiple: Whether the user can choose more than one file.
    /// - Returns: The chosen files, or none if the user cancels.
    @MainActor public func callAsFunction(
        types: [String] = [], allowsMultiple: Bool = false
    ) async -> [OpenedFile] {
        await handler(types, allowsMultiple)
    }
}

/// Asks the user where to save a file, from ``EnvironmentValues/saveFile``, and saves it a chunk
/// at a time.
///
/// It works wherever the app runs, as ``OpenFilesAction`` does. Unlike ``SavePanelAction``,
/// which returns a path, it returns where to write.
public struct SaveFileAction: Sendable {
    package let handler:
        @MainActor @Sendable (_ suggestedName: String, _ types: [String]) async -> SaveDestination?

    package init(
        handler: @escaping @MainActor @Sendable (String, [String]) async -> SaveDestination?
    ) {
        self.handler = handler
    }

    /// Asks where to save.
    ///
    /// - Parameters:
    ///   - suggestedName: The file name to start with.
    ///   - types: The file name extensions allowed; empty allows any.
    /// - Returns: Where to write, or `nil` if the user cancels.
    @MainActor public func callAsFunction(
        suggestedName: String = "", types: [String] = []
    ) async -> SaveDestination? {
        await handler(suggestedName, types)
    }

    /// Asks where to save, and saves `data` there.
    ///
    /// - Returns: Whether the file was saved; `false` if the user cancelled.
    @discardableResult
    @MainActor public func callAsFunction(
        _ data: [UInt8], suggestedName: String = "", types: [String] = []
    ) async throws -> Bool {
        guard let destination = await handler(suggestedName, types) else { return false }
        do {
            try await destination.write(data)
            try await destination.finish()
        } catch {
            await destination.cancel()
            throw error
        }
        return true
    }
}

private struct OpenFilesKey: EnvironmentKey {
    static let defaultValue = OpenFilesAction { _, _ in
        print("[Spar] warning: opening files isn't available on this platform")
        return []
    }
}

private struct SaveFileKey: EnvironmentKey {
    static let defaultValue = SaveFileAction { _, _ in
        print("[Spar] warning: saving files isn't available on this platform")
        return nil
    }
}

extension EnvironmentValues {
    /// Asks the user for files to open, and opens them; see ``OpenFilesAction``.
    public var openFiles: OpenFilesAction {
        get { self[OpenFilesKey.self] }
        set { self[OpenFilesKey.self] = newValue }
    }

    /// Asks the user where to save a file, and saves it; see ``SaveFileAction``.
    public var saveFile: SaveFileAction {
        get { self[SaveFileKey.self] }
        set { self[SaveFileKey.self] = newValue }
    }
}
