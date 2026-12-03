// What a desktop host and a server keep of an app's `AppStorage` values, so they outlive a run.

#if !os(WASI)
    import Foundation
    import SparCore

    /// An app's settings in one JSON file: an object of the values by name.
    ///
    /// A missing or unreadable file starts empty. Each change writes the file again, atomically,
    /// after reading what is in it now, so two processes that share the file (a server's sessions
    /// of one user) don't undo each other's keys; a value another process wrote shows up the next
    /// time the file is opened.
    @MainActor
    package final class SettingsFile: SettingsStorage {
        /// The file, or `nil` to keep settings only in memory.
        package let file: URL?
        private var values: [String: StoredValue]

        package init(file: URL?) {
            self.file = file
            values = file.flatMap { Self.read($0) } ?? [:]
        }

        package func get(_ name: String) -> StoredValue? { values[name] }

        package func set(_ name: String, _ value: StoredValue?) {
            values[name] = value
            guard let file else { return }
            // What is on disk now, with this one key changed: a key another process wrote since
            // this one opened the file stays.
            var onDisk = Self.read(file) ?? [:]
            onDisk[name] = value
            Self.write(onDisk, to: file)
        }

        /// The file's values, or `nil` when it's missing or isn't an object of values.
        private static func read(_ file: URL) -> [String: StoredValue]? {
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode([String: StoredValue].self, from: data)
        }

        private static func write(_ values: [String: StoredValue], to file: URL) {
            // JSON has no NaN or infinity.
            let writable = values.filter { _, value in
                if case .double(let number) = value { return number.isFinite }
                return true
            }
            do {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                try encoder.encode(writable).write(to: file, options: .atomic)
            } catch {
                StandardError.write(
                    "[Spar] warning: couldn't save settings to \(file.path): \(error)\n")
            }
        }

        /// Where an app keeps its settings on Linux: `settings.json` in its directory under
        /// `$XDG_CONFIG_HOME`, which defaults to `~/.config`.
        package static func configFile(
            appName: String, environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> URL? {
            let config: URL
            if let home = environment["XDG_CONFIG_HOME"], home.hasPrefix("/") {
                config = URL(fileURLWithPath: home, isDirectory: true)
            } else if let home = environment["HOME"], !home.isEmpty {
                config = URL(fileURLWithPath: home, isDirectory: true)
                    .appendingPathComponent(".config", isDirectory: true)
            } else {
                return nil
            }
            return config.appendingPathComponent(appName, isDirectory: true)
                .appendingPathComponent("settings.json")
        }

        /// Where an app keeps its settings on Windows: `settings.json` in its directory under
        /// `%APPDATA%`, which roams with the user, as preferences should.
        package static func appDataFile(
            appName: String, environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> URL? {
            guard let roaming = environment["APPDATA"], !roaming.isEmpty else { return nil }
            return URL(fileURLWithPath: roaming, isDirectory: true)
                .appendingPathComponent(appName, isDirectory: true)
                .appendingPathComponent("settings.json")
        }

        /// Where a server keeps one user's settings: a file in `directory` named from the user's
        /// id, or `nil` when no name can be made of it that is safe.
        ///
        /// The id comes from the app's sign-in, so it is treated as hostile. Only `a` to `z`,
        /// digits, `-` and `_` are kept as they are; every other byte, including `.`, `/`, `\`,
        /// upper case letters and anything that isn't ASCII, becomes `%` and two upper case hex
        /// digits. The name can't contain a separator or a dot, so it can't name another
        /// directory or file; no two ids make one name, even on a file system that ignores case;
        /// and it starts with `user-`, so no id makes a reserved name. An id too long to be a
        /// file name has none.
        package static func userFile(in directory: URL, userID: String) -> URL? {
            var name = "user-"
            for byte in userID.utf8 {
                switch byte {
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                    UInt8(ascii: "-"), UInt8(ascii: "_"):
                    name.unicodeScalars.append(Unicode.Scalar(byte))
                default:
                    let digits = Array("0123456789ABCDEF")
                    name.append("%")
                    name.append(digits[Int(byte >> 4)])
                    name.append(digits[Int(byte & 15)])
                }
            }
            // Well under the 255 bytes a file name may have, with ".json".
            guard name.utf8.count <= 200 else { return nil }
            return directory.appendingPathComponent(name + ".json", isDirectory: false)
        }
    }

    #if canImport(Darwin)
        /// An app's settings in `UserDefaults`, under names with a prefix, so they stay clear of
        /// the app's own defaults.
        @MainActor
        package final class UserDefaultsSettings: SettingsStorage {
            private let defaults: UserDefaults
            private let prefix: String

            package init(defaults: UserDefaults = .standard, prefix: String = "spar.") {
                self.defaults = defaults
                self.prefix = prefix
            }

            package func get(_ name: String) -> StoredValue? {
                switch defaults.object(forKey: prefix + name) {
                case let data as Data:
                    return .bytes([UInt8](data))
                case let text as String:
                    return .string(text)
                case let number as NSNumber:
                    // A boolean and a number are both NSNumber; the type tells them apart.
                    if CFGetTypeID(number) == CFBooleanGetTypeID() {
                        return .bool(number.boolValue)
                    }
                    if CFNumberIsFloatType(number) {
                        return .double(number.doubleValue)
                    }
                    return .int(number.intValue)
                default:
                    return nil
                }
            }

            package func set(_ name: String, _ value: StoredValue?) {
                let key = prefix + name
                switch value {
                case .bool(let flag): defaults.set(flag, forKey: key)
                case .int(let number): defaults.set(number, forKey: key)
                case .double(let number): defaults.set(number, forKey: key)
                case .string(let text): defaults.set(text, forKey: key)
                case .bytes(let bytes): defaults.set(Data(bytes), forKey: key)
                case nil: defaults.removeObject(forKey: key)
                }
            }
        }
    #endif
#endif
