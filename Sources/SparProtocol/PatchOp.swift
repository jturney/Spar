/// One operation in a patch batch, exactly as it appears on the wire.
///
/// Strings are referenced by ``StringID``; ``StringTable`` maps them to text, and
/// ``PatchBatchBuilder`` assigns them for you. Decoding checks only that the bytes are well
/// formed. It does not check that ids refer to strings or nodes that exist.
public enum PatchOp: Hashable, Sendable {
    /// Adds a string to the session string table. Code `0x01`.
    case defineString(StringID, String)
    /// Creates an element of the given kind; a namespaced kind (`charts/line`) goes to a plugin
    /// renderer. Code `0x02`.
    case create(NodeID, kind: StringID)
    /// Creates a text node. Code `0x03`.
    case createText(NodeID, text: StringID)
    /// Replaces a text node's content. Code `0x04`.
    case setText(NodeID, text: StringID)
    /// Sets an attribute, DOM property or ARIA property; ``PatchValue/null`` removes it.
    /// Code `0x05`.
    case setProp(NodeID, key: StringID, value: PatchValue)
    /// Sets one CSS property; ``PatchValue/null`` removes it. Code `0x06`.
    case setStyle(NodeID, key: StringID, value: PatchValue)
    /// Replaces the class list. Code `0x07`.
    case setClass(NodeID, classes: StringID)
    /// Inserts or moves `child` under `parent`, before `before`; ``NodeID/null`` appends.
    /// Code `0x08`.
    case insert(parent: NodeID, child: NodeID, before: NodeID)
    /// Removes and forgets a node and its subtree. Code `0x09`.
    case remove(NodeID)
    /// Forwards a DOM event to Swift with the given handler id. Code `0x0A`.
    case listen(NodeID, event: StringID, handler: HandlerID)
    /// Stops forwarding a DOM event. Code `0x0B`.
    case unlisten(NodeID, event: StringID)
    /// Calls an imperative method such as `focus`, `blur`, `scrollIntoView` or `select`.
    /// Code `0x0C`.
    case call(NodeID, method: StringID, args: [PatchValue])
    /// Sets a text input's value, but only if `seq` is newer than the last user edit the renderer
    /// reported. Code `0x0D`.
    case setInputValue(NodeID, value: StringID, seq: UInt64)
    /// Animates the ops that follow in the frame, within `scope`'s subtree, with a spring of the
    /// given duration in seconds and bounce, until the next `animate` or the end of the frame.
    /// A `scope` of ``NodeID/null`` ends animation; a ``PatchValue/null`` duration and bounce
    /// use the motion tokens. Code `0x0E`.
    case animate(scope: NodeID, duration: PatchValue, bounce: PatchValue)
    /// Starts an element leaving: it plays its exit transition and stays until Swift removes it,
    /// after the renderer reports it ``RendererMessage/left(_:)``. Code `0x0F`.
    case leave(NodeID)
    /// Tells the page which drop destinations refuse the drag in progress, and why, or that one
    /// takes it again. The page ignores it when no drag runs. Code `0x10`, v8.
    case refuseDrops([DropRefusal])
}

/// One drop destination in ``PatchOp/refuseDrops(_:)``.
public struct DropRefusal: Hashable, Sendable {
    /// The destination's element.
    public var node: NodeID
    /// Why it refuses the drag, or `nil` when it takes it again (sid 0 on the wire).
    public var reason: StringID?

    /// Creates a refusal, or with a `nil` reason, its withdrawal.
    public init(node: NodeID, reason: StringID?) {
        self.node = node
        self.reason = reason
    }
}

/// The one-byte codes that open each op on the wire.
enum Opcode: UInt8 {
    case defineString = 0x01
    case create = 0x02
    case createText = 0x03
    case setText = 0x04
    case setProp = 0x05
    case setStyle = 0x06
    case setClass = 0x07
    case insert = 0x08
    case remove = 0x09
    case listen = 0x0A
    case unlisten = 0x0B
    case call = 0x0C
    case setInputValue = 0x0D
    case animate = 0x0E
    case leave = 0x0F
    case refuseDrops = 0x10
}

/// The tag bytes that open each value on the wire.
enum ValueTag: UInt8 {
    case null = 0
    case `false` = 1
    case `true` = 2
    case int = 3
    case float = 4
    case string = 5
    case bytes = 6
}
