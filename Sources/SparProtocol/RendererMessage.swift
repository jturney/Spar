/// A message from the renderer to Swift, as "Messages (renderer → Swift)" in `docs/protocol.md`
/// describes.
public enum RendererMessage: Equatable, Sendable {
    /// The renderer is ready.
    case hello(Hello)
    /// A forwarded DOM event.
    case event(Event)
    /// The renderer rejected a frame.
    case error(code: String, offset: UInt64, detail: String)
    /// The new content-box sizes of watched elements, every one that changed in a frame.
    case sizes([SizeReport])
    /// A new input for an extension instance: its JSON text.
    case input(String)
    /// The extension instance's slot left the page; the instance ends.
    case end
    /// Elements whose exit transitions finished, so Swift can remove them.
    case left([NodeID])
    /// The page's time zone changed: the IANA name it now reports, or `nil` when the message's
    /// field isn't a string. The name is the page's text, not yet checked.
    case timeZone(String?)

    /// The fields of a `hello` message.
    public struct Hello: Equatable, Sendable {
        /// The protocol versions the renderer speaks.
        public var versions: ClosedRange<Int>
        /// The plugin namespaces whose renderers the page can load.
        public var plugins: [String]
        /// The page's location fragment (`#/...`), empty where there is none.
        public var location: String
        /// The extension instance this session renders, or `nil` for an app's own session.
        public var instance: Instance?
        /// The platform the page runs on, which decides the keys a shortcut's `.command` means.
        public var platform: RendererPlatform
        /// The IANA name of the page's time zone, as the page wrote it and not yet checked, or
        /// `nil` when the page sent none, or sent something that isn't a string.
        public var timeZone: String?

        /// Creates the fields of a `hello` message.
        public init(
            versions: ClosedRange<Int>, plugins: [String] = [], location: String = "",
            instance: Instance? = nil, platform: RendererPlatform = .apple,
            timeZone: String? = nil
        ) {
            self.versions = versions
            self.plugins = plugins
            self.location = location
            self.instance = instance
            self.platform = platform
            self.timeZone = timeZone
        }
    }

    /// The extension instance a session renders, from `hello`'s `instance` and `element`.
    public struct Instance: Equatable, Sendable {
        /// The instance's id, unique on its page.
        public var id: String
        /// The element it shows, `<extension id>/<element>`.
        public var element: String

        /// Creates an instance description.
        public init(id: String, element: String) {
            self.id = id
            self.element = element
        }
    }

    /// One element's size in a `sizes` message.
    public struct SizeReport: Equatable, Sendable {
        /// The handler id from the element's `listen resize`.
        public var handler: HandlerID
        /// The width of the element's content box, in CSS pixels.
        public var width: Double
        /// The height of the element's content box, in CSS pixels.
        public var height: Double

        /// Creates a size report.
        public init(handler: HandlerID, width: Double, height: Double) {
            self.handler = handler
            self.width = width
            self.height = height
        }
    }

    /// The fields of an `event` message.
    public struct Event: Equatable, Sendable {
        /// The handler id from `listen`.
        public var handler: HandlerID
        /// The DOM event name.
        public var kind: String
        /// The element's value, for `input` and `change`.
        public var value: String?
        /// The renderer's count of `input` events for the element.
        public var seq: UInt64?
        /// The DOM `key`, for `keydown` and `keyup`.
        public var key: String?
        /// The held modifiers, for `keydown` and `keyup`.
        public var mods: [String]
        /// The horizontal position of a `spar-drop`, in CSS pixels from the target's left edge.
        public var x: Double?
        /// The vertical position of a `spar-drop`, in CSS pixels from the target's top edge.
        public var y: Double?

        /// Creates the fields of an event message.
        public init(
            handler: HandlerID, kind: String, value: String? = nil, seq: UInt64? = nil,
            key: String? = nil, mods: [String] = [], x: Double? = nil, y: Double? = nil
        ) {
            self.handler = handler
            self.kind = kind
            self.value = value
            self.seq = seq
            self.key = key
            self.mods = mods
            self.x = x
            self.y = y
        }
    }

    /// Decodes a message from its UTF-8 JSON text.
    ///
    /// Fields the protocol doesn't define are ignored, so a newer renderer's additions don't
    /// break an older runtime; a missing or mistyped field that it does define is an error.
    public init(json: String) throws(MessageError) {
        let value: JSONValue
        do {
            value = try JSONValue(parsing: json)
        } catch {
            throw MessageError.invalidJSON(error)
        }
        guard case .object(let fields) = value else { throw .notAnObject }
        let reader = FieldReader(fields: fields)
        switch try reader.string("t") {
        case "hello":
            let versions = try reader.array("protocol").map { value throws(MessageError) in
                Int(try FieldReader.integer(value, field: "protocol", in: 0...255))
            }
            guard versions.count == 2, let low = versions.first, let high = versions.last,
                low <= high
            else { throw .invalidField("protocol") }
            let plugins = try reader.optionalArray("plugins")?.map { value throws(MessageError) in
                guard case .string(let name) = value else { throw .invalidField("plugins") }
                return name
            }
            // An extension's session names both its instance and its element, or neither.
            let instance: Instance?
            switch (try reader.optionalString("instance"), try reader.optionalString("element")) {
            case (nil, nil): instance = nil
            case (let id?, let element?): instance = Instance(id: id, element: element)
            case (nil, _): throw .missingField("instance")
            case (_, nil): throw .missingField("element")
            }
            let platform: RendererPlatform
            switch try reader.optionalString("platform") {
            case nil: platform = .apple
            case let name?:
                guard let known = RendererPlatform(rawValue: name) else {
                    throw .invalidField("platform")
                }
                platform = known
            }
            self = .hello(
                Hello(
                    versions: low...high, plugins: plugins ?? [],
                    location: try reader.optionalString("location") ?? "", instance: instance,
                    platform: platform, timeZone: reader.lenientString("timeZone")))
        case "event":
            let handler = try reader.integer("h", in: 1...Int64(WireLimits.maxUnsigned))
            let mods = try reader.optionalArray("mods")?.map { value throws(MessageError) in
                guard case .string(let name) = value else { throw .invalidField("mods") }
                return name
            }
            self = .event(
                Event(
                    handler: HandlerID(UInt64(handler)), kind: try reader.string("kind"),
                    value: try reader.optionalString("value"),
                    seq: try reader.optionalInteger("seq", in: 0...Int64(WireLimits.maxUnsigned))
                        .map(UInt64.init),
                    key: try reader.optionalString("key"), mods: mods ?? [],
                    x: try reader.optionalFinite("x"), y: try reader.optionalFinite("y")))
        case "error":
            self = .error(
                code: try reader.string("code"),
                offset: UInt64(try reader.integer("offset", in: 0...Int64(WireLimits.maxUnsigned))),
                detail: try reader.optionalString("detail") ?? "")
        case "sizes":
            self = .sizes(
                try reader.array("sizes").map { value throws(MessageError) in
                    guard case .object(let entry) = value else { throw .invalidField("sizes") }
                    let fields = FieldReader(fields: entry)
                    return SizeReport(
                        handler: HandlerID(
                            UInt64(try fields.integer("h", in: 1...Int64(WireLimits.maxUnsigned)))),
                        width: try fields.length("width"), height: try fields.length("height"))
                })
        case "input":
            self = .input(try reader.string("value"))
        case "end":
            self = .end
        case "left":
            self = .left(
                try reader.array("nodes").map { value throws(MessageError) in
                    NodeID(
                        UInt64(
                            try FieldReader.integer(
                                value, field: "nodes", in: 2...Int64(WireLimits.maxUnsigned))))
                })
        case "timeZone":
            self = .timeZone(reader.lenientString("timeZone"))
        case let other:
            throw .unknownType(other)
        }
    }
}

/// Why a message could not be decoded.
public enum MessageError: Error, Equatable, Sendable {
    /// The text isn't valid JSON.
    case invalidJSON(JSONError)
    /// The JSON isn't an object.
    case notAnObject
    /// `t` names no message the protocol defines.
    case unknownType(String)
    /// A field the message needs is missing.
    case missingField(String)
    /// A field has the wrong type or an out-of-range value.
    case invalidField(String)

    /// What went wrong, with none of the message's own text: a message can carry what the user
    /// typed into a secure field, and a report must not repeat it.
    package var redactedDescription: String {
        switch self {
        case .invalidJSON(let error): "not valid JSON, at byte \(error.offset)"
        case .notAnObject: "not a JSON object"
        case .unknownType: "an unknown message type"
        case .missingField(let name): "missing the field \(name)"
        case .invalidField(let name): "an invalid field \(name)"
        }
    }
}

private struct FieldReader {
    let fields: [String: JSONValue]

    func string(_ name: String) throws(MessageError) -> String {
        guard let value = try optionalString(name) else { throw .missingField(name) }
        return value
    }

    func optionalString(_ name: String) throws(MessageError) -> String? {
        switch fields[name] {
        case nil: return nil
        case .string(let value): return value
        default: throw .invalidField(name)
        }
    }

    /// A string, or `nil` when the field is absent or isn't a string: for a field whose wrong
    /// type means "none", not a message to refuse.
    func lenientString(_ name: String) -> String? {
        if case .string(let value)? = fields[name] { return value }
        return nil
    }

    func array(_ name: String) throws(MessageError) -> [JSONValue] {
        guard let value = try optionalArray(name) else { throw .missingField(name) }
        return value
    }

    func optionalArray(_ name: String) throws(MessageError) -> [JSONValue]? {
        switch fields[name] {
        case nil: return nil
        case .array(let values): return values
        default: throw .invalidField(name)
        }
    }

    /// A finite, non-negative number.
    func length(_ name: String) throws(MessageError) -> Double {
        guard case .number(let number)? = fields[name] else {
            throw fields[name] == nil ? .missingField(name) : .invalidField(name)
        }
        guard number.isFinite, number >= 0 else { throw .invalidField(name) }
        return number
    }

    /// A finite number, of any sign, or `nil` when the field is absent.
    func optionalFinite(_ name: String) throws(MessageError) -> Double? {
        guard let value = fields[name] else { return nil }
        guard case .number(let number) = value, number.isFinite else {
            throw .invalidField(name)
        }
        return number
    }

    func integer(_ name: String, in range: ClosedRange<Int64>) throws(MessageError) -> Int64 {
        guard let value = try optionalInteger(name, in: range) else { throw .missingField(name) }
        return value
    }

    func optionalInteger(_ name: String, in range: ClosedRange<Int64>) throws(MessageError)
        -> Int64?
    {
        guard let value = fields[name] else { return nil }
        return try Self.integer(value, field: name, in: range)
    }

    /// A whole number within `range`; JSON numbers are doubles, so this also rejects fractions.
    static func integer(
        _ value: JSONValue, field: String, in range: ClosedRange<Int64>
    ) throws(MessageError) -> Int64 {
        guard case .number(let number) = value, number.rounded() == number,
            number >= Double(range.lowerBound), number <= Double(range.upperBound)
        else { throw .invalidField(field) }
        return Int64(number)
    }
}

/// The platform a page runs on, as `hello` names it: what a keyboard shortcut's `.command`
/// means there.
public enum RendererPlatform: String, Equatable, Sendable {
    /// macOS or iOS, where `.command` is ⌘.
    case apple
    /// Every other platform, Linux and Windows among them, where `.command` is Ctrl.
    case other
}
