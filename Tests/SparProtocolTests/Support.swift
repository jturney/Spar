@testable import SparProtocol

/// Wraps a payload in a version 1 patch-batch header.
func frame(_ payload: [UInt8]) -> [UInt8] {
    let length = UInt32(payload.count)
    return [0x55, 0x49, FrameHeader.protocolVersion, 0x01]
        + (0..<4).map { UInt8(truncatingIfNeeded: length >> (8 * UInt32($0))) }
        + payload
}

/// Decodes a frame and returns the error it throws, or `nil` if it decodes.
func decodingError(_ bytes: [UInt8]) -> ProtocolError? {
    do {
        _ = try PatchFrame(decoding: bytes)
        return nil
    } catch {
        return error
    }
}

/// A small, fast, seedable generator (SplitMix64) so randomized tests are reproducible.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
