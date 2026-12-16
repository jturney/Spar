/// Builds patch frames from plain strings, managing the session string table.
///
/// Each method appends one op, first appending a ``PatchOp/defineString(_:_:)`` for any string
/// the session has not sent yet. Keep one builder for the whole session and call
/// ``takeFrame()`` after each update pass: the string table carries over from frame to frame.
public struct PatchBatchBuilder: Sendable {
    /// A value with its string, if any, not yet interned.
    public enum Value: Hashable, Sendable {
        /// Removes the property or style.
        case null
        /// A boolean.
        case bool(Bool)
        /// An integer within ``WireLimits/integerRange``.
        case int(Int64)
        /// A 64-bit float.
        case float(Double)
        /// A string.
        case string(String)
        /// Raw bytes, for a call.
        case bytes([UInt8])
    }

    /// Every string sent this session.
    public private(set) var strings = StringTable()

    /// The ops appended since the last ``takeFrame()``.
    public private(set) var ops: [PatchOp] = []

    /// Creates a builder for a new session.
    public init() {}

    /// Forgets the ops not yet taken and every string defined, as for a renderer that starts again
    /// with an empty string table: the next ops define the strings they need from the first id.
    package mutating func restart() {
        ops = []
        strings = StringTable()
    }

    /// Returns the ops appended so far as a frame and starts the next one.
    ///
    /// An `animate` that changes nothing before the next one or the frame's end is left out,
    /// as is one that repeats the segment already open.
    public mutating func takeFrame() -> PatchFrame {
        defer { ops = [] }
        var kept: [PatchOp] = []
        kept.reserveCapacity(ops.count)
        var pending: PatchOp?
        var open: PatchOp?
        for op in ops {
            if case .animate = op {
                pending = op
                continue
            }
            if let segment = pending {
                pending = nil
                let closes: Bool
                if case .animate(let scope, _, _) = segment {
                    closes = scope == .null
                } else {
                    closes = false
                }
                if closes ? open != nil : segment != open {
                    kept.append(segment)
                    open = closes ? nil : segment
                }
            }
            kept.append(op)
        }
        return PatchFrame(ops: kept)
    }

    /// Appends ``PatchOp/create(_:kind:)``.
    public mutating func create(_ node: NodeID, kind: String) {
        ops.append(.create(node, kind: intern(kind)))
    }

    /// Appends ``PatchOp/createText(_:text:)``.
    public mutating func createText(_ node: NodeID, text: String) {
        ops.append(.createText(node, text: intern(text)))
    }

    /// Appends ``PatchOp/setText(_:text:)``.
    public mutating func setText(_ node: NodeID, text: String) {
        ops.append(.setText(node, text: intern(text)))
    }

    /// Appends ``PatchOp/setProp(_:key:value:)``.
    public mutating func setProp(_ node: NodeID, key: String, value: Value) {
        let key = intern(key)
        ops.append(.setProp(node, key: key, value: intern(value)))
    }

    /// Appends ``PatchOp/setStyle(_:key:value:)``.
    public mutating func setStyle(_ node: NodeID, key: String, value: Value) {
        let key = intern(key)
        ops.append(.setStyle(node, key: key, value: intern(value)))
    }

    /// Appends ``PatchOp/setClass(_:classes:)``.
    public mutating func setClass(_ node: NodeID, classes: String) {
        ops.append(.setClass(node, classes: intern(classes)))
    }

    /// Appends ``PatchOp/insert(parent:child:before:)``; a `before` of ``NodeID/null`` appends.
    public mutating func insert(_ child: NodeID, into parent: NodeID, before: NodeID = .null) {
        ops.append(.insert(parent: parent, child: child, before: before))
    }

    /// Appends ``PatchOp/remove(_:)``.
    public mutating func remove(_ node: NodeID) {
        ops.append(.remove(node))
    }

    /// Appends ``PatchOp/listen(_:event:handler:)``.
    public mutating func listen(_ node: NodeID, event: String, handler: HandlerID) {
        ops.append(.listen(node, event: intern(event), handler: handler))
    }

    /// Appends ``PatchOp/unlisten(_:event:)``.
    public mutating func unlisten(_ node: NodeID, event: String) {
        ops.append(.unlisten(node, event: intern(event)))
    }

    /// Appends ``PatchOp/call(_:method:args:)``.
    public mutating func call(_ node: NodeID, method: String, args: [Value] = []) {
        let method = intern(method)
        let args = args.map { intern($0) }
        ops.append(.call(node, method: method, args: args))
    }

    /// Appends ``PatchOp/setInputValue(_:value:seq:)``.
    public mutating func setInputValue(_ node: NodeID, value: String, seq: UInt64) {
        ops.append(.setInputValue(node, value: intern(value), seq: seq))
    }

    /// Appends ``PatchOp/animate(scope:duration:bounce:)``; `nil` duration and bounce use the
    /// motion tokens, and a `scope` of ``NodeID/null`` ends animation.
    public mutating func animate(_ scope: NodeID, duration: Double? = nil, bounce: Double? = nil) {
        ops.append(
            .animate(
                scope: scope, duration: duration.map { .float($0) } ?? .null,
                bounce: bounce.map { .float($0) } ?? .null))
    }

    /// Appends ``PatchOp/leave(_:)``.
    public mutating func leave(_ node: NodeID) {
        ops.append(.leave(node))
    }

    /// Appends ``PatchOp/refuseDrops(_:)``: each destination with the reason it refuses the
    /// drag in progress, or `nil` when it takes it again. Nothing is appended for none.
    public mutating func refuseDrops(_ refusals: [(node: NodeID, reason: String?)]) {
        guard !refusals.isEmpty else { return }
        let interned = refusals.map { refusal in
            DropRefusal(node: refusal.node, reason: refusal.reason.map { intern($0) })
        }
        ops.append(.refuseDrops(interned))
    }

    private mutating func intern(_ string: String) -> StringID {
        let (id, inserted) = strings.intern(string)
        if inserted {
            ops.append(.defineString(id, string))
        }
        return id
    }

    private mutating func intern(_ value: Value) -> PatchValue {
        switch value {
        case .null: .null
        case .bool(let flag): .bool(flag)
        case .int(let integer): .int(integer)
        case .float(let float): .float(float)
        case .string(let string): .string(intern(string))
        case .bytes(let bytes): .bytes(bytes)
        }
    }
}
