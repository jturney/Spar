/// Fixed values in the header that opens every patch frame.
///
/// `docs/protocol.md` is the source of truth for the wire format. A frame header is eight bytes:
/// two magic bytes, the protocol version, the frame kind, and the payload length as a
/// little-endian `UInt32`.
public enum FrameHeader {
    /// The two magic bytes that open every frame, `0x55 0x49` ("UI").
    public static let magic: [UInt8] = [0x55, 0x49]

    /// The patch protocol version this build speaks, and writes in every frame.
    public static let protocolVersion: UInt8 = 5

    /// The versions this build reads: v3, v4 and v5 only add to v2, so a frame from a v2 build,
    /// such as an extension's helper built before v3, reads the same.
    public static let supportedVersions: ClosedRange<UInt8> = 2...5

    /// The frame kind of a patch batch, the only kind in version 1.
    public static let patchBatchKind: UInt8 = 0x01

    /// The size of the frame header in bytes.
    public static let byteCount = 8
}
