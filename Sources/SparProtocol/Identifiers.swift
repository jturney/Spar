/// Identifies a node in the renderer's tree for the whole session.
///
/// Swift assigns node ids, and never reuses one within a session. ``root`` is the mount point the
/// renderer creates before the first frame, and ``null`` means "no node" (for example, the
/// `before` field of an ``PatchOp/insert(parent:child:before:)`` that appends).
public struct NodeID: RawRepresentable, Hashable, Comparable, Sendable {
    /// The id as it is sent on the wire.
    public var rawValue: UInt64

    /// Creates a node id from its wire value.
    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Creates a node id from its wire value.
    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// The id that means "no node", `0`.
    public static let null = NodeID(0)

    /// The root mount point the renderer creates, `1`.
    public static let root = NodeID(1)

    /// Orders ids by their wire value.
    public static func < (lhs: NodeID, rhs: NodeID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Identifies an entry in the session string table.
///
/// String ids start at `1` and are assigned in order; `0` is reserved and never names a string.
public struct StringID: RawRepresentable, Hashable, Comparable, Sendable {
    /// The id as it is sent on the wire.
    public var rawValue: UInt64

    /// Creates a string id from its wire value.
    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Creates a string id from its wire value.
    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Orders ids by their wire value.
    public static func < (lhs: StringID, rhs: StringID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Identifies the Swift closure that handles a forwarded DOM event.
///
/// The renderer echoes the id back in each event message; it has no meaning on the renderer side.
public struct HandlerID: RawRepresentable, Hashable, Comparable, Sendable {
    /// The id as it is sent on the wire.
    public var rawValue: UInt64

    /// Creates a handler id from its wire value.
    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Creates a handler id from its wire value.
    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Orders ids by their wire value.
    public static func < (lhs: HandlerID, rhs: HandlerID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
