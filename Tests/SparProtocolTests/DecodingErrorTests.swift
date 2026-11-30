import Testing

@testable import SparProtocol

@Suite struct DecodingErrorTests {
    @Test func truncatedHeader() {
        #expect(decodingError([]) == ProtocolError(.truncated, at: 0))
        #expect(
            decodingError([0x55, 0x49, FrameHeader.protocolVersion, 0x01, 0, 0, 0])
                == ProtocolError(.truncated, at: 7))
    }

    @Test func badMagic() {
        #expect(
            decodingError([0x55, 0x48, 0x01, 0x01, 0, 0, 0, 0]) == ProtocolError(.badMagic, at: 0))
    }

    @Test func unsupportedVersion() {
        #expect(
            decodingError([0x55, 0x49, 0x01, 0x01, 0, 0, 0, 0])
                == ProtocolError(.unsupportedVersion, at: 2), "version 1, which v2 replaces")
        #expect(
            decodingError([0x55, 0x49, FrameHeader.protocolVersion + 1, 0x01, 0, 0, 0, 0])
                == ProtocolError(.unsupportedVersion, at: 2), "a version from the future")
    }

    @Test func unknownFrameKind() {
        #expect(
            decodingError([0x55, 0x49, FrameHeader.protocolVersion, 0x02, 0, 0, 0, 0])
                == ProtocolError(.unknownFrameKind, at: 3))
    }

    @Test func payloadShorterThanDeclared() {
        let bytes: [UInt8] = [
            0x55, 0x49, FrameHeader.protocolVersion, 0x01, 5, 0, 0, 0, 0x09, 0x02, 0x09,
        ]
        #expect(decodingError(bytes) == ProtocolError(.truncated, at: 11))
    }

    @Test func bytesPastTheDeclaredPayload() {
        let bytes: [UInt8] = [
            0x55, 0x49, FrameHeader.protocolVersion, 0x01, 2, 0, 0, 0, 0x09, 0x02, 0x09,
        ]
        #expect(decodingError(bytes) == ProtocolError(.lengthMismatch, at: 10))
    }

    @Test(arguments: [UInt8(0x00), 0x10, 0x1F, 0xFF])
    func unknownOp(code: UInt8) {
        #expect(decodingError(frame([0x09, 0x02, code])) == ProtocolError(.unknownOp, at: 10))
    }

    @Test func unknownValueTag() {
        #expect(
            decodingError(frame([0x05, 0x02, 0x01, 0x07]))
                == ProtocolError(.unknownValueTag, at: 11))
    }

    @Test func aFrameFromAV2BuildStillDecodes() throws {
        // v3 and v4 only add to v2: a v2 extension helper's frames read the same.
        let frame = try #require(
            try? PatchFrame(decoding: [0x55, 0x49, 2, 0x01, 2, 0, 0, 0, 0x09, 0x02]))
        #expect(frame.ops == [.remove(NodeID(2))])
    }

    @Test func opCutShort() {
        #expect(decodingError(frame([0x02, 0x02])) == ProtocolError(.truncated, at: 10))
        #expect(decodingError(frame([0x09, 0x80])) == ProtocolError(.truncated, at: 10))
        #expect(decodingError(frame([0x05, 0x02, 0x01])) == ProtocolError(.truncated, at: 11))
    }

    @Test func stringCutShort() {
        #expect(
            decodingError(frame([0x01, 0x01, 0x05, 0x61])) == ProtocolError(.truncated, at: 12))
    }

    @Test func floatCutShort() {
        let payload: [UInt8] = [0x05, 0x02, 0x01, 0x04, 0, 0, 0]
        #expect(decodingError(frame(payload)) == ProtocolError(.truncated, at: 15))
    }

    @Test func callWithMoreArgsThanBytes() {
        let payload: [UInt8] = [0x0C, 0x02, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F, 0x00]
        #expect(decodingError(frame(payload)) == ProtocolError(.truncated, at: 17))
    }

    @Test(arguments: [
        [UInt8(0xC3), 0x28],  // a lead byte followed by a non-continuation byte
        [0xED, 0xA0, 0x80],  // an encoded UTF-16 surrogate
        [0xC0, 0xAF],  // an overlong encoding of "/"
        [0xF4, 0x90, 0x80, 0x80],  // past U+10FFFF
        [0x80],  // a lone continuation byte
    ])
    func invalidUTF8(bytes: [UInt8]) {
        let payload = [0x01, 0x01, UInt8(bytes.count)] + bytes
        #expect(decodingError(frame(payload)) == ProtocolError(.invalidUTF8, at: 11))
    }

    @Test func errorDescriptionNamesCodeAndOffset() {
        #expect("\(ProtocolError(.unknownOp, at: 312))" == "unknownOp at offset 312")
    }
}
