# Storage

`@AppStorage` keeps a view's value between runs of the app: a sidebar's width, a sort order, the last tab.
It is for settings the user would expect to find as they left them, not for the app's data.

## Declaring a setting

A setting is a typed key, declared once:

```swift
extension AppStorageKey where Value == Bool {
    static let sidebarCollapsed = AppStorageKey("sidebar.collapsed", default: false)
}

struct Sidebar: View {
    @AppStorage(.sidebarCollapsed) private var isCollapsed

    var body: some View {
        Toggle("Collapsed", isOn: $isCollapsed)
    }
}
```

`AppStorage` reads and writes like `State`, and `$isCollapsed` is a `Binding`.
Every view that uses a key shares one value: a write in one view reaches the others in the same frame.

There is no bare-string form.
SwiftUI's `@AppStorage("name") var x = false` lets two views use one name with different types or defaults, and neither is an error.
A key declared once carries its type and default, so they cannot disagree.
There is one initializer, taking the key, where SwiftUI has one per type.

## What can be stored

`Bool`, `Int`, `Double`, `String` and `[UInt8]` conform to `AppStorageValue`, and so does any `RawRepresentable` type whose raw value is one of those.
An enum adopts it with nothing to write:

```swift
enum Sort: String, AppStorageValue { case name, date }
```

A missing, unreadable or wrong-typed stored value reads as the key's default.
So does a raw value the enum has no case for, such as one a newer version of the app wrote.
None of these is an error.
The default is not written until the value is.

## Where values are kept

A host installs a backend, a `SettingsStorage`, in `SettingsBackend.current` before it runs the app.
The default keeps values in memory for the life of the process, so tests and unsupported hosts work without any setup.
An app can install its own backend, for instance a stand-in in a test.
Set it before the app's views exist, because setting it forgets what views already read.

| Host | Where |
| --- | --- |
| macOS | `UserDefaults.standard`, with every name prefixed `spar.` to stay clear of the app's own defaults |
| Linux | `settings.json` in the app's directory under `$XDG_CONFIG_HOME` (by default `~/.config`) |
| Windows | `settings.json` in the app's directory under `%APPDATA%`, which roams with the user |
| Browser (Wasm) | `localStorage`, under `spar:<app name>:<key>` |
| Server | a file per signed-in user, when the server has a `settingsDirectory`; memory otherwise (`docs/server.md`) |

The desktop files are written atomically, after reading what is in the file now, so a second process that shares the file does not undo another's keys.
A file that is missing or cannot be read starts empty, and the next write replaces it.
A write that cannot be saved is still seen by the app until it quits, and the host reports a warning.

In the browser, every access to `localStorage` is guarded, because it can be missing or throw (blocked site data, some private windows, a full quota).
What cannot be saved is kept in memory for the page's life.
The values are read when the first frame renders, so there is no flash of the default.
Changes made in another tab are not watched.

## Tests

- `Tests/SparCoreTests/AppStorageTests.swift` checks the defaults, wrong-typed values and raw-value enums against the in-memory backend, and `Tests/SparRuntimeTests/AppStorageViewTests.swift` checks that two views share writes in one pass.
- `Tests/SparNativeTests/SettingsFileTests.swift` checks that a value survives a new instance of the file backend and of the `UserDefaults` backend (on a suite of its own), unreadable files, and the file name made of a user id.
- `Tests/SparServerTests/SessionSettingsTests.swift` and `Renderer/server-test/security.test.ts` check the per-user files and anonymous sessions.
- `Renderer/browser/web-downstream.spec.ts` reloads a page and checks the value is still there in `localStorage`, and that an app runs where `localStorage` throws.
