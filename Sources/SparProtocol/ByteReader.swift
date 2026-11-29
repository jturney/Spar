/// Reads wire-format fields from a frame, reporting errors with frame-relative offsets.
struct ByteReader<Bytes: RandomAccessCollection> where Bytes.Element == UInt8, Bytes.Index == Int {
    let bytes: Bytes
    /// The frame-relative offset one past the last readable byte.
    let end: Int
    /// The frame-relative offset of the next byte to read.
    var offset: Int

    init(_ bytes: Bytes, from offset: Int, to end: Int) {
        self.bytes = bytes
        self.offset = offset
        self.end = end
    }

    var isAtEnd: Bool { offset >= end }

    var remaining: Int { end - offset }

    mutating func byte() throws(ProtocolError) -> UInt8 {
        guard offset < end else { throw ProtocolError(.truncated, at: end) }
        let value = bytes[bytes.startIndex + offset]
        offset += 1
        return value
    }

    /// Reads a shortest-form unsigned LEB128 varint no larger than `max`.
    mutating func varint(max: UInt64 = WireLimits.maxUnsigned) throws(ProtocolError) -> UInt64 {
        let start = offset
        var value: UInt64 = 0
        var shift: UInt64 = 0
        var count = 0
        while true {
            // Eight groups of seven bits hold every allowed value; a ninth byte never fits.
            guard count < 8 else { throw ProtocolError(.varintOverflow, at: start) }
            let next = try byte()
            count += 1
            value |= UInt64(next & 0x7F) << shift
            shift += 7
            if next & 0x80 == 0 {
                guard count == 1 || next != 0 else {
                    throw ProtocolError(.overlongVarint, at: start)
                }
                break
            }
        }
        guard value <= max else { throw ProtocolError(.varintOverflow, at: start) }
        return value
    }

    /// Reads a zigzag-encoded signed varint within ``WireLimits/integerRange``.
    mutating func signedVarint() throws(ProtocolError) -> Int64 {
        // The zigzag form of the integer range's ends is at most 2^54 - 2.
        let raw = try varint(max: (1 << 54) - 2)
        return Int64(bitPattern: raw >> 1) ^ -Int64(bitPattern: raw & 1)
    }

    mutating func float64() throws(ProtocolError) -> Double {
        guard remaining >= 8 else { throw ProtocolError(.truncated, at: end) }
        var bits: UInt64 = 0
        for index in 0..<8 {
            bits |= UInt64(bytes[bytes.startIndex + offset + index]) << (8 * UInt64(index))
        }
        offset += 8
        return Double(bitPattern: bits)
    }

    /// Reads a byte length and that many bytes of UTF-8.
    /// A length varint, then that many bytes.
    mutating func rawBytes() throws(ProtocolError) -> [UInt8] {
        let length = try varint()
        guard length <= UInt64(remaining) else { throw ProtocolError(.truncated, at: end) }
        let start = bytes.startIndex + offset
        let value = Array(bytes[start..<(start + Int(length))])
        offset += Int(length)
        return value
    }

    mutating func string() throws(ProtocolError) -> String {
        let length = try varint()
        guard length <= UInt64(remaining) else { throw ProtocolError(.truncated, at: end) }
        let start = bytes.startIndex + offset
        let utf8 = bytes[start..<(start + Int(length))]
        let value = String(decoding: utf8, as: UTF8.self)
        // Decoding replaces invalid sequences with U+FFFD, so valid input re-encodes identically.
        guard value.utf8.elementsEqual(utf8) else { throw ProtocolError(.invalidUTF8, at: offset) }
        offset += Int(length)
        return value
    }

    mutating func uint32() throws(ProtocolError) -> UInt32 {
        guard remaining >= 4 else { throw ProtocolError(.truncated, at: end) }
        var value: UInt32 = 0
        for index in 0..<4 {
            value |= UInt32(bytes[bytes.startIndex + offset + index]) << (8 * UInt32(index))
        }
        offset += 4
        return value
    }
}
