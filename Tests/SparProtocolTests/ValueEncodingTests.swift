import Testing

@testable import SparProtocol

@Suite struct ValueEncodingTests {
    func encode(_ value: PatchValue) throws -> [UInt8] {
        let bytes = try PatchFrame(ops: [.setProp(NodeID(2), key: StringID(1), value: value)])
            .encoded()
        return Array(bytes.dropFirst(8 + 3))
    }

    @Test func tags() throws {
        #expect(try encode(.null) == [0x00])
        #expect(try encode(.bool(false)) == [0x01])
        #expect(try encode(.bool(true)) == [0x02])
        #expect(try encode(.string(StringID(300))) == [0x05, 0xAC, 0x02])
    }

    @Test func integersAreZigzagged() throws {
        #expect(try encode(.int(0)) == [0x03, 0x00])
        #expect(try encode(.int(-1)) == [0x03, 0x01])
        #expect(try encode(.int(1)) == [0x03, 0x02])
        #expect(try encode(.int(-2)) == [0x03, 0x03])
        #expect(try encode(.int(-64)) == [0x03, 0x7F])
        #expect(try encode(.int(64)) == [0x03, 0x80, 0x01])
    }

    @Test func integerRangeEndsUseFiftyFourBits() throws {
        let max = WireLimits.integerRange.upperBound
        let min = WireLimits.integerRange.lowerBound
        let ones = [UInt8](repeating: 0xFF, count: 6)
        #expect(try encode(.int(max)) == [0x03, 0xFE] + ones + [0x1F])
        #expect(try encode(.int(min)) == [0x03, 0xFD] + ones + [0x1F])
    }

    @Test func floatsAreLittleEndianBits() throws {
        #expect(try encode(.float(1.5)) == [0x04, 0, 0, 0, 0, 0, 0, 0xF8, 0x3F])
        #expect(try encode(.float(-0.0)) == [0x04, 0, 0, 0, 0, 0, 0, 0, 0x80])
    }

    @Test func floatsCompareByBitPattern() {
        #expect(PatchValue.float(.nan) == .float(.nan))
        #expect(PatchValue.float(0.0) != .float(-0.0))
        #expect(PatchValue.float(.nan).hashValue == PatchValue.float(.nan).hashValue)
    }

    @Test func nanPayloadSurvivesRoundTrip() throws {
        let signaling = Double(bitPattern: 0x7FF0_0000_0000_0001)
        let op = PatchOp.setProp(NodeID(2), key: StringID(1), value: .float(signaling))
        let decoded = try PatchFrame(decoding: PatchFrame(ops: [op]).encoded()).ops
        guard case .setProp(_, _, .float(let value)) = decoded.first else {
            Issue.record("expected a float setProp, got \(decoded)")
            return
        }
        #expect(value.bitPattern == 0x7FF0_0000_0000_0001)
    }
}
