/// Why a frame failed to decode, and where.
///
/// The codes are the ones the renderer reports in its `error` message, so Swift and TypeScript
/// decoders agree on every malformed frame.
public struct ProtocolError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The kind of failure. The raw value is the code sent in the renderer's `error` message.
    public enum Code: String, CaseIterable, Sendable {
        /// The frame does not start with `0x55 0x49`.
        case badMagic
        /// The frame's protocol version is not one this decoder speaks.
        case unsupportedVersion
        /// The frame kind byte is not a known kind.
        case unknownFrameKind
        /// The bytes extend past the end of the payload the header declares.
        case lengthMismatch
        /// The bytes end before the header, the declared payload, or an op is complete.
        case truncated
        /// An op code is not one of the version's ops.
        case unknownOp
        /// A value's tag byte is not a known tag.
        case unknownValueTag
        /// A varint is longer than any allowed value or exceeds ``WireLimits``.
        case varintOverflow
        /// A varint uses more bytes than its value needs.
        case overlongVarint
        /// A string's bytes are not valid UTF-8.
        case invalidUTF8
    }

    /// The kind of failure.
    public var code: Code

    /// The byte offset from the start of the frame where the failure was found.
    ///
    /// For ``Code/truncated`` it is the offset where more bytes were expected, which is the end
    /// of the available bytes. For the other codes it is the first byte of the offending field.
    public var offset: Int

    /// Creates an error with a code and a byte offset.
    public init(_ code: Code, at offset: Int) {
        self.code = code
        self.offset = offset
    }

    /// A short description such as `unknownOp at offset 312`.
    public var description: String {
        "\(code.rawValue) at offset \(offset)"
    }
}

/// Why a batch of ops could not be encoded.
public enum PatchEncodingError: Error, Hashable, Sendable {
    /// The op at this index carries an id, count, sequence number or integer outside
    /// ``WireLimits``.
    case valueOutOfRange(opIndex: Int)
    /// The encoded payload is larger than ``WireLimits/maxPayloadByteCount``.
    case frameTooLarge(payloadByteCount: Int)
}
