import Testing

@testable import SparProtocol

/// Each op against bytes assembled by hand from `docs/protocol.md`, so the encoder is checked
/// against the spec rather than only against its own decoder.
@Suite struct OpEncodingTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var op: PatchOp
        var payload: [UInt8]
        var testDescription: String { "\(op)" }
    }

    static let cases: [Case] = [
        Case(op: .defineString(StringID(1), "div"), payload: [0x01, 0x01, 0x03, 0x64, 0x69, 0x76]),
        Case(op: .create(NodeID(2), kind: StringID(1)), payload: [0x02, 0x02, 0x01]),
        Case(op: .createText(NodeID(3), text: StringID(2)), payload: [0x03, 0x03, 0x02]),
        Case(op: .setText(NodeID(3), text: StringID(4)), payload: [0x04, 0x03, 0x04]),
        Case(
            op: .setProp(NodeID(2), key: StringID(5), value: .bool(true)),
            payload: [0x05, 0x02, 0x05, 0x02]),
        Case(
            op: .setStyle(NodeID(2), key: StringID(6), value: .null),
            payload: [0x06, 0x02, 0x06, 0x00]),
        Case(op: .setClass(NodeID(2), classes: StringID(7)), payload: [0x07, 0x02, 0x07]),
        Case(
            op: .insert(parent: .root, child: NodeID(2), before: .null),
            payload: [0x08, 0x01, 0x02, 0x00]),
        Case(op: .remove(NodeID(300)), payload: [0x09, 0xAC, 0x02]),
        Case(
            op: .listen(NodeID(2), event: StringID(8), handler: HandlerID(42)),
            payload: [0x0A, 0x02, 0x08, 0x2A]),
        Case(op: .unlisten(NodeID(2), event: StringID(8)), payload: [0x0B, 0x02, 0x08]),
        Case(
            op: .call(
                NodeID(2), method: StringID(9),
                args: [.int(-1), .float(1.5), .string(StringID(10)), .bool(false)]),
            payload: [
                0x0C, 0x02, 0x09, 0x04,
                0x03, 0x01,
                0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF8, 0x3F,
                0x05, 0x0A,
                0x01,
            ]),
        Case(
            op: .setInputValue(NodeID(5), value: StringID(11), seq: 7),
            payload: [0x0D, 0x05, 0x0B, 0x07]),
    ]

    @Test(arguments: cases)
    func encodesToSpecBytes(_ testCase: Case) throws {
        #expect(try PatchFrame(ops: [testCase.op]).encoded() == frame(testCase.payload))
    }

    @Test(arguments: cases)
    func decodesSpecBytes(_ testCase: Case) throws {
        #expect(try PatchFrame(decoding: frame(testCase.payload)).ops == [testCase.op])
    }

    @Test func coversEveryOpcode() {
        let codes = Set(Self.cases.compactMap { $0.payload.first })
        #expect(codes == Set((0x01...0x0D).map { UInt8($0) }))
    }

    @Test func emptyFrameIsJustTheHeader() throws {
        #expect(
            try PatchFrame().encoded() == [
                0x55, 0x49, FrameHeader.protocolVersion, 0x01, 0, 0, 0, 0,
            ])
        #expect(try PatchFrame(decoding: frame([])).ops == [])
    }

    @Test func payloadLengthIsLittleEndian() throws {
        let ops = Array(repeating: PatchOp.remove(NodeID(300)), count: 100)
        let bytes = try PatchFrame(ops: ops).encoded()
        #expect(bytes[4..<8] == [0x2C, 0x01, 0x00, 0x00])
        #expect(bytes.count == 8 + 300)
    }

    @Test func decodesFromASliceWithANonZeroStartIndex() throws {
        let bytes = [0xEE, 0xEE] + frame([0x09, 0x05])
        #expect(try PatchFrame(decoding: bytes[2...]).ops == [.remove(NodeID(5))])
    }
}
