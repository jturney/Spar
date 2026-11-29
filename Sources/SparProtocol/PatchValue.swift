/// A typed value carried by ``PatchOp/setProp(_:key:value:)``, ``PatchOp/setStyle(_:key:value:)``
/// and ``PatchOp/call(_:method:args:)``.
///
/// Floats compare and hash by bit pattern, so a value that round-trips through the wire is equal
/// to itself even when it is NaN, and `-0.0` stays distinct from `0.0`.
public enum PatchValue: Hashable, Sendable {
    /// Removes the property or style. Tag `0`.
    case null
    /// A boolean. Tags `1` (false) and `2` (true).
    case bool(Bool)
    /// An integer within ``WireLimits/integerRange``. Tag `3`, zigzag varint.
    case int(Int64)
    /// A 64-bit float. Tag `4`, little-endian IEEE 754 bits.
    case float(Double)
    /// A string from the session string table. Tag `5`.
    case string(StringID)
    /// Raw bytes, carried in place rather than in the string table, which keeps every string for
    /// the session. Only calls take them, such as a file's next chunk. Tag `6`, a length varint
    /// then the bytes. Protocol v3.
    case bytes([UInt8])

    /// Compares two values, treating floats as equal only when their bit patterns are equal.
    public static func == (lhs: PatchValue, rhs: PatchValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): true
        case (.bool(let a), .bool(let b)): a == b
        case (.int(let a), .int(let b)): a == b
        case (.float(let a), .float(let b)): a.bitPattern == b.bitPattern
        case (.string(let a), .string(let b)): a == b
        case (.bytes(let a), .bytes(let b)): a == b
        default: false
        }
    }

    /// Hashes the value consistently with ``==(_:_:)``.
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .null:
            hasher.combine(0)
        case .bool(let value):
            hasher.combine(value ? 2 : 1)
        case .int(let value):
            hasher.combine(3)
            hasher.combine(value)
        case .float(let value):
            hasher.combine(4)
            hasher.combine(value.bitPattern)
        case .string(let value):
            hasher.combine(5)
            hasher.combine(value)
        case .bytes(let value):
            hasher.combine(6)
            hasher.combine(value)
        }
    }
}
