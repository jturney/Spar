import Foundation
import SparCore
import Testing

@testable import SparNative

extension AppStorageKey where Value == Int {
    fileprivate static let opened = AppStorageKey("file.opened", default: 0)
}

@MainActor
struct SettingsFileTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-settings-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    private let everyKind: [String: StoredValue] = [
        "flag": .bool(true), "off": .bool(false), "count": .int(-7), "zoom": .double(1.25),
        "whole": .double(3), "title": .string("Notes \"one\""), "empty": .string(""),
        "token": .bytes([0, 1, 254, 255]), "none": .bytes([]),
    ]

    @Test func valuesOutliveTheFileThatSavedThem() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = SettingsFile(file: file)
        #expect(first.get("flag") == nil)
        for (name, value) in everyKind {
            first.set(name, value)
        }

        let second = SettingsFile(file: file)
        for (name, value) in everyKind {
            if name == "whole" {
                // JSON has one kind of number, and a Double reads a whole one as itself.
                #expect(Double(storedValue: try #require(second.get(name))) == 3)
            } else {
                #expect(second.get(name) == value, "\(name)")
            }
        }
        second.set("flag", nil)
        #expect(SettingsFile(file: file).get("flag") == nil)
        #expect(SettingsFile(file: file).get("count") == .int(-7))
    }

    @Test func anAppStorageValueSurvivesANewBackend() {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        SettingsBackend.current = SettingsFile(file: file)
        @AppStorage(.opened) var opened
        #expect(opened == 0)
        opened = 5
        // What a new run of the app starts with.
        SettingsBackend.current = SettingsFile(file: file)
        @AppStorage(.opened) var again
        #expect(again == 5)
        SettingsBackend.current = SettingsFile(file: nil)
    }

    @Test func anUnreadableFileStartsEmptyAndIsReplacedByTheNextWrite() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: file)
        let settings = SettingsFile(file: file)
        #expect(settings.get("count") == nil)
        settings.set("count", .int(2))
        #expect(SettingsFile(file: file).get("count") == .int(2))
    }

    @Test func aFileOfTheWrongShapeStartsEmpty() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("[1, 2, 3]".utf8).write(to: file)
        #expect(SettingsFile(file: file).get("count") == nil)
        try Data(#"{"count": {"unknown": 1}, "ok": 4}"#.utf8).write(to: file)
        #expect(SettingsFile(file: file).get("count") == nil)
    }

    @Test func aMissingDirectoryIsCreated() {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        SettingsFile(file: file).set("count", .int(1))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aWriteKeepsWhatAnotherProcessWroteMeanwhile() {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = SettingsFile(file: file)
        let second = SettingsFile(file: file)
        first.set("a", .int(1))
        second.set("b", .int(2))
        let reread = SettingsFile(file: file)
        #expect(reread.get("a") == .int(1))
        #expect(reread.get("b") == .int(2))
    }

    @Test func aFileThatCantBeWrittenStillKeepsValuesInMemory() throws {
        // A directory where the file should be.
        let directory = temporaryFile()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let settings = SettingsFile(file: directory)
        settings.set("count", .int(3))
        #expect(settings.get("count") == .int(3))
    }

    @Test func aNumberJSONCantHoldIsNotWritten() {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let settings = SettingsFile(file: file)
        settings.set("bad", .double(.nan))
        settings.set("good", .int(1))
        let reread = SettingsFile(file: file)
        #expect(reread.get("bad") == nil)
        #expect(reread.get("good") == .int(1))
    }

    @Test func linuxKeepsSettingsUnderTheConfigFolder() {
        #expect(
            SettingsFile.configFile(
                appName: "Notes", environment: ["XDG_CONFIG_HOME": "/cfg", "HOME": "/home/a"])?.path
                == "/cfg/Notes/settings.json")
        #expect(
            SettingsFile.configFile(appName: "Notes", environment: ["HOME": "/home/a"])?.path
                == "/home/a/.config/Notes/settings.json")
        // A relative folder is not one the spec allows.
        #expect(
            SettingsFile.configFile(
                appName: "Notes", environment: ["XDG_CONFIG_HOME": "cfg", "HOME": "/home/a"])?.path
                == "/home/a/.config/Notes/settings.json")
        #expect(SettingsFile.configFile(appName: "Notes", environment: [:]) == nil)
    }

    @Test func windowsKeepsSettingsInTheRoamingFolder() {
        #expect(
            SettingsFile.appDataFile(
                appName: "Notes", environment: ["APPDATA": "/roaming", "LOCALAPPDATA": "/local"])?
                .path == "/roaming/Notes/settings.json")
        #expect(SettingsFile.appDataFile(appName: "Notes", environment: [:]) == nil)
        #expect(SettingsFile.appDataFile(appName: "Notes", environment: ["APPDATA": ""]) == nil)
    }

    // MARK: A server's file for each user

    private let directory = URL(fileURLWithPath: "/srv/settings", isDirectory: true)

    @Test func aUsersFileIsNamedFromTheirId() {
        #expect(
            SettingsFile.userFile(in: directory, userID: "alice-01_x")?.path
                == "/srv/settings/user-alice-01_x.json")
    }

    @Test func noIdNamesAFileOutsideTheFolder() throws {
        let hostile = [
            "../x", "../../etc/passwd", "..", ".", "a/b", "a\\b", "/abs", "C:\\x", "x\0y", "a.json",
            "%2e%2e%2f", "..%2f", "con", "nul", "\n", " ", "é", "名前", "",
        ]
        for id in hostile {
            let file = try #require(SettingsFile.userFile(in: directory, userID: id), "\(id)")
            #expect(file.deletingLastPathComponent().path == "/srv/settings", "\(id)")
            let name = file.lastPathComponent
            #expect(name.hasPrefix("user-") && name.hasSuffix(".json"), "\(id)")
            let stem = name.dropFirst(5).dropLast(5)
            #expect(
                stem.allSatisfy {
                    $0.isASCII
                        && ($0.isLowercase || $0.isNumber || "-_%".contains($0)
                            || "ABCDEF".contains($0))
                },
                "\(id) gave \(name)")
            #expect(!name.contains("/") && !name.contains("\\") && !name.contains("\0"), "\(id)")
        }
    }

    @Test func differentIdsNeverShareAFile() {
        let ids = ["a", "A", "a.", "a%", "a%25", "%61", "a b", "a_b", "a-b", "é", "e", "ab", "aB"]
        let names = ids.map { SettingsFile.userFile(in: directory, userID: $0)?.lastPathComponent }
        #expect(Set(names.map { $0?.lowercased() }).count == ids.count, "\(names)")
    }

    @Test func anIdTooLongForAFileNameHasNone() {
        #expect(
            SettingsFile.userFile(in: directory, userID: String(repeating: "a", count: 150)) != nil)
        #expect(
            SettingsFile.userFile(in: directory, userID: String(repeating: "a", count: 300)) == nil)
        // Every byte of a multi-byte character costs three.
        #expect(
            SettingsFile.userFile(in: directory, userID: String(repeating: "é", count: 40)) == nil)
    }

    @Test func aHostileIdWritesInsideTheFolder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-users-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("a/settings", isDirectory: true)
        let file = try #require(SettingsFile.userFile(in: nested, userID: "../../escape"))
        SettingsFile(file: file).set("count", .int(1))
        #expect(try FileManager.default.contentsOfDirectory(atPath: nested.path).count == 1)
        for outside in ["escape.json", "a/escape.json"] {
            #expect(
                !FileManager.default.fileExists(atPath: root.appendingPathComponent(outside).path))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["a"])
        #expect(
            try FileManager.default.contentsOfDirectory(
                atPath: root.appendingPathComponent("a").path) == ["settings"])
    }

    // MARK: UserDefaults

    #if canImport(Darwin)
        private func defaults() -> (UserDefaults, String) {
            let suite = "spar.test.\(UUID().uuidString)"
            return (UserDefaults(suiteName: suite)!, suite)
        }

        @Test func userDefaultsKeepValuesForANewBackend() throws {
            let (store, suite) = defaults()
            defer { store.removePersistentDomain(forName: suite) }
            let first = UserDefaultsSettings(defaults: store)
            for (name, value) in everyKind {
                first.set(name, value)
            }
            // The same suite, opened again.
            let second = UserDefaultsSettings(
                defaults: try #require(UserDefaults(suiteName: suite)))
            for (name, value) in everyKind {
                #expect(second.get(name) == value, "\(name)")
            }
            second.set("flag", nil)
            #expect(UserDefaultsSettings(defaults: store).get("flag") == nil)
        }

        @Test func userDefaultsNamesAreKeptApartFromTheAppsOwn() {
            let (store, suite) = defaults()
            defer { store.removePersistentDomain(forName: suite) }
            store.set(9, forKey: "count")
            let settings = UserDefaultsSettings(defaults: store)
            #expect(settings.get("count") == nil)
            settings.set("count", .int(1))
            #expect(store.integer(forKey: "spar.count") == 1)
            #expect(store.integer(forKey: "count") == 9)
        }

        @Test func aBooleanAndANumberAreToldApart() {
            let (store, suite) = defaults()
            defer { store.removePersistentDomain(forName: suite) }
            let settings = UserDefaultsSettings(defaults: store)
            settings.set("one", .int(1))
            settings.set("yes", .bool(true))
            settings.set("half", .double(0.5))
            #expect(settings.get("one") == .int(1))
            #expect(settings.get("yes") == .bool(true))
            #expect(settings.get("half") == .double(0.5))
        }

        @Test func userDefaultsOfAnotherTypeReadAsTheDefault() {
            let (store, suite) = defaults()
            defer { store.removePersistentDomain(forName: suite) }
            store.set("many", forKey: "spar.file.opened")
            SettingsBackend.current = UserDefaultsSettings(defaults: store)
            @AppStorage(.opened) var opened
            #expect(opened == 0)
            opened = 3
            #expect(store.integer(forKey: "spar.file.opened") == 3)
            SettingsBackend.current = SettingsFile(file: nil)
        }
    #endif
}
