/// The session string table: every string sent so far and the id it was sent under.
///
/// Both ends of a session keep one. The sending side calls ``intern(_:)`` to get an id, emitting
/// a ``PatchOp/defineString(_:_:)`` the first time a string appears. The receiving side calls
/// ``define(_:_:)`` for each `defineString` op and ``string(for:)`` to resolve ids. Ids start at
/// `1` and are assigned in order.
public struct StringTable: Sendable {
    private var strings: [String] = []
    private var ids: [String: StringID] = [:]

    /// Creates an empty table.
    public init() {}

    /// The number of strings in the table.
    public var count: Int { strings.count }

    /// The id the next new string receives.
    public var nextID: StringID { StringID(UInt64(strings.count) + 1) }

    /// The string an id names, or `nil` if the id has not been defined.
    public func string(for id: StringID) -> String? {
        guard id.rawValue >= 1, id.rawValue <= UInt64(strings.count) else { return nil }
        return strings[Int(id.rawValue - 1)]
    }

    /// The id of a string already in the table, or `nil` if it has not been added.
    public func id(for string: String) -> StringID? {
        ids[string]
    }

    /// Returns the id for a string, adding it to the table if it is new.
    ///
    /// - Returns: The string's id, and whether it was added by this call. When `inserted` is
    ///   `true`, the receiving side has not seen the string yet and needs a `defineString` op.
    public mutating func intern(_ string: String) -> (id: StringID, inserted: Bool) {
        if let id = ids[string] {
            return (id, false)
        }
        let id = nextID
        strings.append(string)
        ids[string] = id
        return (id, true)
    }

    /// Records a string received in a `defineString` op.
    ///
    /// - Throws: ``StringTableError/unexpectedID(_:expected:)`` unless `id` is ``nextID``, which
    ///   rejects both redefinitions and gaps.
    public mutating func define(_ id: StringID, _ string: String) throws(StringTableError) {
        guard id == nextID else { throw .unexpectedID(id, expected: nextID) }
        strings.append(string)
        if ids[string] == nil {
            ids[string] = id
        }
    }
}

/// Why a `defineString` op could not be added to a ``StringTable``.
public enum StringTableError: Error, Hashable, Sendable {
    /// The op defined `id`, but the table's next id is `expected`.
    case unexpectedID(StringID, expected: StringID)
}
