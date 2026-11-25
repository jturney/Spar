/// Numeric limits the wire format imposes.
///
/// Every unsigned varint and every integer value stays within the range a JavaScript `Number`
/// holds exactly, so the renderer never needs `BigInt`.
public enum WireLimits {
    /// The largest unsigned varint: ids, lengths, counts and sequence numbers. `2^53 - 1`.
    public static let maxUnsigned: UInt64 = (1 << 53) - 1

    /// The range of an integer value (tag `3`). `±(2^53 - 1)`.
    public static let integerRange: ClosedRange<Int64> = -((1 << 53) - 1)...((1 << 53) - 1)

    /// The largest payload a frame can carry, since its length is a little-endian `UInt32`.
    ///
    /// It is a `UInt64` so the limit can be written on 32-bit platforms such as wasm32, where
    /// `Int` can't hold it.
    public static let maxPayloadByteCount = UInt64(UInt32.max)
}
