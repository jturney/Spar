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

    /// Creates an event payload.
    public init(
        kind: String, value: String? = nil, seq: UInt64? = nil, key: String? = nil,
        mods: [String] = []
    ) {
        self.kind = kind
        self.value = value
        self.seq = seq
        self.key = key
        self.mods = mods
    }
}
