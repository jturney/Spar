import Observation

// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

// MARK: - Values

/// A value as a settings backend keeps it: one of the five kinds an ``AppStorageValue`` is made
/// of.
///
/// A backend stores and returns these without looking inside. How a kind is written is the
/// backend's own, as long as what it returns is what it was given: `UserDefaults` keeps the
/// numbers as numbers, and the file backends keep them as JSON, where a whole `Double` such as
/// `2.0` may come back as `.int(2)`, which a `Double` reads as the same number.
public enum StoredValue: Sendable, Hashable, Codable {
    /// A `Bool`.
    case bool(Bool)
    /// An `Int`.
    case int(Int)
    /// A `Double`.
    case double(Double)
    /// A `String`.
    case string(String)
    /// A `[UInt8]`.
    case bytes([UInt8])

    private enum BytesKey: String, CodingKey {
        case bytes
    }

    /// Reads a value from JSON: a boolean, a number or a string as itself, and bytes as
    /// `{"bytes": "<base64>"}`.
    public init(from decoder: any Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: BytesKey.self) {
            let text = try keyed.decode(String.self, forKey: .bytes)
            guard let data = Data(base64Encoded: text) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .bytes, in: keyed, debugDescription: "not base64")
            }
            self = .bytes([UInt8](data))
            return
        }
        let single = try decoder.singleValueContainer()
        if let value = try? single.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? single.decode(Int.self) {
            self = .int(value)
        } else if let value = try? single.decode(Double.self) {
            self = .double(value)
        } else {
            self = .string(try single.decode(String.self))
        }
    }

    /// Writes the value as JSON, as ``init(from:)`` reads it.
    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .bytes(let value):
            var keyed = encoder.container(keyedBy: BytesKey.self)
            try keyed.encode(Data(value).base64EncodedString(), forKey: .bytes)
        case .bool(let value):
            var single = encoder.singleValueContainer()
            try single.encode(value)
        case .int(let value):
            var single = encoder.singleValueContainer()
            try single.encode(value)
        case .double(let value):
            var single = encoder.singleValueContainer()
            try single.encode(value)
        case .string(let value):
            var single = encoder.singleValueContainer()
            try single.encode(value)
        }
    }
}

/// A type ``AppStorage`` can keep: `Bool`, `Int`, `Double`, `String` and `[UInt8]`, and any
/// `RawRepresentable` type whose raw value is one of those.
///
/// An enum adopts it with nothing to write:
///
/// ```swift
/// enum Sort: String, AppStorageValue { case name, date }
/// ```
///
/// A stored value that is not this type, or that a `RawRepresentable` type has no case for, is
/// read as the key's default, never as an error.
public protocol AppStorageValue: Sendable {
    /// What a backend keeps for this value.
    var storedValue: StoredValue { get }

    /// The value a backend kept, or `nil` when `stored` is of another kind or is not one this
    /// type has.
    init?(storedValue stored: StoredValue)
}

extension Bool: AppStorageValue {
    /// The value as a backend keeps it.
    public var storedValue: StoredValue { .bool(self) }

    /// The value, if `stored` is a boolean.
    public init?(storedValue stored: StoredValue) {
        guard case .bool(let value) = stored else { return nil }
        self = value
    }
}

extension Int: AppStorageValue {
    /// The value as a backend keeps it.
    public var storedValue: StoredValue { .int(self) }

    /// The value, if `stored` is an integer.
    public init?(storedValue stored: StoredValue) {
        guard case .int(let value) = stored else { return nil }
        self = value
    }
}

extension Double: AppStorageValue {
    /// The value as a backend keeps it.
    public var storedValue: StoredValue { .double(self) }

    /// The value, if `stored` is a number. A whole number a file backend wrote without a point
    /// reads as the same `Double`.
    public init?(storedValue stored: StoredValue) {
        switch stored {
        case .double(let value): self = value
        case .int(let value): self = Double(value)
        default: return nil
        }
    }
}

extension String: AppStorageValue {
    /// The value as a backend keeps it.
    public var storedValue: StoredValue { .string(self) }

    /// The value, if `stored` is a string.
    public init?(storedValue stored: StoredValue) {
        guard case .string(let value) = stored else { return nil }
        self = value
    }
}

extension Array: AppStorageValue where Element == UInt8 {
    /// The value as a backend keeps it.
    public var storedValue: StoredValue { .bytes(self) }

    /// The value, if `stored` is bytes.
    public init?(storedValue stored: StoredValue) {
        guard case .bytes(let value) = stored else { return nil }
        self = value
    }
}

extension AppStorageValue where Self: RawRepresentable, RawValue: AppStorageValue {
    /// The raw value as a backend keeps it.
    public var storedValue: StoredValue { rawValue.storedValue }

    /// The case whose raw value `stored` is, or `nil` when `stored` is of another kind or no case
    /// has it.
    public init?(storedValue stored: StoredValue) {
        guard let raw = RawValue(storedValue: stored), let value = Self(rawValue: raw) else {
            return nil
        }
        self = value
    }
}

// MARK: - Backends

/// Where an app's ``AppStorage`` values are kept between runs.
///
/// A host installs one in ``SettingsBackend/current`` before it runs the app, and the app never
/// sees it: macOS keeps them in `UserDefaults`, Linux and Windows in a JSON file, the browser in
/// `localStorage`, and a server in a file per signed-in user (`docs/storage.md`). An app supplies
/// its own to run in tests, or on a host Spar does not know.
///
/// Both calls are fast and synchronous, because a view reads its values while it renders. An
/// implementation that can fail returns `nil` from ``get(_:)`` and drops what it cannot write;
/// the app then runs with its defaults.
@MainActor
public protocol SettingsStorage: AnyObject {
    /// The value kept under `name`, or `nil` when there is none or it can't be read.
    func get(_ name: String) -> StoredValue?

    /// Keeps `value` under `name`, or forgets `name` when `value` is `nil`.
    func set(_ name: String, _ value: StoredValue?)
}

/// The backend every ``AppStorage`` in the process uses.
///
/// A host sets it before it mounts the app, as the desktop hosts and the browser's do, and the
/// default keeps values in memory for the life of the process, so tests and hosts with nowhere to
/// save work without setting anything.
///
/// Setting it forgets the values views already read, so set it before the app's views exist.
@MainActor
public enum SettingsBackend {
    /// The backend in use.
    public static var current: any SettingsStorage = InMemorySettings() {
        didSet { SettingsCells.shared.reset() }
    }
}

/// A backend that keeps values for the life of the process.
@MainActor
package final class InMemorySettings: SettingsStorage {
    private var values: [String: StoredValue]

    package init(_ values: [String: StoredValue] = [:]) {
        self.values = values
    }

    package func get(_ name: String) -> StoredValue? { values[name] }

    package func set(_ name: String, _ value: StoredValue?) {
        values[name] = value
    }
}

// MARK: - Cells

/// What every ``AppStorage`` of one key shares: the value as the backend has it, observable, so
/// a write from one view reaches the others in the same frame.
@MainActor @Observable
package final class SettingsCell {
    package let name: String
    package private(set) var stored: StoredValue?
    @ObservationIgnored private let backend: any SettingsStorage

    fileprivate init(name: String, backend: any SettingsStorage) {
        self.name = name
        self.backend = backend
        stored = backend.get(name)
    }

    /// Changes the value, then the backend; a write that changes nothing does neither.
    package func write(_ value: StoredValue?) {
        guard value != stored else { return }
        stored = value
        backend.set(name, value)
    }
}

/// The cells in use, by key name, each held weakly: a cell lives as long as a view holds it, and
/// the next view to read its key starts from the backend again.
@MainActor
package final class SettingsCells {
    package static let shared = SettingsCells()

    private struct Entry {
        weak var cell: SettingsCell?
    }

    private var entries: [String: Entry] = [:]

    package func cell(for name: String) -> SettingsCell {
        if let cell = entries[name]?.cell { return cell }
        let cell = SettingsCell(name: name, backend: SettingsBackend.current)
        entries[name] = Entry(cell: cell)
        // Entries of cells that have gone would otherwise pile up.
        if entries.count > 64 {
            entries = entries.filter { $0.value.cell != nil }
        }
        return cell
    }

    package func reset() {
        entries = [:]
    }
}

// MARK: - The property wrapper

/// A setting an app declares once, with its name, its type and the value it has until someone
/// changes it.
///
/// ```swift
/// extension AppStorageKey where Value == Bool {
///     static let sidebarCollapsed = AppStorageKey("sidebar.collapsed", default: false)
/// }
/// ```
///
/// Declare it as a static property and every view that uses it has the same name, type and
/// default; unlike SwiftUI's string keys, two views can't disagree about them. Names are
/// kept as written, so pick them once: `sidebar.collapsed`.
public struct AppStorageKey<Value: AppStorageValue>: Sendable {
    /// The name the value is kept under.
    public let name: String
    /// What the key reads until it is written, and when its stored value is missing, unreadable
    /// or of another type.
    public let defaultValue: Value

    /// Creates a key.
    public init(_ name: String, default value: Value) {
        self.name = name
        self.defaultValue = value
    }
}

/// A view's property that is kept between runs of the app, and shared by every view that uses
/// the same key.
///
/// ```swift
/// struct Sidebar: View {
///     @AppStorage(.sidebarCollapsed) private var isCollapsed
///
///     var body: some View {
///         Toggle("Collapsed", isOn: $isCollapsed)
///     }
/// }
/// ```
///
/// Reading and writing work as they do for ``State``, and two views of one key see each other's
/// writes in the same frame. The value is kept where the host keeps settings (``SettingsStorage``):
/// a missing, unreadable or wrong-typed value reads as the key's default, and a write the host
/// can't save is still seen by the app until it quits.
///
/// There is one initializer, taking a typed ``AppStorageKey``, where SwiftUI has one for each
/// type. An enum with a `String` or `Int` raw value is kept by adopting ``AppStorageValue``.
@MainActor
@propertyWrapper
public struct AppStorage<Value: AppStorageValue> {
    private let key: AppStorageKey<Value>
    private let cell: SettingsCell

    /// Creates the property for `key`.
    public init(_ key: AppStorageKey<Value>) {
        self.key = key
        cell = SettingsCells.shared.cell(for: key.name)
    }

    /// The current value, or the key's default when nothing usable is stored.
    public var wrappedValue: Value {
        get { Self.read(cell, key) }
        nonmutating set { cell.write(newValue.storedValue) }
    }

    /// A binding to the value, for controls such as ``Toggle``.
    public var projectedValue: Binding<Value> {
        let cell = cell
        let key = key
        return Binding(
            get: { Self.read(cell, key) },
            set: { cell.write($0.storedValue) })
    }

    private static func read(_ cell: SettingsCell, _ key: AppStorageKey<Value>) -> Value {
        guard let stored = cell.stored, let value = Value(storedValue: stored) else {
            return key.defaultValue
        }
        return value
    }
}
