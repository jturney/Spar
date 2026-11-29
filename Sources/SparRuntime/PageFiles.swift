// Files the app opens and saves through its page, where the app's Swift runs apart from the
// user's machine's panels: in the browser, and on a server (docs/files.md). The page asks the user,
// reads the slices this asks for, and saves the chunks this sends.

import SparCore
import SparProtocol

/// A runtime's files opened and saved through its page.
///
/// Each request is a call on the root (`docs/protocol.md`, "Files") with an id, which the page
/// answers with a `sparfile` event on the root carrying the answer's JSON text. Reads are pulled a
/// slice at a time, as the app asks; a save keeps up to ``writeWindow`` chunks on their way, and
/// each write waits once that many are.
@MainActor
package final class PageFiles {
    /// How many chunks of a save may be on their way to the page at once.
    package static let writeWindow = 4

    /// Sends a call to the page's root.
    private let call: @MainActor (String, [PatchBatchBuilder.Value]) -> Void
    private var nextRequest = 1
    /// Requests waiting for their answers, by id.
    private var waiting: [Int: CheckedContinuation<[String: JSONValue], Never>] = [:]

    /// A save under way: its chunks on their way, the writes waiting for room, and its first
    /// failure.
    private struct Save {
        var inFlight = 0
        var waitingForRoom: [CheckedContinuation<Void, Never>] = []
        var waitingForAll: [CheckedContinuation<Void, Never>] = []
        var failure: String?
    }
    private var saves: [Int: Save] = [:]
    /// Which save each write's answer belongs to.
    private var writes: [Int: Int] = [:]

    package init(call: @escaping @MainActor (String, [PatchBatchBuilder.Value]) -> Void) {
        self.call = call
    }

    /// The actions a view's environment gets.
    package var actions: (OpenFilesAction, SaveFileAction) {
        (
            OpenFilesAction { [weak self] types, allowsMultiple in
                await self?.open(types: types, allowsMultiple: allowsMultiple) ?? []
            },
            SaveFileAction { [weak self] name, types in
                await self?.save(suggestedName: name, types: types)
            }
        )
    }

    /// An answer from the page: the JSON text of a `sparfile` event.
    package func receive(_ text: String) {
        guard case .object(let answer)? = try? JSONValue(parsing: text),
            case .number(let number)? = answer["id"], let id = Int(exactly: number)
        else { return }
        if let save = writes.removeValue(forKey: id) {
            written(save, failure: Self.failure(answer))
        } else if let continuation = waiting.removeValue(forKey: id) {
            continuation.resume(returning: answer)
        }
    }

    // MARK: Opening

    private func open(types: [String], allowsMultiple: Bool) async -> [OpenedFile] {
        let answer = await request(
            "chooseFiles", [.string(types.joined(separator: ",")), .bool(allowsMultiple)])
        guard case .array(let files)? = answer["files"] else { return [] }
        return files.compactMap { file in
            guard case .object(let fields) = file,
                case .number(let handle)? = fields["file"], let handle = Int(exactly: handle),
                case .string(let name)? = fields["name"]
            else { return nil }
            var size: Int?
            if case .number(let bytes)? = fields["size"] {
                size = Int(exactly: bytes)
            }
            return OpenedFile(
                name: name, size: size, reader: PageFileReader(files: self, file: handle))
        }
    }

    fileprivate func read(_ file: Int, offset: Int, length: Int) async throws -> [UInt8] {
        let answer = await request(
            "readFile", [.int(Int64(file)), .int(Int64(offset)), .int(Int64(length))])
        if let failure = Self.failure(answer) {
            throw FileError.unavailable(failure)
        }
        guard case .string(let text)? = answer["bytes"], let bytes = Base64.decode(text) else {
            throw FileError.unavailable("the page answered a read with no bytes")
        }
        return bytes
    }

    fileprivate func release(_ file: Int) {
        call("releaseFile", [.int(Int64(file))])
    }

    // MARK: Saving

    private func save(suggestedName: String, types: [String]) async -> SaveDestination? {
        let id = nextRequest
        let answer = await request(
            "saveFile", [.string(suggestedName), .string(types.joined(separator: ","))])
        guard case .string(let name)? = answer["name"] else { return nil }
        saves[id] = Save()
        return SaveDestination(name: name, writer: PageFileWriter(files: self, save: id))
    }

    fileprivate func write(_ save: Int, _ bytes: [UInt8]) async throws {
        while let current = saves[save], current.failure == nil,
            current.inFlight >= Self.writeWindow
        {
            await withCheckedContinuation { saves[save]?.waitingForRoom.append($0) }
        }
        guard let current = saves[save] else {
            throw FileError.unavailable("the file is already saved or cancelled")
        }
        if let failure = current.failure {
            throw FileError.unavailable(failure)
        }
        let id = nextRequest
        nextRequest += 1
        writes[id] = save
        saves[save]?.inFlight += 1
        call("writeFile", [.int(Int64(id)), .int(Int64(save)), .bytes(bytes)])
    }

    /// A write's answer: room for the next, and its failure, if it failed.
    private func written(_ save: Int, failure: String?) {
        guard var current = saves[save] else { return }
        current.inFlight -= 1
        if current.failure == nil {
            current.failure = failure
        }
        let room = current.waitingForRoom
        current.waitingForRoom = []
        let all = current.inFlight == 0 ? current.waitingForAll : []
        if current.inFlight == 0 {
            current.waitingForAll = []
        }
        saves[save] = current
        room.forEach { $0.resume() }
        all.forEach { $0.resume() }
    }

    fileprivate func finish(_ save: Int) async throws {
        guard saves[save] != nil else { return }
        if saves[save]?.inFlight ?? 0 > 0 {
            await withCheckedContinuation { saves[save]?.waitingForAll.append($0) }
        }
        let failure = saves[save]?.failure
        saves[save] = nil
        if let failure {
            call("cancelFile", [.int(Int64(save))])
            throw FileError.unavailable(failure)
        }
        let answer = await request("finishFile", [.int(Int64(save))])
        if let failure = Self.failure(answer) {
            throw FileError.unavailable(failure)
        }
    }

    fileprivate func cancel(_ save: Int) {
        guard let current = saves.removeValue(forKey: save) else { return }
        // Writes waiting for room give up; answers still on their way are ignored.
        current.waitingForRoom.forEach { $0.resume() }
        current.waitingForAll.forEach { $0.resume() }
        call("cancelFile", [.int(Int64(save))])
    }

    // MARK: Requests

    /// Sends a call whose first argument is a new request id, and waits for its answer.
    private func request(_ method: String, _ arguments: [PatchBatchBuilder.Value]) async
        -> [String: JSONValue]
    {
        let id = nextRequest
        nextRequest += 1
        return await withCheckedContinuation { continuation in
            waiting[id] = continuation
            call(method, [.int(Int64(id))] + arguments)
        }
    }

    private static func failure(_ answer: [String: JSONValue]) -> String? {
        if case .string(let failure)? = answer["error"] { return failure }
        return nil
    }
}

/// Reads an opened file through the page; when the app is done with it, the page lets it go.
private final class PageFileReader: FileReader {
    private let files: PageFiles
    private let file: Int

    init(files: PageFiles, file: Int) {
        self.files = files
        self.file = file
    }

    deinit {
        Task { @MainActor [files, file] in files.release(file) }
    }

    func read(offset: Int, length: Int) async throws -> [UInt8] {
        try await files.read(file, offset: offset, length: length)
    }
}

/// Saves a file through the page.
private final class PageFileWriter: FileWriter {
    private let files: PageFiles
    private let save: Int

    init(files: PageFiles, save: Int) {
        self.files = files
        self.save = save
    }

    func write(_ data: [UInt8]) async throws {
        try await files.write(save, data)
    }

    func finish() async throws {
        try await files.finish(save)
    }

    func cancel() async {
        await files.cancel(save)
    }
}
