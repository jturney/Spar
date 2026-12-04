// Which page messages a person's action produced, for the time of a session's last user input
// (docs/server.md, "Limits"). The server's supervisor and its session process each classify the
// messages they see with this one set.

/// Which messages from a page mean the user did something.
///
/// A message counts when it is an event of a kind only a person's action produces, or a menu
/// command chosen in a desktop app. Hovering, focus, size reports, a reconnect and anything the
/// session itself caused don't. The page is the user's own, so a message that claims one of these
/// kinds counts whether or not it names a handler the session knows.
package enum UserInput {
    /// The event kinds that count.
    package static let countedKinds: Set<String> = [
        "click", "dblclick", "contextmenu", "pointerdown",
        "keydown", "input", "beforeinput", "change", "submit", "paste", "cut",
        "wheel",
        "spar-dragstart", "spar-drop",
    ]

    /// Whether an event of this kind counts.
    package static func counts(kind: String) -> Bool {
        countedKinds.contains(kind)
    }

    /// Whether a page message, as the page wrote it, counts, read without parsing it: the
    /// renderer writes an event as `{"t":"event","h":<handler>,"kind":"<kind>",…}`, so the kind
    /// is within the message's first bytes, and a message not written that way doesn't count.
    package static func counts(message text: String) -> Bool {
        let head = Array(text.utf8.prefix(limit))
        if head.starts(with: eventPrefix) {
            guard let start = Self.end(of: kindMarker, in: head),
                let end = head[start...].firstIndex(of: UInt8(ascii: "\""))
            else { return false }
            return counts(kind: String(decoding: head[start..<end], as: UTF8.self))
        }
        return head.starts(with: commandPrefix)
    }

    /// Where the first occurrence of `marker` in `bytes` ends.
    private static func end(of marker: [UInt8], in bytes: [UInt8]) -> Int? {
        guard bytes.count >= marker.count else { return nil }
        for start in 0...(bytes.count - marker.count)
        where bytes[start..<(start + marker.count)].elementsEqual(marker) {
            return start + marker.count
        }
        return nil
    }

    private static let eventPrefix = Array(#"{"t":"event","h":"#.utf8)
    private static let kindMarker = Array(#","kind":""#.utf8)
    private static let commandPrefix = Array(#"{"desktop":{"command":""#.utf8)
    /// How much of a message is read: the handler's number and the kind's name fit in it.
    private static let limit = 96
}
