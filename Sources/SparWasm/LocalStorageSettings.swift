// An app's `AppStorage` values in the page's `localStorage`.

#if os(WASI)
    import FoundationEssentials
    import JavaScriptKit
    import SparCore

    /// Keeps settings in `localStorage`, under `spar:<app name>:<key>`, since several Spar apps
    /// can share one origin.
    ///
    /// `localStorage` can be missing, can throw when the page asks for it (cookies blocked) and
    /// can throw when it is written (a full quota, some private windows), so every access is
    /// guarded. What can't be saved is kept in memory for the page's life, and what can't be read
    /// is as if it were never written.
    @MainActor
    package final class LocalStorageSettings: SettingsStorage {
        private let prefix: String
        /// Values this page wrote, which win over the storage: the only copy when it can't be
        /// written. `nil` records a removal.
        private var written: [String: StoredValue?] = [:]
        private var storage: JSObject?
        private var looked = false

        package init(appName: String) {
            prefix = "spar:\(appName):"
        }

        package func get(_ name: String) -> StoredValue? {
            if let value = written[name] { return value }
            guard let storage = available(),
                let text = (try? storage.throwing.getItem?(prefix + name))?.string
            else { return nil }
            return try? JSONDecoder().decode(StoredValue.self, from: Data(text.utf8))
        }

        package func set(_ name: String, _ value: StoredValue?) {
            written[name] = .some(value)
            guard let storage = available() else { return }
            if let value {
                guard let data = try? JSONEncoder().encode(value) else { return }
                _ = try? storage.throwing.setItem?(
                    prefix + name, String(decoding: data, as: UTF8.self))
            } else {
                _ = try? storage.throwing.removeItem?(prefix + name)
            }
        }

        /// The page's `localStorage`, or `nil` when it has none or won't give it out. Asked for
        /// once. It goes through `Reflect.get` because reading `window.localStorage` itself
        /// throws where storage is blocked, and only calls can be guarded from here.
        private func available() -> JSObject? {
            if looked { return storage }
            looked = true
            let global = JSObject.global
            guard let reflect = global.Reflect.object,
                let found = try? reflect.throwing.get?(global, "localStorage"),
                let object = found.object
            else { return nil }
            storage = object
            return object
        }
    }
#endif
