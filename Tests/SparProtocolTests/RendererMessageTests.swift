import Testing

@testable import SparProtocol

@Suite struct JSONTests {
    @Test func parsesEveryKindOfValue() throws {
        let value = try JSONValue(
            parsing: #" { "a": [1, -2.5e2, 0.125], "b": true, "c": false, "d": null, "e": "x" } "#)
        #expect(
            value
                == .object([
                    "a": .array([.number(1), .number(-250), .number(0.125)]),
                    "b": .bool(true), "c": .bool(false), "d": .null, "e": .string("x"),
                ]))
    }

    @Test func decodesEscapesAndNonASCIIText() throws {
        let value = try JSONValue(parsing: #""q\" b\\ s\/ \b\f\n\r\t é 😀 12,500 é😀""#)
        #expect(value == .string("q\" b\\ s/ \u{08}\u{0C}\n\r\t é 😀 12,500 é😀"))
    }

    @Test(
        arguments: [
            ("", "expected a value, found the end"),
            ("{\"a\":1,}", "expected a member name"),
            ("[1,]", "expected a value"),
            ("01", "unexpected text after the value"),
            ("1.", "expected a digit after the point"),
            ("1e", "expected a digit in the exponent"),
            ("-", "expected a digit"),
            ("1e999", "number out of range"),
            ("\"abc", "unterminated string"),
            ("\"a\u{01}\"", "control character in a string"),
            (#""\x""#, "invalid escape"),
            (#""\u12""#, "expected four hex digits"),
            (#""\ud83d""#, "unpaired surrogate"),
            (#""\ude00""#, "unpaired surrogate"),
            (#"{"a":1,"a":2}"#, "duplicate member a"),
            ("tru", "expected true"),
            ("{} {}", "unexpected text after the value"),
        ] as [(String, String)])
    func rejectsMalformedText(_ text: String, _ message: String) {
        #expect(throws: JSONError.self) { try JSONValue(parsing: text) }
        do {
            _ = try JSONValue(parsing: text)
        } catch {
            #expect(error.message == message)
        }
    }

    @Test func rejectsNestingDeeperThanTheLimit() {
        let deep = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
        #expect(throws: JSONError.self) { try JSONValue(parsing: deep) }
        let shallow = String(repeating: "[", count: 10) + String(repeating: "]", count: 10)
        #expect(throws: Never.self) { try JSONValue(parsing: shallow) }
    }
}

@Suite struct RendererMessageTests {
    // The examples from "Messages (renderer → Swift)" in docs/protocol.md.
    @Test func decodesTheProtocolDocumentsExamples() throws {
        #expect(
            try RendererMessage(
                json: ##"{"t":"hello","protocol":[2,2],"plugins":["charts"],"location":"#/[1]"}"##)
                == .hello(.init(versions: 2...2, plugins: ["charts"], location: "#/[1]")))
        #expect(
            try RendererMessage(json: #"{"t":"hello","protocol":[2,2]}"#)
                == .hello(.init(versions: 2...2)))
        #expect(
            try RendererMessage(
                json:
                    #"{"t":"hello","protocol":[2,2],"instance":"x1","element":"reports/summary"}"#)
                == .hello(
                    .init(versions: 2...2, instance: .init(id: "x1", element: "reports/summary"))))
        #expect(
            try RendererMessage(json: #"{"t":"input","value":"{\"year\":2026}"}"#)
                == .input(#"{"year":2026}"#))
        #expect(try RendererMessage(json: #"{"t":"end"}"#) == .end)
        #expect(
            try RendererMessage(json: #"{"t":"hello","protocol":[2,2],"platform":"other"}"#)
                == .hello(.init(versions: 2...2, platform: .other)))
        #expect(
            try RendererMessage(json: #"{"t":"hello","protocol":[2,2]}"#)
                == .hello(.init(versions: 2...2, platform: .apple)), "no platform is Apple's")
        #expect(throws: MessageError.invalidField("platform")) {
            try RendererMessage(json: #"{"t":"hello","protocol":[2,2],"platform":"amiga"}"#)
        }
        #expect(
            try RendererMessage(json: #"{"t":"left","nodes":[12,40]}"#)
                == .left([NodeID(12), NodeID(40)]))
        #expect(throws: MessageError.invalidField("nodes")) {
            try RendererMessage(json: #"{"t":"left","nodes":[1]}"#)
        }
        #expect(
            try RendererMessage(json: #"{"t":"event","h":42,"kind":"click"}"#)
                == .event(.init(handler: HandlerID(42), kind: "click")))
        #expect(
            try RendererMessage(
                json: #"{"t":"event","h":43,"kind":"input","value":"12,500","seq":7}"#)
                == .event(.init(handler: HandlerID(43), kind: "input", value: "12,500", seq: 7)))
        #expect(
            try RendererMessage(
                json: #"{"t":"event","h":44,"kind":"keydown","key":"Enter","mods":["meta"]}"#)
                == .event(
                    .init(handler: HandlerID(44), kind: "keydown", key: "Enter", mods: ["meta"])))
        #expect(
            try RendererMessage(
                json:
                    #"{"t":"error","code":"unknownOp","offset":312,"detail":"unknown op 0x1F at offset 312"}"#
            )
                == .error(code: "unknownOp", offset: 312, detail: "unknown op 0x1F at offset 312"))
    }

    @Test func decodesThePagesTimeZone() throws {
        let hello = try RendererMessage(
            json: #"{"t":"hello","protocol":[2,8],"timeZone":"Europe/Paris"}"#)
        #expect(hello == .hello(.init(versions: 2...8, timeZone: "Europe/Paris")))
        #expect(
            try RendererMessage(json: #"{"t":"timeZone","timeZone":"Asia/Tokyo"}"#)
                == .timeZone("Asia/Tokyo"))
    }

    @Test func aTimeZoneThatIsMissingOrNotAStringIsNoneAndNotAnError() throws {
        for field in [#""#, #","timeZone":5"#, #","timeZone":null"#, #","timeZone":["UTC"]"#] {
            #expect(
                try RendererMessage(json: #"{"t":"hello","protocol":[2,8]\#(field)}"#)
                    == .hello(.init(versions: 2...8, timeZone: nil)), "hello \(field)")
        }
        for field in [#""#, #","timeZone":5"#, #","timeZone":{"id":"UTC"}"#] {
            #expect(
                try RendererMessage(json: #"{"t":"timeZone"\#(field)}"#) == .timeZone(nil),
                "message \(field)")
        }
    }

    @Test func ignoresFieldsTheProtocolDoesNotDefine() throws {
        #expect(
            try RendererMessage(json: #"{"t":"event","h":1,"kind":"click","extra":{"x":1}}"#)
                == .event(.init(handler: HandlerID(1), kind: "click")))
    }

    @Test(
        arguments: [
            (#"[1]"#, MessageError.notAnObject),
            (#"{"t":"bye"}"#, .unknownType("bye")),
            (#"{"h":1}"#, .missingField("t")),
            (#"{"t":"event","kind":"click"}"#, .missingField("h")),
            (#"{"t":"event","h":0,"kind":"click"}"#, .invalidField("h")),
            (#"{"t":"event","h":1.5,"kind":"click"}"#, .invalidField("h")),
            (#"{"t":"event","h":9007199254740992,"kind":"click"}"#, .invalidField("h")),
            (#"{"t":"event","h":1,"kind":7}"#, .invalidField("kind")),
            (#"{"t":"event","h":1,"kind":"input","seq":-1}"#, .invalidField("seq")),
            (#"{"t":"event","h":1,"kind":"keydown","mods":["meta",1]}"#, .invalidField("mods")),
            (#"{"t":"event","h":1,"kind":"spar-drop","x":"1","y":2}"#, .invalidField("x")),
            (#"{"t":"event","h":1,"kind":"spar-drop","x":1,"y":null}"#, .invalidField("y")),
            (#"{"t":"hello","protocol":[2,1]}"#, .invalidField("protocol")),
            (#"{"t":"hello","protocol":[1]}"#, .invalidField("protocol")),
            (#"{"t":"hello","protocol":[2,2],"instance":"x1"}"#, .missingField("element")),
            (#"{"t":"hello","protocol":[2,2],"element":"a/b"}"#, .missingField("instance")),
            (
                #"{"t":"hello","protocol":[2,2],"instance":1,"element":"a/b"}"#,
                .invalidField("instance")
            ),
            (#"{"t":"input"}"#, .missingField("value")),
            (#"{"t":"input","value":{}}"#, .invalidField("value")),
            (#"{"t":"error","code":"x"}"#, .missingField("offset")),
            (#"{"t":"sizes"}"#, .missingField("sizes")),
            (#"{"t":"sizes","sizes":[3]}"#, .invalidField("sizes")),
            (#"{"t":"sizes","sizes":[{"h":1,"width":10}]}"#, .missingField("height")),
            (#"{"t":"sizes","sizes":[{"h":1,"width":-1,"height":2}]}"#, .invalidField("width")),
            (#"{"t":"sizes","sizes":[{"h":0,"width":1,"height":2}]}"#, .invalidField("h")),
        ] as [(String, MessageError)])
    func rejectsMessagesThatBreakTheProtocol(_ json: String, _ expected: MessageError) {
        #expect(throws: expected) { try RendererMessage(json: json) }
    }

    @Test func decodesADropsPosition() throws {
        let message = try RendererMessage(
            json: #"{"t":"event","h":4,"kind":"spar-drop","x":12.5,"y":-3}"#)
        #expect(
            message
                == .event(
                    RendererMessage.Event(
                        handler: HandlerID(4), kind: "spar-drop", x: 12.5, y: -3)))
        let end = try RendererMessage(
            json: #"{"t":"event","h":5,"kind":"spar-dragend","value":"cancelled"}"#)
        #expect(
            end
                == .event(
                    RendererMessage.Event(
                        handler: HandlerID(5), kind: "spar-dragend", value: "cancelled")))
    }

    @Test func decodesSizeReports() throws {
        let message = try RendererMessage(
            json:
                #"{"t":"sizes","sizes":[{"h":5,"width":320.5,"height":200},{"h":6,"width":0,"height":40}]}"#
        )
        #expect(
            message
                == .sizes([
                    .init(handler: HandlerID(5), width: 320.5, height: 200),
                    .init(handler: HandlerID(6), width: 0, height: 40),
                ]))
    }

    @Test func reportsInvalidJSON() {
        #expect(throws: MessageError.self) { try RendererMessage(json: "{") }
    }
}
