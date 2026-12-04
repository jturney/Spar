#if os(Linux)
    import Foundation

    /// Names where a GTK test stopped when it hangs, instead of leaving the step to run out its
    /// timeout with nothing said.
    ///
    /// A test beats from every pass of its loops; a thread of the process watches the beat, and
    /// when none comes for `seconds` it prints the step the test was at and what the process's
    /// threads and its child processes (WebKit's web and network processes) are waiting in, read
    /// from `/proc`, and ends the process with a failure. Reading `/proc` needs no signal or
    /// debugger, so it works in the CI container.
    enum HangWatch {
        private final class State: @unchecked Sendable {
            let lock = NSLock()
            var step = "starting"
            var beat = Date()
            var watching = false
        }

        private static let state = State()

        /// Records that the test is alive, at `step`.
        static func beat(_ step: String? = nil) {
            state.lock.lock()
            defer { state.lock.unlock() }
            state.beat = Date()
            if let step {
                state.step = step
            }
        }

        /// Starts watching, once per process.
        static func start(seconds: Double = 40) {
            state.lock.lock()
            let already = state.watching
            state.watching = true
            state.beat = Date()
            state.lock.unlock()
            guard !already else { return }
            let thread = Thread {
                while true {
                    Thread.sleep(forTimeInterval: 1)
                    state.lock.lock()
                    let silent = Date().timeIntervalSince(state.beat)
                    let step = state.step
                    state.lock.unlock()
                    if silent > seconds {
                        report(step: step, silent: silent)
                        fflush(stdout)
                        fflush(stderr)
                        _exit(3)
                    }
                }
            }
            thread.name = "HangWatch"
            thread.start()
        }

        private static func read(_ path: String) -> String {
            ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "?")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private static func report(step: String, silent: Double) {
            var lines = [
                "[test] hung: nothing beat for \(Int(silent)) s; the test was at: \(step)"
            ]
            let me = getpid()
            let tasks =
                (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
            for task in tasks.sorted() {
                let base = "/proc/self/task/\(task)"
                // Field 3 of stat is the state; wchan names the kernel function it sleeps in;
                // syscall's first number is the call it is in.
                let stat = read("\(base)/stat")
                let state = stat.split(separator: ")").last?.split(separator: " ").first ?? "?"
                lines.append(
                    "[test] thread \(task) \(read("\(base)/comm")): state \(state), wchan \(read("\(base)/wchan")), syscall \(read("\(base)/syscall").prefix(60))"
                )
            }
            for entry in (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? [] {
                guard Int32(entry) != nil else { continue }
                let stat = read("/proc/\(entry)/stat")
                let fields = stat.split(separator: ")").last?.split(separator: " ") ?? []
                // After the command name: state, then the parent's id.
                guard fields.count > 1, Int32(fields[1]) == me else { continue }
                lines.append(
                    "[test] child \(entry) \(read("/proc/\(entry)/comm")): state \(fields[0]), wchan \(read("/proc/\(entry)/wchan"))"
                )
            }
            print(lines.joined(separator: "\n"))
        }
    }
#endif
