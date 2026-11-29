// Files a desktop app opens and saves for a server's page: the page hands it the app's file calls,
// its panels choose the files, and they're read and written on this machine
// (docs/server.md, "Desktop apps on a server").

#if !os(WASI)
    import Foundation
    import SparCore

    /// A file call a server's page hands its desktop app: one of the calls on the app's root
    /// (`docs/protocol.md`, "Files"), with a chunk's bytes as base64.
    package struct RemoteFileCall: Equatable, Sendable, Decodable {
        package enum Argument: Equatable, Sendable, Decodable {
            case bool(Bool)
            case int(Int)
            case string(String)

            package init(from decoder: any Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let bool = try? value.decode(Bool.self) {
                    self = .bool(bool)
                } else if let int = try? value.decode(Int.self) {
                    self = .int(int)
                } else {
                    self = .string(try value.decode(String.self))
                }
            }
        }

        package var method: String
        package var args: [Argument]

        package init(method: String, args: [Argument]) {
            self.method = method
            self.args = args
        }

        /// The argument types each call takes, in order: the renderer's own, with bytes as text.
        private static let shapes: [String: [String]] = [
            "chooseFiles": ["int", "string", "bool"],
            "readFile": ["int", "int", "int", "int"],
            "releaseFile": ["int"],
            "saveFile": ["int", "string", "string"],
            "writeFile": ["int", "int", "int", "string"],
            "finishFile": ["int", "int"],
            "cancelFile": ["int"],
        ]

        /// Whether it's a call the desktop app knows, with the arguments it takes.
        package var isValid: Bool {
            guard let shape = Self.shapes[method], shape.count == args.count else { return false }
            return zip(shape, args).allSatisfy { type, argument in
                switch argument {
                case .bool: type == "bool"
                case .int: type == "int"
                case .string: type == "string"
                }
            }
        }
    }

    /// The files one window's page opened and is saving through its desktop app.
    ///
    /// Its answers are the page's own (`docs/protocol.md`, "Files"). A save's chunks are written in
    /// order, each at the offset the page says: a chunk that came before is taken once, and one
    /// out of order fails the write.
    @MainActor
    package final class RemoteFiles {
        /// The most bytes one read answers with, as on the page.
        package static let largestRead = 512 * 1024

        private let openPanel: @MainActor ([String], Bool) async -> [String]
        private let savePanel: @MainActor (String, [String]) async -> String?
        private let answer: @MainActor ([String: Any]) -> Void

        private var opened: [Int: LocalFileReader] = [:]
        private var nextFile = 1

        /// A save under way: where it goes, how much it's been given, and its last step, which
        /// the next waits for.
        private struct Save {
            let writer: LocalFileWriter
            var written = 0
            var last: Task<Void, Never>?
        }
        private var saves: [Int: Save] = [:]

        package init(
            openPanel: @escaping @MainActor ([String], Bool) async -> [String],
            savePanel: @escaping @MainActor (String, [String]) async -> String?,
            answer: @escaping @MainActor ([String: Any]) -> Void
        ) {
            self.openPanel = openPanel
            self.savePanel = savePanel
            self.answer = answer
        }

        /// Runs a call the page handed over; one that isn't valid is ignored.
        package func run(_ call: RemoteFileCall) {
            guard call.isValid else { return }
            let ints = call.args.map { if case .int(let value) = $0 { value } else { 0 } }
            let strings = call.args.map { if case .string(let value) = $0 { value } else { "" } }
            switch call.method {
            case "chooseFiles":
                let multiple = call.args[2] == .bool(true)
                Task { await choose(ints[0], types: Self.types(strings[1]), multiple: multiple) }
            case "readFile":
                Task { await read(ints[0], file: ints[1], offset: ints[2], length: ints[3]) }
            case "releaseFile":
                opened[ints[0]] = nil
            case "saveFile":
                Task { await save(ints[0], name: strings[1], types: Self.types(strings[2])) }
            case "writeFile":
                write(ints[0], save: ints[1], offset: ints[2], base64: strings[3])
            case "finishFile":
                finish(ints[0], save: ints[1])
            case "cancelFile":
                cancel(ints[0])
            default:
                break
            }
        }

        /// What went wrong, as the page says it.
        nonisolated private static func reason(_ error: any Error) -> String {
            if case .unavailable(let reason)? = error as? FileError { return reason }
            return "\(error)"
        }

        private static func types(_ list: String) -> [String] {
            list.split(separator: ",").map(String.init)
        }

        private func choose(_ id: Int, types: [String], multiple: Bool) async {
            let paths = await openPanel(types, multiple)
            let files: [[String: Any]] = paths.map { path in
                let handle = nextFile
                nextFile += 1
                let url = URL(fileURLWithPath: path)
                opened[handle] = LocalFileReader(url)
                var file: [String: Any] = ["file": handle, "name": url.lastPathComponent]
                if let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size])
                    .flatMap({ ($0 as? NSNumber)?.intValue })
                {
                    file["size"] = size
                }
                return file
            }
            answer(["id": id, "files": files])
        }

        private func read(_ id: Int, file: Int, offset: Int, length: Int) async {
            guard let reader = opened[file] else {
                answer(["id": id, "error": "the file isn't open"])
                return
            }
            do {
                let bytes = try await reader.read(
                    offset: offset, length: min(max(0, length), Self.largestRead))
                answer(["id": id, "bytes": Data(bytes).base64EncodedString()])
            } catch {
                answer(["id": id, "error": Self.reason(error)])
            }
        }

        private func save(_ id: Int, name: String, types: [String]) async {
            guard let path = await savePanel(name, types) else {
                answer(["id": id])
                return
            }
            let url = URL(fileURLWithPath: path)
            saves[id] = Save(writer: LocalFileWriter(url))
            answer(["id": id, "name": url.lastPathComponent])
        }

        private func write(_ id: Int, save: Int, offset: Int, base64: String) {
            guard let current = saves[save] else {
                answer(["id": id, "error": "the file isn't being saved"])
                return
            }
            guard let data = Data(base64Encoded: base64) else {
                answer(["id": id, "error": "the chunk isn't base64"])
                return
            }
            if offset + data.count <= current.written {
                answer(["id": id])
                return
            }
            guard offset == current.written else {
                answer([
                    "id": id,
                    "error":
                        "the file can't be written: a chunk at \(offset) came, at \(current.written) was next",
                ])
                return
            }
            saves[save]?.written += data.count
            let writer = current.writer
            let previous = current.last
            saves[save]?.last = Task { [answer] in
                await previous?.value
                do {
                    try await writer.write(Array(data))
                    answer(["id": id])
                } catch {
                    answer(["id": id, "error": Self.reason(error)])
                }
            }
        }

        private func finish(_ id: Int, save: Int) {
            guard let current = saves.removeValue(forKey: save) else {
                answer(["id": id, "error": "the file isn't being saved"])
                return
            }
            Task { [answer] in
                await current.last?.value
                do {
                    try await current.writer.finish()
                    answer(["id": id])
                } catch {
                    answer(["id": id, "error": Self.reason(error)])
                }
            }
        }

        private func cancel(_ save: Int) {
            guard let current = saves.removeValue(forKey: save) else { return }
            Task {
                await current.last?.value
                await current.writer.cancel()
            }
        }
    }
#endif
