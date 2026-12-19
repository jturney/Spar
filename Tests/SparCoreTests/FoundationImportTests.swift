#if !os(WASI)
    import Foundation
    import Testing

    /// Full Foundation links FoundationInternationalization and its ICU data into a Wasm app,
    /// whether or not the app needs them, which made an app's release module nearly three times
    /// as large. The modules every Wasm app links therefore import `FoundationEssentials` there
    /// and full Foundation only where Essentials is missing:
    ///
    ///     #if canImport(FoundationEssentials)
    ///         import FoundationEssentials
    ///     #else
    ///         import Foundation
    ///     #endif
    ///
    /// This test reads the sources and fails on any `import Foundation` that is not in the `#else`
    /// branch of such a guard (or of an `#if os(WASI)` guard, or in a `#if !os(WASI)` block). It
    /// is not a size gate; sizes are only recorded.
    @Suite struct FoundationImportTests {
        /// The modules a Wasm app always links.
        private static let modules = [
            "SparCore", "SparRuntime", "SparProtocol", "SparWasm", "SparApp", "SparMenus",
            "SparDevTools", "SparForms", "SparCharts", "SparDataGrid", "SparUI", "SparMath",
            "SparDiagrams",
        ]

        private struct Conditional {
            var condition: String
            var inElse = false
        }

        /// The `import Foundation` lines in `text` that Wasm would link in full, as line numbers.
        static func unguardedImports(in text: String) -> [Int] {
            var stack: [Conditional] = []
            var found: [Int] = []
            for (index, raw) in text.components(separatedBy: "\n").enumerated() {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#if ") {
                    stack.append(Conditional(condition: String(line.dropFirst(4))))
                } else if line.hasPrefix("#elseif") {
                    if !stack.isEmpty { stack[stack.count - 1] = Conditional(condition: "other") }
                } else if line == "#else" {
                    if !stack.isEmpty { stack[stack.count - 1].inElse = true }
                } else if line.hasPrefix("#endif") {
                    if !stack.isEmpty { stack.removeLast() }
                } else if line == "import Foundation" || line == "@_exported import Foundation" {
                    let guarded = stack.contains { frame in
                        let guardsEssentials =
                            frame.condition.contains("canImport(FoundationEssentials)")
                            || frame.condition == "os(WASI)"
                        return (guardsEssentials && frame.inElse)
                            || (frame.condition == "!os(WASI)" && !frame.inElse)
                    }
                    if !guarded { found.append(index + 1) }
                }
            }
            return found
        }

        @Test func theCheckRecognizesGuards() {
            let guarded = """
                #if canImport(FoundationEssentials)
                    import FoundationEssentials
                #else
                    import Foundation
                #endif
                """
            #expect(Self.unguardedImports(in: guarded).isEmpty)
            #expect(Self.unguardedImports(in: "import Foundation\n") == [1])
            let wrongBranch = "#if canImport(FoundationEssentials)\nimport Foundation\n#endif\n"
            #expect(Self.unguardedImports(in: wrongBranch) == [2])
        }

        @Test func alwaysLinkedModulesImportNoFullFoundation() throws {
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            var offenders: [String] = []
            for module in Self.modules {
                let directory = root.appendingPathComponent("Sources/\(module)")
                let files = try #require(
                    FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil))
                for case let file as URL in files where file.pathExtension == "swift" {
                    let text = try String(contentsOf: file, encoding: .utf8)
                    for line in Self.unguardedImports(in: text) {
                        offenders.append("\(module)/\(file.lastPathComponent):\(line)")
                    }
                }
            }
            #expect(
                offenders.isEmpty,
                "Unguarded `import Foundation` links ICU into every Wasm app; use the FoundationEssentials guard: \(offenders)"
            )
        }
    }
#endif
