#if !os(WASI) && !os(Windows)
    import Foundation
    import SparApp
    import Testing

    @testable import SparServer

    /// Where a session keeps its user's settings: their own file, and memory for anyone who can't
    /// be told from another.
    @MainActor
    @Suite struct SessionSettingsTests {
        private func folder() -> URL {
            FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "spar-session-settings-\(UUID().uuidString)", isDirectory: true)
        }

        private func files(in folder: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        }

        @Test func aSignedInUsersValuesOutliveTheirSession() {
            let folder = folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let user = ServerUser(id: "u-1", name: "One")
            SessionSettings.backend(for: user, in: folder).set("sidebar", .bool(true))
            // The same user's next session.
            #expect(SessionSettings.backend(for: user, in: folder).get("sidebar") == .bool(true))
        }

        @Test func twoUsersDontSeeEachOthersValues() {
            let folder = folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let one = ServerUser(id: "u-1")
            let two = ServerUser(id: "u-2")
            SessionSettings.backend(for: one, in: folder).set("sidebar", .bool(true))
            SessionSettings.backend(for: two, in: folder).set("sidebar", .bool(false))
            SessionSettings.backend(for: two, in: folder).set("title", .string("Two's"))
            #expect(SessionSettings.backend(for: one, in: folder).get("sidebar") == .bool(true))
            #expect(SessionSettings.backend(for: one, in: folder).get("title") == nil)
            #expect(SessionSettings.backend(for: two, in: folder).get("sidebar") == .bool(false))
            #expect(files(in: folder) == ["user-u-1.json", "user-u-2.json"])
        }

        @Test func anonymousUsersKeepNothingAndShareNothing() {
            let folder = folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let first = SessionSettings.backend(for: .anonymous, in: folder)
            first.set("sidebar", .bool(true))
            #expect(first.get("sidebar") == .bool(true), "the session sees its own writes")
            let second = SessionSettings.backend(for: .anonymous, in: folder)
            #expect(second.get("sidebar") == nil)
            #expect(files(in: folder).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }

        @Test func withoutADirectoryNothingIsKept() {
            let user = ServerUser(id: "u-1")
            let first = SessionSettings.backend(for: user, in: nil)
            first.set("sidebar", .bool(true))
            #expect(first.get("sidebar") == .bool(true))
            #expect(SessionSettings.backend(for: user, in: nil).get("sidebar") == nil)
        }

        @Test func aHostileIdStaysInsideTheDirectory() throws {
            let root = folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let directory = root.appendingPathComponent("settings", isDirectory: true)
            for id in ["../escape", "../../escape", "/etc/passwd", "a/../../b", "..", "x\0y"] {
                SessionSettings.backend(for: ServerUser(id: id), in: directory).set("k", .int(1))
            }
            #expect(files(in: root) == ["settings"])
            #expect(files(in: directory).count == 6)
            for name in files(in: directory) {
                #expect(name.hasPrefix("user-") && name.hasSuffix(".json") && !name.contains("/"))
            }
        }

        @Test func anIdTooLongForAFileNameKeepsValuesForTheSessionOnly() {
            let folder = folder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let user = ServerUser(id: String(repeating: "x", count: 500))
            let backend = SessionSettings.backend(for: user, in: folder)
            backend.set("sidebar", .bool(true))
            #expect(backend.get("sidebar") == .bool(true))
            #expect(SessionSettings.backend(for: user, in: folder).get("sidebar") == nil)
            #expect(files(in: folder).isEmpty)
        }
    }
#endif
