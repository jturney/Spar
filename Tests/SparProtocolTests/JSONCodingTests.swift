import Testing

@testable import SparProtocol

@Suite struct JSONCodingTests {
    enum Route: Hashable, Codable {
        case home
        case record(Int)
        case search(query: String, page: Int?)
    }

    struct Screen: Hashable, Codable {
        var title: String
        var scale: Double
        var visible: Bool
        var tags: [String]
        var parent: Int?
        var nested: [[UInt8]]
    }

    @Test func valuesRoundTrip() throws {
        let routes: [Route] = [.home, .record(42), .search(query: "naïve \"quote\"\n", page: nil)]
        let text = try JSONCoding.encode(routes)
        #expect(try JSONCoding.decode([Route].self, from: text) == routes)

        let screen = Screen(
            title: "Plan 😀", scale: 0.1, visible: true, tags: ["a", "b"], parent: nil,
            nested: [[1, 2], []])
        #expect(try JSONCoding.decode(Screen.self, from: try JSONCoding.encode(screen)) == screen)
    }

    @Test func outputIsDeterministicAndCompact() throws {
        #expect(try JSONCoding.encode(Route.record(42)) == #"{"record":{"_0":42}}"#)
        let screen = Screen(title: "t", scale: 1.5, visible: false, tags: [], parent: 3, nested: [])
        #expect(
            try JSONCoding.encode(screen)
                == #"{"nested":[],"parent":3,"scale":1.5,"tags":[],"title":"t","visible":false}"#)
        #expect(try JSONCoding.encode("\u{01}\t") == #""\u0001\t""#)
    }

    @Test func integersBeyondTwoToTheFiftyThreeAreRefused() {
        #expect(throws: EncodingError.self) { try JSONCoding.encode(Int64(1) << 60) }
        #expect(throws: EncodingError.self) { try JSONCoding.encode(Double.nan) }
        #expect(throws: DecodingError.self) { try JSONCoding.decode(UInt8.self, from: "300") }
        #expect(throws: DecodingError.self) { try JSONCoding.decode(Int.self, from: "1.5") }
    }

    @Test func malformedOrMismatchedTextIsAnError() {
        #expect(throws: DecodingError.self) { try JSONCoding.decode([Route].self, from: "[{") }
        #expect(throws: DecodingError.self) {
            try JSONCoding.decode([Route].self, from: #"[{"nope":{}}]"#)
        }
        #expect(throws: DecodingError.self) {
            try JSONCoding.decode(Screen.self, from: #"{"title":1}"#)
        }
        do {
            _ = try JSONCoding.decode(Screen.self, from: #"{"title":"t","scale":"x"}"#)
        } catch let DecodingError.typeMismatch(_, context) {
            #expect(context.codingPath.map(\.stringValue) == ["scale"], "errors name the key")
        } catch {
            Issue.record("unexpected \(error)")
        }
    }
}
