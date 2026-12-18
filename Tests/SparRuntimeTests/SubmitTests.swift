import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Suite struct SubmitTests {
    private func field(_ host: HeadlessHost, _ type: String? = nil) throws -> HeadlessNode {
        let matches = host.findAll {
            $0.kind == "input" && (type == nil || $0.attributes["type"]?.description == type)
        }
        return try #require(matches.first)
    }

    private func submit(_ host: HeadlessHost, _ node: HeadlessNode, _ text: String) throws {
        try host.send(EventPayload(kind: "spar-submit", value: text), to: node)
    }

    private struct Form: View {
        @State private var text = ""
        @State private var secret = ""
        @State private var notes = ""
        @State private var submitted: [String] = []

        var body: some View {
            VStack {
                TextField("Name", text: $text)
                SecureField("Passcode", text: $secret)
                TextEditor("Notes", text: $notes)
                Text("submitted \(submitted.joined(separator: ","))")
            }
            .onSubmit { submitted.append(text.isEmpty ? secret : text) }
        }
    }

    @Test func aTextFieldInsideTheModifiedViewListensForSubmit() throws {
        let host = HeadlessHost()
        try host.mount(Form())
        #expect(try field(host, "text").listeners["spar-submit"] != nil)
        #expect(try field(host, "password").listeners["spar-submit"] != nil)
    }

    @Test func aTextEditorNeverListensForSubmit() throws {
        let host = HeadlessHost()
        try host.mount(Form())
        let editor = try #require(host.find(kind: "textarea"))
        #expect(editor.listeners["spar-submit"] == nil)
    }

    @Test func submittingRunsTheActionAfterTheTypedTextIsInTheBinding() throws {
        let host = HeadlessHost()
        try host.mount(Form())
        let input = try field(host, "text")
        try host.deliverTogether {
            try host.type("hello", into: input)
            try submit(host, input, "hello")
        }
        #expect(host.find(text: "submitted hello") != nil)
    }

    @Test func aSecureFieldSubmits() throws {
        let host = HeadlessHost()
        try host.mount(Form())
        let input = try field(host, "password")
        try host.type("s3", into: input)
        try submit(host, input, "")
        #expect(host.find(text: "submitted s3") != nil)
    }

    @Test func withoutAnActionNothingListensForSubmit() throws {
        let host = HeadlessHost()
        try host.mount(TextField("Name", text: .constant("")))
        #expect(try field(host).listeners["spar-submit"] == nil)
    }

    @Test func aFieldOutsideTheModifiedViewDoesNotListen() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                TextField("Inside", text: .constant("")).onSubmit {}
                TextField("Outside", text: .constant(""))
            })
        let inputs = host.findAll { $0.kind == "input" }
        #expect(inputs.count == 2)
        #expect(inputs[0].listeners["spar-submit"] != nil)
        #expect(inputs[1].listeners["spar-submit"] == nil)
    }

    private struct Nested: View {
        @State private var log: [String] = []

        var body: some View {
            VStack {
                TextField("Name", text: .constant(""))
                    .onSubmit { log.append("inner") }
                    .onSubmit { log.append("middle") }
                Text("log \(log.joined(separator: ","))")
            }
            .onSubmit { log.append("outer") }
        }
    }

    @Test func nestedActionsAllRunInnermostFirst() throws {
        let host = HeadlessHost()
        try host.mount(Nested())
        try submit(host, field(host), "")
        #expect(host.find(text: "log inner,middle,outer") != nil)
    }

    private struct Triggers: View {
        @State private var log: [String] = []

        var body: some View {
            VStack {
                TextField("Name", text: .constant(""))
                SearchField(text: .constant(""))
                Text("log \(log.joined(separator: ","))")
            }
            .onSubmit(of: .search) { log.append("search") }
            .onSubmit { log.append("text") }
        }
    }

    @Test func eachTriggerRunsOnlyItsFieldsActions() throws {
        let host = HeadlessHost()
        try host.mount(Triggers())
        let inputs = host.findAll { $0.kind == "input" }
        try submit(host, inputs[0], "")
        #expect(host.find(text: "log text") != nil)
        try submit(host, inputs[1], "")
        #expect(host.find(text: "log text,search") != nil)
    }

    @Test func aSearchFieldsOwnOnSubmitRunsBeforeTheEnvironments() throws {
        var log: [String] = []
        let host = HeadlessHost()
        try host.mount(
            SearchField(text: .constant(""), onSubmit: { _ in log.append("own") })
                .onSubmit(of: .search) { log.append("environment") })
        try submit(host, try field(host), "")
        #expect(log == ["own", "environment"])
    }

    @Test func aSetOfTriggersRunsForEach() throws {
        var count = 0
        let host = HeadlessHost()
        try host.mount(
            VStack {
                TextField("Name", text: .constant(""))
                SearchField(text: .constant(""))
            }.onSubmit(of: [.text, .search]) { count += 1 })
        let inputs = host.findAll { $0.kind == "input" }
        try submit(host, inputs[0], "")
        try submit(host, inputs[1], "")
        #expect(count == 2)
    }

    @Test func aModifierRemovedAfterwardsStopsTheListening() throws {
        struct Toggling: View {
            @State private var on = true
            var body: some View {
                VStack {
                    TextField("Name", text: .constant("")).onSubmit(of: on ? .text : .search) {}
                    Button("Flip") { on.toggle() }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Toggling())
        #expect(try field(host).listeners["spar-submit"] != nil)
        try host.click(host.find(text: "Flip"))
        #expect(try field(host).listeners["spar-submit"] == nil)
    }

    private struct Searching: View {
        @State private var query = ""
        @State private var opened: [String] = []
        let outer: Bool

        var body: some View {
            let list = VStack {
                SearchField("Find", text: $query, debounce: .milliseconds(250)) { text in
                    opened.append("own:\(text)")
                }
                ForEach(["alpha", "beta", "gamma"].filter { $0.contains(query) }, id: \.self) {
                    Text("result \($0)")
                }
                Text("opened \(opened.joined(separator: ","))")
            }
            if outer {
                list.onSubmit(of: .search) { opened.append("outer") }
            } else {
                list
            }
        }
    }

    @Test func aSearchFieldsOwnClosureRunsAfterTypingChangedTheResults() throws {
        let host = HeadlessHost()
        try host.mount(Searching(outer: false))
        let input = try field(host)
        try host.deliverTogether {
            try host.type("al", into: input)
            try submit(host, input, "al")
        }
        #expect(host.find(text: "opened own:al") != nil)
    }

    @Test func aSearchFieldsOwnClosureRunsAfterAnEarlierPass() throws {
        let host = HeadlessHost()
        try host.mount(Searching(outer: false))
        try host.type("al", into: field(host))
        try submit(host, try field(host), "al")
        #expect(host.find(text: "opened own:al") != nil)
    }

    @Test func theOwnClosureAndAContainersActionBothRun() throws {
        let host = HeadlessHost()
        try host.mount(Searching(outer: true))
        let input = try field(host)
        try host.deliverTogether {
            try host.type("al", into: input)
            try submit(host, input, "al")
        }
        #expect(host.find(text: "opened own:al,outer") != nil)
    }
}
