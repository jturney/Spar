import Testing

@testable import SparProtocol

/// One shared fixture: a frame and either its decoded ops or the error decoding must report.
struct FixtureCase: Sendable, CustomTestStringConvertible {
    enum Expected: Sendable {
        case ops([PatchOp])
        case error(ProtocolError)
    }

    var name: String
    var description: String
    var bytes: [UInt8]
    var expected: Expected

    var testDescription: String { name }

    static func valid(_ name: String, _ description: String, _ ops: [PatchOp]) -> FixtureCase {
        // Every op in these cases is within the wire limits; encoding cannot fail.
        let bytes = (try? PatchFrame(ops: ops).encoded()) ?? []
        return FixtureCase(name: name, description: description, bytes: bytes, expected: .ops(ops))
    }

    static func invalid(
        _ name: String, _ description: String, _ bytes: [UInt8], _ code: ProtocolError.Code,
        at offset: Int
    ) -> FixtureCase {
        FixtureCase(
            name: name, description: description, bytes: bytes,
            expected: .error(ProtocolError(code, at: offset)))
    }

    var json: String {
        var fields: [(String, FixtureJSON)] = [("description", .string(description))]
        switch expected {
        case .ops(let ops):
            fields.append(("ops", .array(ops.map(FixtureJSON.init))))
        case .error(let error):
            fields.append(
                (
                    "error",
                    .object([
                        ("code", .string(error.code.rawValue)),
                        ("offset", .int(Int64(error.offset))),
                    ])
                ))
        }
        return FixtureJSON.object(fields).rendered() + "\n"
    }
}

extension FixtureCase {
    static let all: [FixtureCase] = valid + invalid

    static let valid: [FixtureCase] = {
        let s = StringID.init(_:)
        let n = NodeID.init(_:)
        let max = WireLimits.maxUnsigned
        let range = WireLimits.integerRange

        var counter = PatchBatchBuilder()
        counter.create(n(2), kind: "div")
        counter.setClass(n(2), classes: "counter")
        counter.create(n(3), kind: "span")
        counter.createText(n(4), text: "Count: 0")
        counter.insert(n(4), into: n(3))
        counter.create(n(5), kind: "button")
        counter.setProp(n(5), key: "type", value: .string("button"))
        counter.createText(n(6), text: "Increment")
        counter.insert(n(6), into: n(5))
        counter.listen(n(5), event: "click", handler: HandlerID(1))
        counter.insert(n(3), into: n(2))
        counter.insert(n(5), into: n(2))
        counter.insert(n(2), into: .root)

        return [
            .valid("empty", "A frame with no ops.", []),
            .valid(
                "op-define-string", "defineString adds a string to the session table.",
                [.defineString(s(1), "div")]),
            .valid(
                "op-create", "create makes an element of a kind.",
                [.defineString(s(1), "div"), .create(n(2), kind: s(1))]),
            .valid(
                "op-create-namespaced", "A namespaced kind goes to a plugin renderer.",
                [.defineString(s(1), "charts/line"), .create(n(2), kind: s(1))]),
            .valid(
                "op-create-text", "createText makes a text node.",
                [.defineString(s(1), "Hello"), .createText(n(2), text: s(1))]),
            .valid(
                "op-set-text", "setText replaces a text node's content.",
                [
                    .defineString(s(1), "Hello"), .createText(n(2), text: s(1)),
                    .defineString(s(2), "Goodbye"), .setText(n(2), text: s(2)),
                ]),
            .valid(
                "op-set-prop", "setProp sets and then removes an attribute.",
                [
                    .defineString(s(1), "input"), .create(n(2), kind: s(1)),
                    .defineString(s(2), "disabled"),
                    .setProp(n(2), key: s(2), value: .bool(true)),
                    .setProp(n(2), key: s(2), value: .null),
                ]),
            .valid(
                "op-set-style", "setStyle sets and then removes one CSS property.",
                [
                    .defineString(s(1), "div"), .create(n(2), kind: s(1)),
                    .defineString(s(2), "width"), .defineString(s(3), "120px"),
                    .setStyle(n(2), key: s(2), value: .string(s(3))),
                    .setStyle(n(2), key: s(2), value: .null),
                ]),
            .valid(
                "op-set-class", "setClass replaces the class list.",
                [
                    .defineString(s(1), "div"), .create(n(2), kind: s(1)),
                    .defineString(s(2), "card card--raised"), .setClass(n(2), classes: s(2)),
                ]),
            .valid(
                "op-insert", "insert appends, inserts before a sibling, and moves.",
                [
                    .defineString(s(1), "li"), .create(n(2), kind: s(1)),
                    .create(n(3), kind: s(1)), .create(n(4), kind: s(1)),
                    .insert(parent: .root, child: n(2), before: .null),
                    .insert(parent: .root, child: n(3), before: n(2)),
                    .insert(parent: .root, child: n(4), before: .null),
                    .insert(parent: .root, child: n(2), before: n(3)),
                ]),
            .valid(
                "op-remove", "remove drops a node and its subtree.",
                [
                    .defineString(s(1), "div"), .create(n(2), kind: s(1)),
                    .insert(parent: .root, child: n(2), before: .null), .remove(n(2)),
                ]),
            .valid(
                "op-listen", "listen forwards a DOM event with a handler id.",
                [
                    .defineString(s(1), "button"), .create(n(2), kind: s(1)),
                    .defineString(s(2), "click"),
                    .listen(n(2), event: s(2), handler: HandlerID(42)),
                ]),
            .valid(
                "op-unlisten", "unlisten stops forwarding an event.",
                [
                    .defineString(s(1), "button"), .create(n(2), kind: s(1)),
                    .defineString(s(2), "click"),
                    .listen(n(2), event: s(2), handler: HandlerID(42)),
                    .unlisten(n(2), event: s(2)),
                ]),
            .valid(
                "op-call", "call with no arguments and with one of each value type.",
                [
                    .defineString(s(1), "input"), .create(n(2), kind: s(1)),
                    .defineString(s(2), "focus"), .call(n(2), method: s(2), args: []),
                    .defineString(s(3), "scrollIntoView"), .defineString(s(4), "center"),
                    .call(
                        n(2), method: s(3),
                        args: [
                            .null, .bool(false), .bool(true), .int(-7), .float(0.5), .string(s(4)),
                        ]),
                ]),
            .valid(
                "op-call-scroll-into-view",
                "scrollIntoView with no argument, then with each of its alignments.",
                [
                    .defineString(s(1), "div"), .create(n(2), kind: s(1)),
                    .insert(parent: .root, child: n(2), before: .null),
                    .defineString(s(2), "scrollIntoView"), .defineString(s(3), "start"),
                    .defineString(s(4), "center"), .defineString(s(5), "end"),
                    .defineString(s(6), "nearest"),
                    .call(n(2), method: s(2), args: []),
                    .call(n(2), method: s(2), args: [.string(s(3))]),
                    .call(n(2), method: s(2), args: [.string(s(4))]),
                    .call(n(2), method: s(2), args: [.string(s(5))]),
                    .call(n(2), method: s(2), args: [.string(s(6))]),
                ]),
            .valid(
                "op-call-popover",
                "call showPopover and hidePopover on an element with the popover attribute.",
                [
                    .defineString(s(1), "div"), .create(n(2), kind: s(1)),
                    .defineString(s(2), "popover"), .defineString(s(3), "auto"),
                    .setProp(n(2), key: s(2), value: .string(s(3))),
                    .defineString(s(4), "showPopover"), .call(n(2), method: s(4), args: []),
                    .defineString(s(5), "hidePopover"), .call(n(2), method: s(5), args: []),
                ]),
            .valid(
                "op-set-input-value", "setInputValue carries a value and a sequence number.",
                [
                    .defineString(s(1), "input"), .create(n(2), kind: s(1)),
                    .defineString(s(2), "12,500"), .setInputValue(n(2), value: s(2), seq: 7),
                ]),
            .valid(
                "op-animate",
                "animate opens a segment with a spring, then with the motion tokens, then ends it.",
                [
                    .animate(scope: n(1), duration: .float(0.35), bounce: .float(0.2)),
                    .animate(scope: n(2), duration: .null, bounce: .null),
                    .animate(scope: n(0), duration: .null, bounce: .null),
                ]),
            .valid(
                "op-leave", "leave starts an element leaving; remove frees it later.",
                [.leave(n(2)), .remove(n(2))]),
            .valid(
                "op-refuse-drops",
                "refuseDrops marks two destinations refusing, each with its reason, then takes one back.",
                [
                    .defineString(s(1), "div"), .create(n(2), kind: s(1)),
                    .create(n(3), kind: s(1)),
                    .defineString(s(2), "The bin is full"),
                    .defineString(s(3), "Already here"),
                    .refuseDrops([
                        DropRefusal(node: n(2), reason: s(2)),
                        DropRefusal(node: n(3), reason: s(3)),
                    ]),
                    .refuseDrops([DropRefusal(node: n(3), reason: nil)]),
                ]),
            .valid(
                "value-bytes",
                "A call's bytes values, carried in place: none, every byte that needs care, and one more.",
                [
                    .defineString(s(1), "writeFile"),
                    .call(
                        n(1), method: s(1),
                        args: [
                            .int(3), .bytes([]), .bytes([0x00, 0x55, 0x49, 0x7F, 0x80, 0xFF]),
                            .bytes(Array(repeating: 0xA5, count: 200)),
                        ]),
                ]),
            .valid(
                "values", "Every value tag, with integer and float edge cases.",
                [
                    .defineString(s(1), "data-x"), .defineString(s(2), "text"),
                    .setProp(n(2), key: s(1), value: .null),
                    .setProp(n(2), key: s(1), value: .bool(false)),
                    .setProp(n(2), key: s(1), value: .bool(true)),
                    .setProp(n(2), key: s(1), value: .int(0)),
                    .setProp(n(2), key: s(1), value: .int(-1)),
                    .setProp(n(2), key: s(1), value: .int(64)),
                    .setProp(n(2), key: s(1), value: .int(range.upperBound)),
                    .setProp(n(2), key: s(1), value: .int(range.lowerBound)),
                    .setProp(n(2), key: s(1), value: .float(1.5)),
                    .setProp(n(2), key: s(1), value: .float(-0.0)),
                    .setProp(n(2), key: s(1), value: .float(.infinity)),
                    .setProp(n(2), key: s(1), value: .float(-.infinity)),
                    .setProp(n(2), key: s(1), value: .float(.nan)),
                    .setProp(
                        n(2), key: s(1), value: .float(Double(bitPattern: 0x7FF0_0000_0000_0001))),
                    .setProp(n(2), key: s(1), value: .float(.leastNonzeroMagnitude)),
                    .setProp(n(2), key: s(1), value: .float(.greatestFiniteMagnitude)),
                    .setProp(n(2), key: s(1), value: .string(s(2))),
                ]),
            .valid(
                "strings-unicode", "Empty, escaped, multi-byte and multi-scalar strings.",
                [
                    .defineString(s(1), ""),
                    .defineString(s(2), "quote \" backslash \\ newline \n tab \t nul \u{0}"),
                    .defineString(s(3), "héllo"),
                    .defineString(s(4), "€ 12,500.00"),
                    .defineString(s(5), "日本語"),
                    .defineString(s(6), "𝄞"),
                    .defineString(s(7), "👩‍💻"),
                    .defineString(s(8), "e\u{301}"),
                ]),
            .valid(
                "varint-boundaries", "Ids at each varint length boundary, up to the maximum.",
                [127, 128, 16_383, 16_384, 2_097_151, 2_097_152, max - 1, max].map {
                    .remove(n($0))
                }),
            .valid(
                "counter-mount", "Mounting a counter: a label, a button and a click listener.",
                counter.takeFrame().ops),
        ]
    }()

    static let invalid: [FixtureCase] = [
        .invalid(
            "error-truncated-header", "Fewer than eight bytes.",
            [0x55, 0x49, FrameHeader.protocolVersion], .truncated,
            at: 3),
        .invalid(
            "error-bad-magic", "The frame does not start with \"UI\".",
            [0x55, 0x4A, 0x01, 0x01, 0, 0, 0, 0], .badMagic, at: 0),
        .invalid(
            "error-unsupported-version", "Protocol version 1, which this version replaces.",
            [0x55, 0x49, 0x01, 0x01, 0, 0, 0, 0], .unsupportedVersion, at: 2),
        .invalid(
            "error-unknown-frame-kind", "Frame kind 0x02.",
            [0x55, 0x49, FrameHeader.protocolVersion, 0x02, 0, 0, 0, 0], .unknownFrameKind, at: 3),
        .invalid(
            "error-truncated-payload", "The header declares five payload bytes; three follow.",
            [0x55, 0x49, FrameHeader.protocolVersion, 0x01, 5, 0, 0, 0, 0x09, 0x02, 0x09],
            .truncated, at: 11),
        .invalid(
            "error-length-mismatch", "One byte follows the declared payload.",
            [0x55, 0x49, FrameHeader.protocolVersion, 0x01, 2, 0, 0, 0, 0x09, 0x02, 0x09],
            .lengthMismatch, at: 10),
        .invalid(
            "error-unknown-op", "Op code 0x1F after a valid remove.",
            frame([0x09, 0x02, 0x1F]), .unknownOp, at: 10),
        .invalid(
            "error-unknown-value-tag", "A setProp value with tag 7.",
            frame([0x05, 0x02, 0x01, 0x07]), .unknownValueTag, at: 11),
        .invalid(
            "error-truncated-bytes", "A call's bytes value declares four bytes; two follow.",
            frame([0x0C, 0x01, 0x01, 0x01, 0x06, 0x04, 0xAB, 0xCD]), .truncated, at: 16),
        .invalid(
            "error-truncated-op", "A create op missing its kind.",
            frame([0x02, 0x02]), .truncated, at: 10),
        .invalid(
            "error-varint-overflow", "A node id of 2^53, one past the maximum.",
            frame([0x09, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x10]), .varintOverflow, at: 9),
        .invalid(
            "error-integer-overflow", "An integer value of -2^53, one below the range.",
            frame([0x05, 0x02, 0x01, 0x03, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x1F]),
            .varintOverflow, at: 12),
        .invalid(
            "error-overlong-varint", "Node id 2 written in two bytes.",
            frame([0x09, 0x82, 0x00]), .overlongVarint, at: 9),
        .invalid(
            "error-invalid-utf8", "A string holding an encoded UTF-16 surrogate.",
            frame([0x01, 0x01, 0x03, 0xED, 0xA0, 0x80]), .invalidUTF8, at: 11),
    ]
}
