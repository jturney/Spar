@testable import SparProtocol

/// The JSON form of decoded fixtures, written by hand so the text is identical on every platform.
///
/// Object keys keep their insertion order: `op` first, then fields in wire order.
indirect enum FixtureJSON {
    case object([(String, FixtureJSON)])
    case array([FixtureJSON])
    case string(String)
    case int(Int64)
    case unsigned(UInt64)
    case bool(Bool)

    func rendered(indent: Int = 0) -> String {
        let pad = String(repeating: "  ", count: indent)
        let inner = String(repeating: "  ", count: indent + 1)
        switch self {
        case .object(let fields) where fields.isEmpty:
            return "{}"
        case .object(let fields):
            // Ops and values stay on one line; only the top level and arrays of objects break.
            if indent >= 2 {
                return "{ "
                    + fields.map { "\(quote($0.0)): \($0.1.rendered(indent: indent))" }
                    .joined(separator: ", ") + " }"
            }
            let lines = fields.map {
                "\(inner)\(quote($0.0)): \($0.1.rendered(indent: indent + 1))"
            }
            return "{\n" + lines.joined(separator: ",\n") + "\n\(pad)}"
        case .array(let items) where items.isEmpty:
            return "[]"
        case .array(let items):
            if indent >= 2 {
                return "[" + items.map { $0.rendered(indent: indent) }.joined(separator: ", ") + "]"
            }
            let lines = items.map { "\(inner)\($0.rendered(indent: indent + 1))" }
            return "[\n" + lines.joined(separator: ",\n") + "\n\(pad)]"
        case .string(let value):
            return quote(value)
        case .int(let value):
            return String(value)
        case .unsigned(let value):
            return String(value)
        case .bool(let value):
            return value ? "true" : "false"
        }
    }

    private func quote(_ string: String) -> String {
        var result = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}

extension FixtureJSON {
    static func id(_ value: UInt64) -> FixtureJSON { .unsigned(value) }

    init(_ value: PatchValue) {
        switch value {
        case .null:
            self = .object([("type", .string("null"))])
        case .bool(let flag):
            self = .object([("type", .string("bool")), ("value", .bool(flag))])
        case .int(let integer):
            self = .object([("type", .string("int")), ("value", .int(integer))])
        case .float(let float):
            let hex = String(float.bitPattern, radix: 16)
            let bits = String(repeating: "0", count: 16 - hex.count) + hex
            self = .object([("type", .string("float")), ("bits", .string(bits))])
        case .string(let id):
            self = .object([("type", .string("string")), ("sid", .id(id.rawValue))])
        case .bytes(let bytes):
            let hex = bytes.map { byte in
                let digits = String(byte, radix: 16)
                return digits.count == 1 ? "0" + digits : digits
            }.joined()
            self = .object([("type", .string("bytes")), ("hex", .string(hex))])
        }
    }

    init(_ op: PatchOp) {
        func object(_ name: String, _ fields: (String, FixtureJSON)...) -> FixtureJSON {
            .object([("op", .string(name))] + fields)
        }
        switch op {
        case .defineString(let id, let value):
            self = object("defineString", ("sid", .id(id.rawValue)), ("value", .string(value)))
        case .create(let node, let kind):
            self = object("create", ("node", .id(node.rawValue)), ("kind", .id(kind.rawValue)))
        case .createText(let node, let text):
            self = object("createText", ("node", .id(node.rawValue)), ("text", .id(text.rawValue)))
        case .setText(let node, let text):
            self = object("setText", ("node", .id(node.rawValue)), ("text", .id(text.rawValue)))
        case .setProp(let node, let key, let value):
            self = object(
                "setProp", ("node", .id(node.rawValue)), ("key", .id(key.rawValue)),
                ("value", FixtureJSON(value)))
        case .setStyle(let node, let key, let value):
            self = object(
                "setStyle", ("node", .id(node.rawValue)), ("key", .id(key.rawValue)),
                ("value", FixtureJSON(value)))
        case .setClass(let node, let classes):
            self = object(
                "setClass", ("node", .id(node.rawValue)), ("classes", .id(classes.rawValue)))
        case .insert(let parent, let child, let before):
            self = object(
                "insert", ("parent", .id(parent.rawValue)), ("child", .id(child.rawValue)),
                ("before", .id(before.rawValue)))
        case .remove(let node):
            self = object("remove", ("node", .id(node.rawValue)))
        case .listen(let node, let event, let handler):
            self = object(
                "listen", ("node", .id(node.rawValue)), ("event", .id(event.rawValue)),
                ("handler", .id(handler.rawValue)))
        case .unlisten(let node, let event):
            self = object("unlisten", ("node", .id(node.rawValue)), ("event", .id(event.rawValue)))
        case .call(let node, let method, let args):
            self = object(
                "call", ("node", .id(node.rawValue)), ("method", .id(method.rawValue)),
                ("args", .array(args.map(FixtureJSON.init))))
        case .setInputValue(let node, let value, let seq):
            self = object(
                "setInputValue", ("node", .id(node.rawValue)), ("value", .id(value.rawValue)),
                ("seq", .unsigned(seq)))
        case .animate(let scope, let duration, let bounce):
            self = object(
                "animate", ("scope", .id(scope.rawValue)), ("duration", FixtureJSON(duration)),
                ("bounce", FixtureJSON(bounce)))
        case .leave(let node):
            self = object("leave", ("node", .id(node.rawValue)))
        case .refuseDrops(let refusals):
            self = object(
                "refuseDrops",
                (
                    "refusals",
                    .array(
                        refusals.map { refusal in
                            .object([
                                ("node", .id(refusal.node.rawValue)),
                                ("reason", .id(refusal.reason?.rawValue ?? 0)),
                            ])
                        })
                ))
        }
    }
}
