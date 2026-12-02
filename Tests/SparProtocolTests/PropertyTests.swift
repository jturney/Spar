import Testing

@testable import SparProtocol

/// Randomized round-trip and robustness checks. Seeds are fixed, so a failure names the seed that
/// reproduces it.
@Suite struct PropertyTests {
    static let seeds: [UInt64] = Array(0..<300)

    @Test(arguments: seeds)
    func randomSequencesRoundTrip(seed: UInt64) throws {
        var random = RandomOps(seed: seed)
        let ops = random.ops()
        let bytes = try PatchFrame(ops: ops).encoded()
        let decoded = try PatchFrame(decoding: bytes)
        #expect(decoded.ops == ops)
        #expect(try decoded.encoded() == bytes)
    }

    @Test(arguments: seeds.prefix(50))
    func everyStrictPrefixIsTruncated(seed: UInt64) throws {
        var random = RandomOps(seed: seed)
        let bytes = try PatchFrame(ops: random.ops()).encoded()
        for length in 0..<bytes.count {
            let error = decodingError(Array(bytes.prefix(length)))
            #expect(error == ProtocolError(.truncated, at: length), "prefix of \(length) bytes")
        }
    }

    /// A corrupted frame either fails with an error or decodes to ops that re-encode to exactly
    /// the corrupted bytes, since every value has one valid encoding.
    @Test(arguments: seeds)
    func corruptedFramesFailCleanlyOrStayCanonical(seed: UInt64) throws {
        var random = RandomOps(seed: seed)
        let original = try PatchFrame(ops: random.ops()).encoded()
        for _ in 0..<64 {
            var bytes = original
            for _ in 0..<Int.random(in: 1...3, using: &random.rng) {
                let index = Int.random(in: 0..<bytes.count, using: &random.rng)
                bytes[index] = UInt8.random(in: 0...255, using: &random.rng)
            }
            if let error = decodingError(bytes) {
                #expect(error.offset >= 0 && error.offset <= bytes.count)
            } else {
                // A version byte corrupted to an older version this build reads decodes the
                // same, and is written as the current version again.
                var canonical = bytes
                canonical[2] = FrameHeader.protocolVersion
                #expect(try PatchFrame(decoding: bytes).encoded() == canonical)
            }
        }
    }

    /// Random payloads behind a valid header exercise the decoder well away from encoder output.
    @Test(arguments: seeds)
    func randomPayloadsFailCleanlyOrStayCanonical(seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        let payload = (0..<Int.random(in: 0..<40, using: &rng)).map { _ in
            UInt8.random(in: 0...255, using: &rng)
        }
        let bytes = frame(payload)
        if let error = decodingError(bytes) {
            #expect(error.offset >= 8 && error.offset <= bytes.count)
        } else {
            #expect(try PatchFrame(decoding: bytes).encoded() == bytes)
        }
    }
}
