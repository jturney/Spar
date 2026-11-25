import Testing

@testable import SparProtocol

@Suite struct VarintTests {
    func encode(_ value: UInt64) -> [UInt8] {
        var writer = ByteWriter()
        writer.varint(value)
        return writer.bytes
    }

    func decode(_ bytes: [UInt8]) throws(ProtocolError) -> UInt64 {
        var reader = ByteReader(bytes, from: 0, to: bytes.count)
        let value = try reader.varint()
        #expect(reader.isAtEnd)
        return value
    }

    static let boundaryCases: [(UInt64, [UInt8])] = [
        (0, [0x00]),
        (1, [0x01]),
        (127, [0x7F]),
        (128, [0x80, 0x01]),
        (300, [0xAC, 0x02]),
        (16_383, [0xFF, 0x7F]),
        (16_384, [0x80, 0x80, 0x01]),
        (WireLimits.maxUnsigned, [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F]),
    ]

    @Test(arguments: boundaryCases)
    func boundaries(value: UInt64, bytes: [UInt8]) throws {
        #expect(encode(value) == bytes)
        #expect(try decode(bytes) == value)
    }

    @Test func rejectsOnePastTheMaximum() {
        let bytes: [UInt8] = [0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x10]
        #expect(throws: ProtocolError(.varintOverflow, at: 0)) { try decode(bytes) }
    }

    @Test func rejectsANinthByte() {
        let bytes: [UInt8] = [0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01]
        #expect(throws: ProtocolError(.varintOverflow, at: 0)) { try decode(bytes) }
    }

    @Test(arguments: [[UInt8(0x80), 0x00], [0x81, 0x80, 0x00], [0xFF, 0x80, 0x80, 0x00]])
    func rejectsOverlongForms(bytes: [UInt8]) {
        #expect(throws: ProtocolError(.overlongVarint, at: 0)) { try decode(bytes) }
    }

    @Test func rejectsAnIntegerOutsideTheRange() {
        // The zigzag form of -2^53, one below the range.
        let payload: [UInt8] = [0x05, 0x02, 0x01, 0x03] + Array(repeating: 0xFF, count: 7) + [0x1F]
        #expect(decodingError(frame(payload)) == ProtocolError(.varintOverflow, at: 12))
    }

    @Test func encoderRejectsNumbersOutsideTheLimits() {
        let tooBig = WireLimits.maxUnsigned + 1
        let ops: [PatchOp] = [
            .remove(NodeID(tooBig)),
            .setProp(NodeID(2), key: StringID(1), value: .int(Int64.max)),
            .setProp(NodeID(2), key: StringID(1), value: .int(-(1 << 53))),
            .setInputValue(NodeID(2), value: StringID(1), seq: tooBig),
            .call(NodeID(2), method: StringID(1), args: [.null, .string(StringID(tooBig))]),
        ]
        for op in ops {
            #expect(throws: PatchEncodingError.valueOutOfRange(opIndex: 1)) {
                try PatchFrame(ops: [.remove(NodeID(2)), op]).encoded()
            }
        }
    }
}
