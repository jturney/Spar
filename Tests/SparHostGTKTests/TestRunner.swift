#if os(Linux)
    import Foundation
    import SparNative

    /// Runs swift-testing from this executable, through the testing library's documented ABI
    /// entry point (`swt_abiv0_getEntryPoint`: a JSON configuration in, JSON event records out),
    /// the interface it offers tools that run tests themselves. It prints what the records say
    /// and decides the exit code from them, because the entry point's return value doesn't say
    /// whether tests failed. The library's own console output, which stays on in its quiet mode,
    /// adds the issues and the final summary line.
    enum TestRunner {
        private typealias EntryPoint =
            @convention(thin) @Sendable (
                UnsafeRawBufferPointer?,
                @escaping @Sendable (UnsafeRawBufferPointer) -> Void
            ) async throws -> CInt

        private typealias GetEntryPoint = @convention(c) () -> UnsafeRawPointer

        /// The configuration the library decodes. Only the fields this runner uses.
        private struct Configuration: Encodable {
            var filter: [String]?
            var skip: [String]?
            var parallel = false
            var quiet = true
            var eventStreamSchemaVersion = "0"
        }

        /// What of a record this runner reads; the rest is ignored.
        private struct Record: Decodable {
            struct Payload: Decodable {
                struct Message: Decodable {
                    var symbol: String
                    var text: String
                }
                struct Issue: Decodable {
                    struct Location: Decodable {
                        var filePath: String
                        var line: Int
                    }
                    var isFailure: Bool
                    var isKnown: Bool
                    var sourceLocation: Location?
                }
                var kind: String?
                var id: String?
                var name: String?
                var testID: String?
                var messages: [Message]?
                var issue: Issue?
            }
            var kind: String
            var payload: Payload
        }

        /// What the records add up to, shared between the threads the library reports from.
        private final class Tally: @unchecked Sendable {
            private let lock = NSLock()
            private var functions: [String: String] = [:]
            private var ended = 0
            private(set) var failures = 0

            func handle(_ bytes: UnsafeRawBufferPointer) {
                guard let record = try? JSONDecoder().decode(Record.self, from: Data(bytes)) else {
                    return
                }
                lock.lock()
                defer { lock.unlock() }
                let payload = record.payload
                if record.kind == "test" {
                    if payload.kind == "function", let id = payload.id {
                        functions[id] = payload.name ?? id
                    }
                    return
                }
                guard record.kind == "event" else { return }
                let isFunction = payload.testID.map { functions[$0] != nil } ?? false
                switch payload.kind {
                case "testStarted" where isFunction:
                    write(payload.messages ?? [])
                case "testEnded" where isFunction:
                    ended += 1
                    failures += (payload.messages ?? []).contains { $0.symbol == "fail" } ? 1 : 0
                    write(payload.messages ?? [])
                case "issueRecorded":
                    if let issue = payload.issue, issue.isFailure, !issue.isKnown {
                        failures += 1
                    }
                    let name = payload.testID.flatMap { functions[$0] } ?? "outside any test"
                    var messages = payload.messages ?? []
                    if let first = messages.first, let at = payload.issue?.sourceLocation {
                        messages[0].text =
                            "Test \(name) recorded an issue at \(at.filePath):\(at.line): \(first.text)"
                    }
                    write(messages)
                case "runEnded":
                    failures += (payload.messages ?? []).contains { $0.symbol == "fail" } ? 1 : 0
                default:
                    break
                }
            }

            /// How many tests finished, so that a run that matched nothing isn't a pass.
            var testsEnded: Int {
                lock.lock()
                defer { lock.unlock() }
                return ended
            }

            private func write(_ messages: [Record.Payload.Message]) {
                var text = ""
                for message in messages {
                    let marker: String
                    switch message.symbol {
                    case "pass": marker = "\u{2714}"
                    case "fail": marker = "\u{2718}"
                    case "details", "difference": marker = "\u{21B3}"
                    case "warning": marker = "\u{26A0}"
                    default: marker = "\u{25C7}"
                    }
                    text += "\(marker) \(message.text)\n"
                }
                FileHandle.standardOutput.write(Data(text.utf8))
            }
        }

        /// Runs the tests that match `filters` and aren't in `skips`, and returns the process's
        /// exit code: 0 only when every test ran clean and at least one ran.
        static func run(filters: [String], skips: [String]) async -> Int32 {
            guard let symbol = dlsym(nil, "swt_abiv0_getEntryPoint") else {
                complain("the testing library has no ABI entry point")
                return 1
            }
            let entry = unsafeBitCast(
                unsafeBitCast(symbol, to: GetEntryPoint.self)(), to: EntryPoint.self)
            var configuration = Configuration()
            configuration.filter = filters.isEmpty ? nil : filters
            configuration.skip = skips.isEmpty ? nil : skips
            guard let json = try? JSONEncoder().encode(configuration) else {
                complain("the configuration didn't encode")
                return 1
            }
            let bytes = UnsafeMutableRawBufferPointer.allocate(byteCount: json.count, alignment: 1)
            defer { bytes.deallocate() }
            bytes.copyBytes(from: json)
            let tally = Tally()
            do {
                // The returned code isn't the verdict: it is 0 for a run with failures on
                // some platforms and 1 for a clean one on others, so the records decide.
                _ = try await entry(UnsafeRawBufferPointer(bytes)) { tally.handle($0) }
            } catch {
                complain("the test run threw: \(error)")
                return 1
            }
            if tally.testsEnded == 0 {
                complain("no test matched the filters \(filters)")
                return 1
            }
            return tally.failures == 0 ? 0 : 1
        }

        private static func complain(_ line: String) {
            StandardError.write("[tests] \(line)\n")
        }
    }
#endif
