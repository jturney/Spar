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
///
/// On a server, a read's answer may be lost with a dropped connection, since it doesn't travel
/// with the page's counted messages; ``askAgain()`` asks for every read still unanswered. Reads
/// change nothing, so an answer that comes twice is ignored. ``limits`` caps how many files a
/// session holds and how fast it reads them.
@MainActor
package final class PageFiles {
    /// How many chunks of a save may be on their way to the page at once.
    package static let writeWindow = 4

    /// What the files may use, where the runtime's host limits them, as a server does.
    package struct Limits: Sendable {
        /// How many files may be open at once: chosen files the app holds, and saves under way.
        package var openFiles: Int
        /// How many bytes a second the page may be asked to read, on average.
        package var bytesPerSecond: Int

        package init(openFiles: Int, bytesPerSecond: Int) {
            self.openFiles = openFiles
            self.bytesPerSecond = bytesPerSecond
        }
    }

    /// The limits, if any; set before the app first opens a file.
    package var limits: Limits?
    /// Reports what the app should know but can't be told, such as files past the limit.
    package var report: @MainActor (String) -> Void = { _ in }

    /// Sends a call to the page's root.
    private let call: @MainActor (String, [PatchBatchBuilder.Value]) -> Void
    private var nextRequest = 1
    /// Requests waiting for their answers, by id.
    private var waiting: [Int: CheckedContinuation<[String: JSONValue], Never>] = [:]
    /// The reads waiting for their answers, by id, to ask for again.
    private var reads: [Int: [PatchBatchBuilder.Value]] = [:]
    /// The chosen files the app still holds.
    private var opened: Set<Int> = []
    /// The read rate's bucket of bytes, and when it was last filled.
    private var readBudget: Double?
    private var budgetFilled: ContinuousClock.Instant?

    /// A save under way: how far it's written, its chunks on their way, the writes waiting for
    /// room, and its first failure.
    private struct Save {
        var offset = 0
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

    /// An answer from the page: the JSON text of a `sparfile` event, or of a read's answer that
    /// came some other way.
    package func receive(_ text: String) {
        guard case .object(let answer)? = try? JSONValue(parsing: text),
            case .number(let number)? = answer["id"], let id = Int(exactly: number)
        else { return }
        if let save = writes.removeValue(forKey: id) {
            written(save, failure: Self.failure(answer))
        } else if let continuation = waiting.removeValue(forKey: id) {
            reads[id] = nil
            continuation.resume(returning: answer)
        }
    }

    /// Asks the page again for every read still unanswered, as after the page reconnects, when
    /// an answer may have been lost.
    package func askAgain() {
        for (id, arguments) in reads.sorted(by: { $0.key < $1.key }) {
            call("readFile", [.int(Int64(id))] + arguments)
        }
    }

    /// How many files are open: chosen files the app holds, and saves under way.
    private var openCount: Int { opened.count + saves.count }

    // MARK: Opening

    private func open(types: [String], allowsMultiple: Bool) async -> [OpenedFile] {
        if let limits, openCount >= limits.openFiles {
            report("the app can't open more files: it has \(limits.openFiles) open already")
            return []
        }
        let answer = await request(
            "chooseFiles", [.string(types.joined(separator: ",")), .bool(allowsMultiple)])
        guard case .array(let files)? = answer["files"] else { return [] }
        var chosen: [OpenedFile] = []
        for file in files {
            guard case .object(let fields) = file,
                case .number(let handle)? = fields["file"], let handle = Int(exactly: handle),
                case .string(let name)? = fields["name"]
            else { continue }
            if let limits, openCount >= limits.openFiles {
                // Past the limit: the page lets it go, and the app never sees it.
                report("\(name) wasn't opened: the app has \(limits.openFiles) files open")
                release(handle)
                continue
            }
            var size: Int?
            if case .number(let bytes)? = fields["size"] {
                size = Int(exactly: bytes)
            }
            opened.insert(handle)
            chosen.append(
                OpenedFile(
                    name: name, size: size, reader: PageFileReader(files: self, file: handle)))
        }
        return chosen
    }

    fileprivate func read(_ file: Int, offset: Int, length: Int) async throws -> [UInt8] {
        await waitForBudget(length)
        let arguments: [PatchBatchBuilder.Value] = [
            .int(Int64(file)), .int(Int64(offset)), .int(Int64(length)),
        ]
        let answer = await request("readFile", arguments, isRead: true)
        if let failure = Self.failure(answer) {
            throw FileError.unavailable(failure)
        }
        guard case .string(let text)? = answer["bytes"], let bytes = Base64.decode(text) else {
            throw FileError.unavailable("the page answered a read with no bytes")
        }
        return bytes
    }

    /// Waits until the read rate allows `length` more bytes: a bucket of a second's worth,
    /// filling at the rate.
    private func waitForBudget(_ length: Int) async {
        guard let rate = limits?.bytesPerSecond, rate > 0 else { return }
        let clock = ContinuousClock()
        let capacity = Double(rate)
        while true {
            let now = clock.now
            var budget = readBudget ?? capacity
            if let filled = budgetFilled {
                let elapsed = filled.duration(to: now)
                let seconds =
                    Double(elapsed.components.seconds)
                    + Double(elapsed.components.attoseconds) / 1e18
                budget = min(capacity, budget + seconds * capacity)
            }
            budgetFilled = now
            // A read larger than the bucket waits for a full one.
            let needed = min(Double(length), capacity)
            if budget >= needed {
                readBudget = budget - Double(length)
                return
            }
            readBudget = budget
            let wait = (needed - budget) / capacity
            try? await Task.sleep(for: .milliseconds(Int((wait * 1000).rounded(.up))))
        }
    }

    fileprivate func release(_ file: Int) {
        opened.remove(file)
        call("releaseFile", [.int(Int64(file))])
    }

    // MARK: Saving

    private func save(suggestedName: String, types: [String]) async -> SaveDestination? {
        if let limits, openCount >= limits.openFiles {
            report("the app can't save a file: it has \(limits.openFiles) files open")
            return nil
        }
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
        saves[save]?.offset += bytes.count
        // The offset lets the page take a chunk that comes twice only once.
        call(
            "writeFile",
            [.int(Int64(id)), .int(Int64(save)), .int(Int64(current.offset)), .bytes(bytes)])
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

    /// Sends a call whose first argument is a new request id, and waits for its answer; a read is
    /// kept to ask for again.
    private func request(
        _ method: String, _ arguments: [PatchBatchBuilder.Value], isRead: Bool = false
    ) async -> [String: JSONValue] {
        let id = nextRequest
        nextRequest += 1
        return await withCheckedContinuation { continuation in
            waiting[id] = continuation
            if isRead {
                reads[id] = arguments
            }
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
