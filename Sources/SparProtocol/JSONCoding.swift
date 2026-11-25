// Codable to and from JSON text, without Foundation, so Wasm binaries don't carry it. Used for
// navigation paths in URLs and history.

/// Encodes and decodes `Codable` values as JSON text.
///
/// The output is deterministic: object keys are sorted, and whole numbers within 2^53 print
/// without a fraction, so the same value always gives the same text.
public enum JSONCoding {
    /// Encodes a value as JSON text.
    public static func encode<Value: Encodable>(_ value: Value) throws -> String {
        let box = Box()
        try value.encode(to: TreeEncoder(box: box, codingPath: []))
        return box.resolved.text
    }

    /// Decodes a value from JSON text.
    public static func decode<Value: Decodable>(_ type: Value.Type, from text: String) throws
        -> Value
    {
        let tree: JSONValue
        do {
            tree = try JSONValue(parsing: text)
        } catch {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "not JSON: \(error)"))
        }
        return try Value(from: TreeDecoder(value: tree, codingPath: []))
    }
}

extension JSONValue {
    /// The value as compact JSON text, with object keys sorted.
    public var text: String {
        switch self {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .number(let value):
            if value.rounded() == value, abs(value) <= 9_007_199_254_740_991 {
                return "\(Int64(value))"
            }
            return "\(value)"
        case .string(let value): return quoted(value)
        case .array(let values): return "[" + values.map(\.text).joined(separator: ",") + "]"
        case .object(let members):
            let parts = members.keys.sorted().map { key in
                quoted(key) + ":" + (members[key]?.text ?? "null")
            }
            return "{" + parts.joined(separator: ",") + "}"
        }
    }

    private func quoted(_ string: String) -> String {
        var out = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case let control where control.value < 0x20:
                let hex = String(control.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}

// MARK: Encoding

/// A value being built: a leaf, an object or an array, decided by the first container asked for.
private final class Box {
    var value: JSONValue?
    var members: [String: Box]?
    var elements: [Box]?

    var resolved: JSONValue {
        if let members {
            return .object(members.mapValues(\.resolved))
        }
        if let elements {
            return .array(elements.map(\.resolved))
        }
        return value ?? .object([:])
    }

    func set(_ key: String, _ value: JSONValue) {
        let child = Box()
        child.value = value
        members = (members ?? [:]).merging([key: child]) { $1 }
    }

    func child(_ key: String) -> Box {
        if let existing = members?[key] {
            return existing
        }
        let child = Box()
        members = (members ?? [:]).merging([key: child]) { $1 }
        return child
    }

    func append(_ value: JSONValue) {
        let child = Box()
        child.value = value
        elements = (elements ?? []) + [child]
    }

    func appendChild() -> Box {
        let child = Box()
        elements = (elements ?? []) + [child]
        return child
    }
}

private struct IndexKey: CodingKey {
    let intValue: Int?
    let stringValue: String

    init(_ index: Int) {
        intValue = index
        stringValue = "\(index)"
    }

    init?(stringValue: String) { nil }
    init?(intValue: Int) { self.init(intValue) }
}

private func number(_ value: Double, _ path: [any CodingKey]) throws -> JSONValue {
    guard value.isFinite else {
        throw EncodingError.invalidValue(
            value, .init(codingPath: path, debugDescription: "JSON has no infinity or NaN"))
    }
    return .number(value)
}

private func integer<Value: BinaryInteger>(_ value: Value, _ path: [any CodingKey]) throws
    -> JSONValue
{
    guard let exact = Int64(exactly: value), abs(exact) <= 9_007_199_254_740_991 else {
        throw EncodingError.invalidValue(
            value, .init(codingPath: path, debugDescription: "integers are limited to 2^53 - 1"))
    }
    return .number(Double(exact))
}

private struct TreeEncoder: Encoder {
    let box: Box
    let codingPath: [any CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        if box.members == nil {
            box.members = [:]
        }
        return KeyedEncodingContainer(KeyedContainer(box: box, codingPath: codingPath))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        if box.elements == nil {
            box.elements = []
        }
        return UnkeyedContainer(box: box, codingPath: codingPath)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer {
        SingleContainer(box: box, codingPath: codingPath)
    }

    struct KeyedContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
        let box: Box
        let codingPath: [any CodingKey]

        mutating func encodeNil(forKey key: Key) throws { box.set(key.stringValue, .null) }
        mutating func encode(_ value: Bool, forKey key: Key) throws {
            box.set(key.stringValue, .bool(value))
        }
        mutating func encode(_ value: String, forKey key: Key) throws {
            box.set(key.stringValue, .string(value))
        }
        mutating func encode(_ value: Double, forKey key: Key) throws {
            box.set(key.stringValue, try number(value, codingPath + [key]))
        }
        mutating func encode(_ value: Float, forKey key: Key) throws {
            box.set(key.stringValue, try number(Double(value), codingPath + [key]))
        }
        mutating func encode(_ value: Int, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }
        mutating func encode(_ value: Int8, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }
        mutating func encode(_ value: Int16, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }
        mutating func encode(_ value: Int32, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }
        mutating func encode(_ value: Int64, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }
        mutating func encode(_ value: UInt, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }
        mutating func encode(_ value: UInt8, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }
        mutating func encode(_ value: UInt16, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }
        mutating func encode(_ value: UInt32, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }
        mutating func encode(_ value: UInt64, forKey key: Key) throws {
            box.set(key.stringValue, try integer(value, codingPath + [key]))
        }

        mutating func encode<Value: Encodable>(_ value: Value, forKey key: Key) throws {
            try value.encode(
                to: TreeEncoder(box: box.child(key.stringValue), codingPath: codingPath + [key]))
        }

        mutating func nestedContainer<NestedKey: CodingKey>(
            keyedBy keyType: NestedKey.Type, forKey key: Key
        ) -> KeyedEncodingContainer<NestedKey> {
            TreeEncoder(box: box.child(key.stringValue), codingPath: codingPath + [key])
                .container(keyedBy: keyType)
        }

        mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
            TreeEncoder(box: box.child(key.stringValue), codingPath: codingPath + [key])
                .unkeyedContainer()
        }

        mutating func superEncoder() -> any Encoder {
            TreeEncoder(box: box.child("super"), codingPath: codingPath)
        }

        mutating func superEncoder(forKey key: Key) -> any Encoder {
            TreeEncoder(box: box.child(key.stringValue), codingPath: codingPath + [key])
        }
    }

    struct UnkeyedContainer: UnkeyedEncodingContainer {
        let box: Box
        let codingPath: [any CodingKey]
        var count: Int { box.elements?.count ?? 0 }

        mutating func encodeNil() throws { box.append(.null) }
        mutating func encode(_ value: Bool) throws { box.append(.bool(value)) }
        mutating func encode(_ value: String) throws { box.append(.string(value)) }
        mutating func encode(_ value: Double) throws { box.append(try number(value, codingPath)) }
        mutating func encode(_ value: Float) throws {
            box.append(try number(Double(value), codingPath))
        }
        mutating func encode(_ value: Int) throws { box.append(try integer(value, codingPath)) }
        mutating func encode(_ value: Int8) throws { box.append(try integer(value, codingPath)) }
        mutating func encode(_ value: Int16) throws { box.append(try integer(value, codingPath)) }
        mutating func encode(_ value: Int32) throws { box.append(try integer(value, codingPath)) }
        mutating func encode(_ value: Int64) throws { box.append(try integer(value, codingPath)) }
        mutating func encode(_ value: UInt) throws { box.append(try integer(value, codingPath)) }
        mutating func encode(_ value: UInt8) throws { box.append(try integer(value, codingPath)) }
        mutating func encode(_ value: UInt16) throws { box.append(try integer(value, codingPath)) }
        mutating func encode(_ value: UInt32) throws { box.append(try integer(value, codingPath)) }
        mutating func encode(_ value: UInt64) throws { box.append(try integer(value, codingPath)) }

        mutating func encode<Value: Encodable>(_ value: Value) throws {
            let path = codingPath + [IndexKey(count)]
            try value.encode(to: TreeEncoder(box: box.appendChild(), codingPath: path))
        }

        mutating func nestedContainer<NestedKey: CodingKey>(
            keyedBy keyType: NestedKey.Type
        ) -> KeyedEncodingContainer<NestedKey> {
            let path = codingPath + [IndexKey(count)]
            return TreeEncoder(box: box.appendChild(), codingPath: path).container(keyedBy: keyType)
        }

        mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
            let path = codingPath + [IndexKey(count)]
            return TreeEncoder(box: box.appendChild(), codingPath: path).unkeyedContainer()
        }

        mutating func superEncoder() -> any Encoder {
            TreeEncoder(box: box.appendChild(), codingPath: codingPath + [IndexKey(count)])
        }
    }

    struct SingleContainer: SingleValueEncodingContainer {
        let box: Box
        let codingPath: [any CodingKey]

        mutating func encodeNil() throws { box.value = .null }
        mutating func encode(_ value: Bool) throws { box.value = .bool(value) }
        mutating func encode(_ value: String) throws { box.value = .string(value) }
        mutating func encode(_ value: Double) throws { box.value = try number(value, codingPath) }
        mutating func encode(_ value: Float) throws {
            box.value = try number(Double(value), codingPath)
        }
        mutating func encode(_ value: Int) throws { box.value = try integer(value, codingPath) }
        mutating func encode(_ value: Int8) throws { box.value = try integer(value, codingPath) }
        mutating func encode(_ value: Int16) throws { box.value = try integer(value, codingPath) }
        mutating func encode(_ value: Int32) throws { box.value = try integer(value, codingPath) }
        mutating func encode(_ value: Int64) throws { box.value = try integer(value, codingPath) }
        mutating func encode(_ value: UInt) throws { box.value = try integer(value, codingPath) }
        mutating func encode(_ value: UInt8) throws { box.value = try integer(value, codingPath) }
        mutating func encode(_ value: UInt16) throws { box.value = try integer(value, codingPath) }
        mutating func encode(_ value: UInt32) throws { box.value = try integer(value, codingPath) }
        mutating func encode(_ value: UInt64) throws { box.value = try integer(value, codingPath) }

        mutating func encode<Value: Encodable>(_ value: Value) throws {
            try value.encode(to: TreeEncoder(box: box, codingPath: codingPath))
        }
    }
}

// MARK: Decoding

private func mismatch<Value>(_ type: Value.Type, _ value: JSONValue, _ path: [any CodingKey])
    -> DecodingError
{
    .typeMismatch(type, .init(codingPath: path, debugDescription: "found \(value.text)"))
}

private func boolValue(_ value: JSONValue, _ path: [any CodingKey]) throws -> Bool {
    guard case .bool(let bool) = value else { throw mismatch(Bool.self, value, path) }
    return bool
}

private func stringValue(_ value: JSONValue, _ path: [any CodingKey]) throws -> String {
    guard case .string(let string) = value else { throw mismatch(String.self, value, path) }
    return string
}

private func numberValue(_ value: JSONValue, _ path: [any CodingKey]) throws -> Double {
    guard case .number(let number) = value else { throw mismatch(Double.self, value, path) }
    return number
}

private func integerValue<Value: FixedWidthInteger>(_ value: JSONValue, _ path: [any CodingKey])
    throws -> Value
{
    let number = try numberValue(value, path)
    guard number.rounded() == number, let integer = Value(exactly: number) else {
        throw DecodingError.dataCorrupted(
            .init(codingPath: path, debugDescription: "\(number) isn't a \(Value.self)"))
    }
    return integer
}

private struct TreeDecoder: Decoder {
    let value: JSONValue
    let codingPath: [any CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case .object(let members) = value else {
            throw mismatch([String: JSONValue].self, value, codingPath)
        }
        return KeyedDecodingContainer(KeyedContainer(object: members, codingPath: codingPath))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard case .array(let elements) = value else {
            throw mismatch([JSONValue].self, value, codingPath)
        }
        return UnkeyedContainer(elements: elements, codingPath: codingPath)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        SingleContainer(value: value, codingPath: codingPath)
    }

    struct KeyedContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
        let object: [String: JSONValue]
        let codingPath: [any CodingKey]

        var allKeys: [Key] { object.keys.sorted().compactMap { Key(stringValue: $0) } }

        func contains(_ key: Key) -> Bool { object[key.stringValue] != nil }

        private func value(for key: Key) throws -> JSONValue {
            guard let value = object[key.stringValue] else {
                throw DecodingError.keyNotFound(
                    key, .init(codingPath: codingPath, debugDescription: "no \(key.stringValue)"))
            }
            return value
        }

        func decodeNil(forKey key: Key) throws -> Bool {
            guard let value = object[key.stringValue] else { return true }
            return value == .null
        }
        func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool {
            try boolValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: String.Type, forKey key: Key) throws -> String {
            try stringValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: Double.Type, forKey key: Key) throws -> Double {
            try numberValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: Float.Type, forKey key: Key) throws -> Float {
            Float(try numberValue(try value(for: key), codingPath + [key]))
        }
        func decode(_ type: Int.Type, forKey key: Key) throws -> Int {
            try integerValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 {
            try integerValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 {
            try integerValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 {
            try integerValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 {
            try integerValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt {
            try integerValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 {
            try integerValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 {
            try integerValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 {
            try integerValue(try value(for: key), codingPath + [key])
        }
        func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 {
            try integerValue(try value(for: key), codingPath + [key])
        }

        func decode<Value: Decodable>(_ type: Value.Type, forKey key: Key) throws -> Value {
            try Value(from: TreeDecoder(value: try value(for: key), codingPath: codingPath + [key]))
        }

        func nestedContainer<NestedKey: CodingKey>(
            keyedBy type: NestedKey.Type, forKey key: Key
        ) throws -> KeyedDecodingContainer<NestedKey> {
            try TreeDecoder(value: try value(for: key), codingPath: codingPath + [key]).container(
                keyedBy: type)
        }

        func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
            try TreeDecoder(value: try value(for: key), codingPath: codingPath + [key])
                .unkeyedContainer()
        }

        func superDecoder() throws -> any Decoder {
            TreeDecoder(value: object["super"] ?? .null, codingPath: codingPath)
        }

        func superDecoder(forKey key: Key) throws -> any Decoder {
            TreeDecoder(value: object[key.stringValue] ?? .null, codingPath: codingPath + [key])
        }
    }

    struct UnkeyedContainer: UnkeyedDecodingContainer {
        let elements: [JSONValue]
        let codingPath: [any CodingKey]
        var currentIndex = 0

        init(elements: [JSONValue], codingPath: [any CodingKey]) {
            self.elements = elements
            self.codingPath = codingPath
        }

        var count: Int? { elements.count }
        var isAtEnd: Bool { currentIndex >= elements.count }
        private var path: [any CodingKey] { codingPath + [IndexKey(currentIndex)] }

        private func endError<Value>(_ type: Value.Type) -> DecodingError {
            .valueNotFound(type, .init(codingPath: path, debugDescription: "no more elements"))
        }

        private mutating func next<Value>(_ type: Value.Type) throws -> JSONValue {
            guard !isAtEnd else { throw endError(type) }
            defer { currentIndex += 1 }
            return elements[currentIndex]
        }

        mutating func decodeNil() throws -> Bool {
            guard !isAtEnd else { throw endError(Never.self) }
            if elements[currentIndex] == .null {
                currentIndex += 1
                return true
            }
            return false
        }
        mutating func decode(_ type: Bool.Type) throws -> Bool {
            try boolValue(try next(type), path)
        }
        mutating func decode(_ type: String.Type) throws -> String {
            try stringValue(try next(type), path)
        }
        mutating func decode(_ type: Double.Type) throws -> Double {
            try numberValue(try next(type), path)
        }
        mutating func decode(_ type: Float.Type) throws -> Float {
            Float(try numberValue(try next(type), path))
        }
        mutating func decode(_ type: Int.Type) throws -> Int {
            try integerValue(try next(type), path)
        }
        mutating func decode(_ type: Int8.Type) throws -> Int8 {
            try integerValue(try next(type), path)
        }
        mutating func decode(_ type: Int16.Type) throws -> Int16 {
            try integerValue(try next(type), path)
        }
        mutating func decode(_ type: Int32.Type) throws -> Int32 {
            try integerValue(try next(type), path)
        }
        mutating func decode(_ type: Int64.Type) throws -> Int64 {
            try integerValue(try next(type), path)
        }
        mutating func decode(_ type: UInt.Type) throws -> UInt {
            try integerValue(try next(type), path)
        }
        mutating func decode(_ type: UInt8.Type) throws -> UInt8 {
            try integerValue(try next(type), path)
        }
        mutating func decode(_ type: UInt16.Type) throws -> UInt16 {
            try integerValue(try next(type), path)
        }
        mutating func decode(_ type: UInt32.Type) throws -> UInt32 {
            try integerValue(try next(type), path)
        }
        mutating func decode(_ type: UInt64.Type) throws -> UInt64 {
            try integerValue(try next(type), path)
        }

        mutating func decode<Value: Decodable>(_ type: Value.Type) throws -> Value {
            let path = self.path
            return try Value(from: TreeDecoder(value: try next(type), codingPath: path))
        }

        mutating func nestedContainer<NestedKey: CodingKey>(
            keyedBy type: NestedKey.Type
        ) throws -> KeyedDecodingContainer<NestedKey> {
            let path = self.path
            return try TreeDecoder(value: try next(type), codingPath: path).container(keyedBy: type)
        }

        mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
            let path = self.path
            return try TreeDecoder(value: try next(JSONValue.self), codingPath: path)
                .unkeyedContainer()
        }

        mutating func superDecoder() throws -> any Decoder {
            let path = self.path
            return TreeDecoder(value: try next(JSONValue.self), codingPath: path)
        }
    }

    struct SingleContainer: SingleValueDecodingContainer {
        let value: JSONValue
        let codingPath: [any CodingKey]

        func decodeNil() -> Bool { value == .null }
        func decode(_ type: Bool.Type) throws -> Bool { try boolValue(value, codingPath) }
        func decode(_ type: String.Type) throws -> String { try stringValue(value, codingPath) }
        func decode(_ type: Double.Type) throws -> Double { try numberValue(value, codingPath) }
        func decode(_ type: Float.Type) throws -> Float {
            Float(try numberValue(value, codingPath))
        }
        func decode(_ type: Int.Type) throws -> Int { try integerValue(value, codingPath) }
        func decode(_ type: Int8.Type) throws -> Int8 { try integerValue(value, codingPath) }
        func decode(_ type: Int16.Type) throws -> Int16 { try integerValue(value, codingPath) }
        func decode(_ type: Int32.Type) throws -> Int32 { try integerValue(value, codingPath) }
        func decode(_ type: Int64.Type) throws -> Int64 { try integerValue(value, codingPath) }
        func decode(_ type: UInt.Type) throws -> UInt { try integerValue(value, codingPath) }
        func decode(_ type: UInt8.Type) throws -> UInt8 { try integerValue(value, codingPath) }
        func decode(_ type: UInt16.Type) throws -> UInt16 { try integerValue(value, codingPath) }
        func decode(_ type: UInt32.Type) throws -> UInt32 { try integerValue(value, codingPath) }
        func decode(_ type: UInt64.Type) throws -> UInt64 { try integerValue(value, codingPath) }

        func decode<Value: Decodable>(_ type: Value.Type) throws -> Value {
            try Value(from: TreeDecoder(value: value, codingPath: codingPath))
        }
    }
}
