import SparCore

/// A DOM event the renderer forwarded to Swift, as the runtime's handlers receive it.
///
/// The fields follow "Event messages" in `docs/protocol.md`.
public struct EventPayload: Hashable, Sendable {
    /// The DOM event name, such as `click` or `input`.
    public var kind: String
    /// The element's value after an `input` or `change` event.
    public var value: String?
    /// The renderer's count of `input` events for the element.
    public var seq: UInt64?
    /// The key of a `keydown` or `keyup` event.
    public var key: String?
    /// The modifier keys held during a key event.
    public var mods: [String]
    /// The element's content-box size, for a `resize` report.
    public var size: Size?
    /// The horizontal position of a `spar-drop`, in CSS pixels from the target's left edge.
    public var x: Double?
    /// The vertical position of a `spar-drop`, in CSS pixels from the target's top edge.
    public var y: Double?

    /// Creates an event payload.
    public init(
        kind: String, value: String? = nil, seq: UInt64? = nil, key: String? = nil,
        mods: [String] = [], size: Size? = nil, x: Double? = nil, y: Double? = nil
    ) {
        self.kind = kind
        self.value = value
        self.seq = seq
        self.key = key
        self.mods = mods
        self.size = size
        self.x = x
        self.y = y
    }
}
