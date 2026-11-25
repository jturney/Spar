import SparCore
import SparProtocol

/// Navigation paths as JSON text, for history and URLs.
@MainActor
struct JSONPathCoding: PathCoding {
    func encode<Value: Encodable>(_ value: Value) -> String? {
        try? JSONCoding.encode(value)
    }

    func decode<Value: Decodable>(_ type: Value.Type, from text: String) -> Value? {
        try? JSONCoding.decode(type, from: text)
    }
}
