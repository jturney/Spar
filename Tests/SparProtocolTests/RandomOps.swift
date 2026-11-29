@testable import SparProtocol

/// Generates random ops that stay within ``WireLimits``, biased toward boundary values.
struct RandomOps {
    var rng: SplitMix64

    init(seed: UInt64) {
        rng = SplitMix64(seed: seed)
    }

    mutating func unsigned() -> UInt64 {
        switch Int.random(in: 0..<6, using: &rng) {
        case 0:
            return [
                0, 1, 127, 128, 16_383, 16_384, WireLimits.maxUnsigned - 1, WireLimits.maxUnsigned,
            ]
            .randomElement(using: &rng) ?? 0
        case 1:
            return UInt64.random(in: 0...WireLimits.maxUnsigned, using: &rng)
        default:
            return UInt64.random(in: 0..<1_000, using: &rng)
        }
    }

    mutating func integer() -> Int64 {
        let range = WireLimits.integerRange
        switch Int.random(in: 0..<4, using: &rng) {
        case 0:
            return [0, -1, 1, -64, 64, range.lowerBound, range.upperBound]
                .randomElement(using: &rng) ?? 0
        case 1:
            return Int64.random(in: range, using: &rng)
        default:
            return Int64.random(in: -1_000..<1_000, using: &rng)
        }
    }

    mutating func float() -> Double {
        // Raw bit patterns cover NaN payloads, infinities, subnormals and both zeros.
        Double(bitPattern: rng.next())
    }

    mutating func string() -> String {
        let pool: [Unicode.Scalar] = [
            "a", "Z", "0", " ", "/", "\"", "\\", "\n", "\u{0}", "é", "€", "日", "𝄞", "👩", "\u{200D}",
            "\u{FFFD}",
        ]
        var scalars = String.UnicodeScalarView()
        for _ in 0..<Int.random(in: 0..<12, using: &rng) {
            if Bool.random(using: &rng), let scalar = pool.randomElement(using: &rng) {
                scalars.append(scalar)
            } else {
                // Any scalar value, skipping the surrogate range, which has no scalars.
                var value = UInt32.random(in: 0..<(0x11_0000 - 0x800), using: &rng)
                if value >= 0xD800 { value += 0x800 }
                if let scalar = Unicode.Scalar(value) { scalars.append(scalar) }
            }
        }
        return String(scalars)
    }

    mutating func value() -> PatchValue {
        switch Int.random(in: 0..<6, using: &rng) {
        case 0: .null
        case 1: .bool(Bool.random(using: &rng))
        case 2: .int(integer())
        case 3: .float(float())
        case 4:
            .bytes(
                (0..<Int.random(in: 0..<300, using: &rng)).map { _ in
                    UInt8.random(in: 0...255, using: &rng)
                })
        default: .string(StringID(unsigned()))
        }
    }

    mutating func op() -> PatchOp {
        let node = NodeID(unsigned())
        switch Int.random(in: 0..<13, using: &rng) {
        case 0: return .defineString(StringID(unsigned()), string())
        case 1: return .create(node, kind: StringID(unsigned()))
        case 2: return .createText(node, text: StringID(unsigned()))
        case 3: return .setText(node, text: StringID(unsigned()))
        case 4: return .setProp(node, key: StringID(unsigned()), value: value())
        case 5: return .setStyle(node, key: StringID(unsigned()), value: value())
        case 6: return .setClass(node, classes: StringID(unsigned()))
        case 7: return .insert(parent: node, child: NodeID(unsigned()), before: NodeID(unsigned()))
        case 8: return .remove(node)
        case 9: return .listen(node, event: StringID(unsigned()), handler: HandlerID(unsigned()))
        case 10: return .unlisten(node, event: StringID(unsigned()))
        case 11:
            let args = (0..<Int.random(in: 0..<5, using: &rng)).map { _ in value() }
            return .call(node, method: StringID(unsigned()), args: args)
        default: return .setInputValue(node, value: StringID(unsigned()), seq: unsigned())
        }
    }

    mutating func ops() -> [PatchOp] {
        (0..<Int.random(in: 0..<64, using: &rng)).map { _ in op() }
    }
}
