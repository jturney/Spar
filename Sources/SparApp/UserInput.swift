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
        let head = String(decoding: text.utf8.prefix(limit), as: UTF8.self)
        if head.hasPrefix(eventPrefix) {
            guard let marker = head.range(of: #","kind":""#) else { return false }
            let rest = head[marker.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return false }
            return counts(kind: String(rest[..<end]))
        }
        return head.hasPrefix(commandPrefix)
    }

    private static let eventPrefix = #"{"t":"event","h":"#
    private static let commandPrefix = #"{"desktop":{"command":""#
    /// How much of a message is read: the handler's number and the kind's name fit in it.
    private static let limit = 96
}
