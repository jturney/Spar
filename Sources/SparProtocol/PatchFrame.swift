/// One batch of patch ops, the unit Swift sends to the renderer after each update pass.
///
/// A frame encodes to the eight-byte ``FrameHeader`` followed by its ops in order. Every value
/// has exactly one valid encoding, so decoding a frame and encoding the result reproduces the
/// original bytes.
public struct PatchFrame: Hashable, Sendable {
    /// The ops in the order the renderer applies them.
    public var ops: [PatchOp]

    /// Creates a frame from ops in application order.
    public init(ops: [PatchOp] = []) {
        self.ops = ops
    }

    /// Encodes the frame, header included.
    ///
    /// - Throws: ``PatchEncodingError/valueOutOfRange(opIndex:)`` if an op carries a number
    ///   outside ``WireLimits``, or ``PatchEncodingError/frameTooLarge(payloadByteCount:)`` if the
    ///   payload does not fit the header's length field.
    public func encoded() throws(PatchEncodingError) -> [UInt8] {
        var writer = ByteWriter()
        writer.bytes.reserveCapacity(FrameHeader.byteCount + ops.count * 4)
        writer.bytes.append(contentsOf: FrameHeader.magic)
        writer.byte(FrameHeader.protocolVersion)
        writer.byte(FrameHeader.patchBatchKind)
        writer.bytes.append(contentsOf: [0, 0, 0, 0])
        for (index, op) in ops.enumerated() {
            guard op.isWithinWireLimits else { throw .valueOutOfRange(opIndex: index) }
            writer.op(op)
        }
        let payloadByteCount = writer.bytes.count - FrameHeader.byteCount
        guard UInt64(payloadByteCount) <= WireLimits.maxPayloadByteCount else {
            throw .frameTooLarge(payloadByteCount: payloadByteCount)
        }
        writer.uint32(UInt32(payloadByteCount), at: 4)
        return writer.bytes
    }

    /// Decodes exactly one frame.
    ///
    /// The bytes must hold the header and exactly the payload it declares. Decoding checks the
    /// wire format only; it does not resolve string ids or check node ids.
    ///
    /// - Throws: A ``ProtocolError`` naming the first malformed field and its offset.
    public init<Bytes: RandomAccessCollection>(
        decoding bytes: Bytes
    ) throws(ProtocolError) where Bytes.Element == UInt8, Bytes.Index == Int {
        var header = ByteReader(bytes, from: 0, to: bytes.count)
        guard bytes.count >= FrameHeader.byteCount else {
            throw ProtocolError(.truncated, at: bytes.count)
        }
        guard try header.byte() == FrameHeader.magic[0], try header.byte() == FrameHeader.magic[1]
        else { throw ProtocolError(.badMagic, at: 0) }
        guard FrameHeader.supportedVersions.contains(try header.byte()) else {
            throw ProtocolError(.unsupportedVersion, at: 2)
        }
        guard try header.byte() == FrameHeader.patchBatchKind else {
            throw ProtocolError(.unknownFrameKind, at: 3)
        }
        // Compared as UInt64 first: on 32-bit platforms a declared length can exceed Int.max.
        let declared = UInt64(try header.uint32())
        guard UInt64(bytes.count - FrameHeader.byteCount) >= declared else {
            throw ProtocolError(.truncated, at: bytes.count)
        }
        let frameEnd = FrameHeader.byteCount + Int(declared)
        guard bytes.count == frameEnd else { throw ProtocolError(.lengthMismatch, at: frameEnd) }

        var reader = ByteReader(bytes, from: FrameHeader.byteCount, to: frameEnd)
        var ops: [PatchOp] = []
        while !reader.isAtEnd {
            ops.append(try reader.op())
        }
        self.ops = ops
    }
}

extension PatchOp {
    /// Whether every number in the op fits ``WireLimits``.
    var isWithinWireLimits: Bool {
        func fits(_ value: UInt64) -> Bool { value <= WireLimits.maxUnsigned }
        func fits(_ value: PatchValue) -> Bool {
            switch value {
            case .null, .bool, .float: true
            case .int(let value): WireLimits.integerRange.contains(value)
            case .string(let id): fits(id.rawValue)
            case .bytes(let bytes): fits(UInt64(bytes.count))
            }
        }
        switch self {
        case .defineString(let id, let value):
            return fits(id.rawValue) && fits(UInt64(value.utf8.count))
        case .create(let node, let id), .createText(let node, let id), .setText(let node, let id),
            .setClass(let node, let id), .unlisten(let node, let id):
            return fits(node.rawValue) && fits(id.rawValue)
        case .setProp(let node, let key, let value), .setStyle(let node, let key, let value):
            return fits(node.rawValue) && fits(key.rawValue) && fits(value)
        case .insert(let parent, let child, let before):
            return fits(parent.rawValue) && fits(child.rawValue) && fits(before.rawValue)
        case .remove(let node):
            return fits(node.rawValue)
        case .listen(let node, let event, let handler):
            return fits(node.rawValue) && fits(event.rawValue) && fits(handler.rawValue)
        case .call(let node, let method, let args):
            return fits(node.rawValue) && fits(method.rawValue) && args.allSatisfy(fits)
        case .setInputValue(let node, let value, let seq):
            return fits(node.rawValue) && fits(value.rawValue) && fits(seq)
        case .animate(let scope, let duration, let bounce):
            return fits(scope.rawValue) && fits(duration) && fits(bounce)
        case .leave(let node):
            return fits(node.rawValue)
        case .refuseDrops(let refusals):
            return fits(UInt64(refusals.count))
                && refusals.allSatisfy {
                    fits($0.node.rawValue) && fits($0.reason?.rawValue ?? 0)
                }
        }
    }
}

extension ByteWriter {
    mutating func op(_ op: PatchOp) {
        switch op {
        case .defineString(let id, let value):
            byte(Opcode.defineString.rawValue)
            varint(id.rawValue)
            string(value)
        case .create(let node, let kind):
            byte(Opcode.create.rawValue)
            varint(node.rawValue)
            varint(kind.rawValue)
        case .createText(let node, let text):
            byte(Opcode.createText.rawValue)
            varint(node.rawValue)
            varint(text.rawValue)
        case .setText(let node, let text):
            byte(Opcode.setText.rawValue)
            varint(node.rawValue)
            varint(text.rawValue)
        case .setProp(let node, let key, let value):
            byte(Opcode.setProp.rawValue)
            varint(node.rawValue)
            varint(key.rawValue)
            self.value(value)
        case .setStyle(let node, let key, let value):
            byte(Opcode.setStyle.rawValue)
            varint(node.rawValue)
            varint(key.rawValue)
            self.value(value)
        case .setClass(let node, let classes):
            byte(Opcode.setClass.rawValue)
            varint(node.rawValue)
            varint(classes.rawValue)
        case .insert(let parent, let child, let before):
            byte(Opcode.insert.rawValue)
            varint(parent.rawValue)
            varint(child.rawValue)
            varint(before.rawValue)
        case .remove(let node):
            byte(Opcode.remove.rawValue)
            varint(node.rawValue)
        case .listen(let node, let event, let handler):
            byte(Opcode.listen.rawValue)
            varint(node.rawValue)
            varint(event.rawValue)
            varint(handler.rawValue)
        case .unlisten(let node, let event):
            byte(Opcode.unlisten.rawValue)
            varint(node.rawValue)
            varint(event.rawValue)
        case .call(let node, let method, let args):
            byte(Opcode.call.rawValue)
            varint(node.rawValue)
            varint(method.rawValue)
            varint(UInt64(args.count))
            for arg in args {
                value(arg)
            }
        case .setInputValue(let node, let value, let seq):
            byte(Opcode.setInputValue.rawValue)
            varint(node.rawValue)
            varint(value.rawValue)
            varint(seq)
        case .animate(let scope, let duration, let bounce):
            byte(Opcode.animate.rawValue)
            varint(scope.rawValue)
            value(duration)
            value(bounce)
        case .leave(let node):
            byte(Opcode.leave.rawValue)
            varint(node.rawValue)
        case .refuseDrops(let refusals):
            byte(Opcode.refuseDrops.rawValue)
            varint(UInt64(refusals.count))
            for refusal in refusals {
                varint(refusal.node.rawValue)
                varint(refusal.reason?.rawValue ?? 0)
            }
        }
    }

    mutating func value(_ value: PatchValue) {
        switch value {
        case .null:
            byte(ValueTag.null.rawValue)
        case .bool(let flag):
            byte(flag ? ValueTag.true.rawValue : ValueTag.false.rawValue)
        case .int(let integer):
            byte(ValueTag.int.rawValue)
            signedVarint(integer)
        case .float(let float):
            byte(ValueTag.float.rawValue)
            float64(float)
        case .string(let id):
            byte(ValueTag.string.rawValue)
            varint(id.rawValue)
        case .bytes(let bytes):
            byte(ValueTag.bytes.rawValue)
            varint(UInt64(bytes.count))
            for value in bytes {
                byte(value)
            }
        }
    }
}

extension ByteReader {
    mutating func op() throws(ProtocolError) -> PatchOp {
        let codeOffset = offset
        guard let code = Opcode(rawValue: try byte()) else {
            throw ProtocolError(.unknownOp, at: codeOffset)
        }
        switch code {
        case .defineString:
            return .defineString(StringID(try varint()), try string())
        case .create:
            return .create(NodeID(try varint()), kind: StringID(try varint()))
        case .createText:
            return .createText(NodeID(try varint()), text: StringID(try varint()))
        case .setText:
            return .setText(NodeID(try varint()), text: StringID(try varint()))
        case .setProp:
            return .setProp(NodeID(try varint()), key: StringID(try varint()), value: try value())
        case .setStyle:
            return .setStyle(NodeID(try varint()), key: StringID(try varint()), value: try value())
        case .setClass:
            return .setClass(NodeID(try varint()), classes: StringID(try varint()))
        case .insert:
            return .insert(
                parent: NodeID(try varint()), child: NodeID(try varint()),
                before: NodeID(try varint()))
        case .remove:
            return .remove(NodeID(try varint()))
        case .listen:
            return .listen(
                NodeID(try varint()), event: StringID(try varint()),
                handler: HandlerID(try varint()))
        case .unlisten:
            return .unlisten(NodeID(try varint()), event: StringID(try varint()))
        case .call:
            let node = NodeID(try varint())
            let method = StringID(try varint())
            let count = try varint()
            var args: [PatchValue] = []
            // Every value takes at least one byte, so the payload bounds an honest count.
            args.reserveCapacity(Int(min(count, UInt64(remaining))))
            for _ in 0..<count {
                args.append(try value())
            }
            return .call(node, method: method, args: args)
        case .setInputValue:
            return .setInputValue(
                NodeID(try varint()), value: StringID(try varint()), seq: try varint())
        case .animate:
            return .animate(scope: NodeID(try varint()), duration: try value(), bounce: try value())
        case .leave:
            return .leave(NodeID(try varint()))
        case .refuseDrops:
            let count = try varint()
            var refusals: [DropRefusal] = []
            // Every refusal takes at least two bytes, so the payload bounds an honest count.
            refusals.reserveCapacity(Int(min(count, UInt64(remaining))))
            for _ in 0..<count {
                let node = NodeID(try varint())
                let reason = try varint()
                refusals.append(
                    DropRefusal(node: node, reason: reason == 0 ? nil : StringID(reason)))
            }
            return .refuseDrops(refusals)
        }
    }

    mutating func value() throws(ProtocolError) -> PatchValue {
        let tagOffset = offset
        guard let tag = ValueTag(rawValue: try byte()) else {
            throw ProtocolError(.unknownValueTag, at: tagOffset)
        }
        switch tag {
        case .null: return .null
        case .false: return .bool(false)
        case .true: return .bool(true)
        case .int: return .int(try signedVarint())
        case .float: return .float(try float64())
        case .string: return .string(StringID(try varint()))
        case .bytes: return .bytes(try rawBytes())
        }
    }
}
