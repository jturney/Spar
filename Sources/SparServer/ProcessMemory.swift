// How much memory a session process has resident, so the supervisor can end one that's over
// its limit.

#if !os(WASI) && !os(Windows)
    #if canImport(Darwin)
        import Darwin
    #else
        import Foundation
    #endif

    enum ProcessMemory {
        /// The resident memory of a process and every process it started, such as a session's
        /// extension helpers, in bytes; `nil` if the process itself can't be read.
        static func residentWithDescendants(_ process: Int32) -> Int? {
            guard let own = resident(process) else { return nil }
            return children(of: process).reduce(own) { total, child in
                total + (residentWithDescendants(child) ?? 0)
            }
        }

        /// The processes a process started that are still running.
        static func children(of process: Int32) -> [Int32] {
            #if canImport(Darwin)
                var pids = [Int32](repeating: 0, count: 256)
                let count = pids.withUnsafeMutableBufferPointer { buffer in
                    proc_listchildpids(
                        process, buffer.baseAddress,
                        Int32(buffer.count * MemoryLayout<Int32>.size))
                }
                return count > 0 ? Array(pids.prefix(Int(count))) : []
            #else
                // Every process's stat names its parent, fourth; its name, second, is in
                // parentheses and may hold spaces, so the fields after its last `)` are read.
                let entries =
                    (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []
                return entries.compactMap { entry -> Int32? in
                    guard let pid = Int32(entry),
                        let stat = try? String(
                            contentsOfFile: "/proc/\(entry)/stat", encoding: .utf8),
                        let close = stat.lastIndex(of: ")")
                    else { return nil }
                    let fields = stat[stat.index(after: close)...].split(separator: " ")
                    return fields.count > 1 && Int32(fields[1]) == process ? pid : nil
                }
            #endif
        }

        /// A process's resident memory, in bytes; `nil` if it can't be read, as when the process
        /// has exited.
        static func resident(_ process: Int32) -> Int? {
            #if canImport(Darwin)
                var info = proc_taskinfo()
                let size = Int32(MemoryLayout<proc_taskinfo>.size)
                guard proc_pidinfo(process, PROC_PIDTASKINFO, 0, &info, size) == size else {
                    return nil
                }
                return Int(info.pti_resident_size)
            #else
                // The second field of statm is the resident set, in pages.
                guard
                    let statm = try? String(
                        contentsOfFile: "/proc/\(process)/statm", encoding: .utf8),
                    let pages = statm.split(separator: " ").dropFirst().first.flatMap({ Int($0) })
                else { return nil }
                return pages * Int(sysconf(Int32(_SC_PAGESIZE)))
            #endif
        }
    }
#endif
