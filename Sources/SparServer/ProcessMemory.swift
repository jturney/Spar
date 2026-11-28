// How much memory a session process has resident, so the supervisor can end one that's over
// its limit.

#if !os(WASI) && !os(Windows)
    #if canImport(Darwin)
        import Darwin
    #else
        import Foundation
    #endif

    enum ProcessMemory {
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
