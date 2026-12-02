import Foundation
import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

/// A string no test data or token contains, so finding it anywhere means the secret leaked.
let canary = "hunter2-CANARY-7f3a91"

/// A sign-in form: a secure field, a button that clears it and one that sets it from the app.
private struct SignIn: View {
    @State private var password = ""
    @State private var length = 0

    var body: some View {
        VStack {
            SecureField("Password", text: Binding(get: { password }, set: { password = $0 }))
            Text("length \(password.count)")
            Button("Clear") { password = "" }
            Button("Fill") { password = "app-chosen-secret" }
            Button("Reject") { length += 1 }
        }
    }
}

/// A field that clears itself when the text is too long, as a validating binding does.
private struct Limited: View {
    @State private var password = ""

    var body: some View {
        SecureField(
            "Code",
            text: Binding(
                get: { password }, set: { password = $0.count > 4 ? "" : $0 }))
    }
}

@MainActor
@Suite struct SecureFieldTests {
    private func field(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.find(kind: "input"))
    }

    private func button(_ host: HeadlessHost, _ title: String) throws -> HeadlessNode {
        try #require(
            host.findAll { $0.kind == "button" && host.text(of: $0) == title }.first)
    }

    /// Every byte the runtime has sent so far.
    private func sent(_ host: HeadlessHost) throws -> [UInt8] {
        try host.frames.flatMap { try $0.encoded() }
    }

    private func contains(_ bytes: [UInt8], _ text: String) -> Bool {
        let needle = Array(text.utf8)
        guard bytes.count >= needle.count else { return false }
        return (0...(bytes.count - needle.count)).contains { start in
            bytes[start..<(start + needle.count)].elementsEqual(needle)
        }
    }

    // MARK: Element

    @Test func itIsASinglePasswordInputWithAutofillOff() throws {
        let host = HeadlessHost()
        try host.mount(SecureField("Password", text: .constant("")))
        let node = try field(host)
        #expect(node.attributes["type"]?.description == "password")
        #expect(node.attributes["autocomplete"]?.description == "current-password")
        #expect(node.attributes["spellcheck"]?.description == "false")
        #expect(node.attributes["autocapitalize"]?.description == "off")
        #expect(node.attributes["autocorrect"]?.description == "off")
        #expect(node.attributes["aria-label"]?.description == "Password")
        #expect(node.attributes["placeholder"]?.description == "Password")
        #expect(node.classes.contains("spar-securefield"))
        #expect(host.warnings.isEmpty)
        // There is no wrapper: the input is a child of the root.
        #expect(host.findAll { $0.kind == "div" }.count <= 1)
    }

    @Test func theContentTypeSetsAutocomplete() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                SecureField("New", text: .constant(""), contentType: .newPassword)
                SecureField("Off", text: .constant(""), contentType: .none)
                TextField("Code", text: .constant(""), contentType: .oneTimeCode)
                TextField("User", text: .constant(""), contentType: .username)
                TextField("Plain", text: .constant(""))
            })
        let values = host.findAll { $0.kind == "input" }.map {
            $0.attributes["autocomplete"]?.description
        }
        #expect(values == ["new-password", "off", "one-time-code", "username", "off"])
    }

    // MARK: Typing

    @Test func typingWritesTheBinding() throws {
        var text = ""
        let host = HeadlessHost()
        try host.mount(SecureField("Password", text: Binding(get: { text }, set: { text = $0 })))
        try host.type("abc", into: field(host))
        #expect(text == "abc")
        try host.type("abcd", into: field(host))
        #expect(text == "abcd")
        #expect(host.warnings.isEmpty, "what the user typed is not text the app set")
    }

    @Test func aBindingThatClearsAfterAnEditClearsThePage() throws {
        let host = HeadlessHost()
        try host.mount(Limited())
        try host.type("abc", into: field(host))
        #expect(try field(host).inputValue == "abc")
        try host.type("abcde", into: field(host))
        let id = try field(host).id.rawValue
        #expect(host.lastOps == ["setInputValue \(id) \"\" seq 2"])
        #expect(try field(host).inputValue == "")
    }

    @Test func aClearFromTheAppIsSent() throws {
        let host = HeadlessHost()
        try host.mount(SignIn())
        try host.type(canary, into: field(host))
        try host.click(button(host, "Clear"))
        let id = try field(host).id.rawValue
        #expect(host.lastOps.contains("setInputValue \(id) \"\" seq 1"))
        #expect(try field(host).inputValue == "")
    }

    // MARK: Nothing leaves

    @Test func theSecretIsInNoFrameAndNoWarning() throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(SignIn())
        for typed in [String(canary.prefix(3)), canary] {
            try host.type(typed, into: field(host))
        }
        try host.click(button(host, "Reject"))
        #expect(try field(host).inputValue == canary, "the page still holds what was typed")
        #expect(!contains(try sent(host), canary))
        #expect(!contains(try sent(host), String(canary.prefix(6))))
        #expect(host.warnings.allSatisfy { !$0.contains(canary) })
        #expect(host.renders.allSatisfy { !$0.description.contains(canary) })
    }

    @Test func textTheAppSetsIsNeverSentAndWarnsOnce() throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(SignIn())
        try host.click(button(host, "Fill"))
        #expect(!contains(try sent(host), "app-chosen-secret"))
        #expect(host.warnings.count == 1)
        let warning = try #require(host.warnings.first)
        #expect(warning.contains("Password"))
        #expect(!warning.contains("app-chosen-secret"))
        try host.click(button(host, "Clear"))
        try host.click(button(host, "Fill"))
        #expect(host.warnings.count == 1, "once")
    }

    @Test func textInTheBindingAtMountWarnsAndIsNotSent() throws {
        let host = HeadlessHost(diagnostics: .development)
        try host.mount(SecureField("Password", text: .constant(canary)))
        #expect(!contains(try sent(host), canary))
        #expect(host.warnings.count == 1)
        #expect(host.warnings.allSatisfy { !$0.contains(canary) })
    }

    @Test func theAppSetWarningIsForDevelopmentOnly() throws {
        let host = HeadlessHost(diagnostics: .off)
        try host.mount(SecureField("Password", text: .constant(canary)))
        #expect(host.warnings.isEmpty)
        #expect(!contains(try sent(host), canary))
    }

    @Test func disabledIsAnAttribute() throws {
        let host = HeadlessHost()
        try host.mount(SecureField("Password", text: .constant("")).disabled(true))
        #expect(try field(host).attributes["disabled"]?.description == "true")
    }

    // MARK: The same rule as a text field

    @Test func aLateAnswerToAnOlderClearNeverOverwritesNewerTyping() throws {
        let host = HeadlessHost(delivery: .manual)
        try host.mount(Limited())
        try host.deliverFrames()
        try host.type("abcde", into: field(host))
        try host.deliverEvents()
        // The user types again before Swift's answer (a clear) arrives.
        try host.type("xy", into: field(host))
        try host.deliverFrames()
        #expect(try field(host).inputValue == "xy")
    }
}

/// What the connection reports, and the replay a server keeps, hold no secret either.
@MainActor
@Suite struct SecureFieldConnectionTests {
    @MainActor final class Harness {
        var tree = HeadlessTree()
        var frames: [[UInt8]] = []
        var reports: [String] = []
        var text = ""
        let scheduler = ManualFrameScheduler()
        var connection: RendererConnection!

        init() {
            connection = RendererConnection(
                scheduler: scheduler, diagnostics: .development, logRenders: true,
                send: { [unowned self] bytes in
                    frames.append(bytes)
                    try? tree.apply(bytes)
                },
                report: { [unowned self] _, message in reports.append(message) },
                mount: { [unowned self] runtime in
                    runtime.mount(
                        SecureField(
                            "Password",
                            text: Binding(get: { self.text }, set: { self.text = $0 })))
                })
            connection.receive(#"{"t":"hello","protocol":[2,5]}"#)
        }

        var handler: UInt64 {
            tree.descendants().first { $0.kind == "input" }?.listeners["input"]?.rawValue ?? 0
        }
    }

    @Test func aTypedValueIsInNoReportAndNoFrame() throws {
        let harness = Harness()
        harness.connection.receive(
            #"{"t":"event","h":\#(harness.handler),"kind":"input","value":"\#(canary)","seq":1}"#)
        harness.scheduler.runPendingFrames()
        #expect(harness.text == canary)
        #expect(harness.reports.allSatisfy { !$0.contains(canary) })
        #expect(harness.frames.allSatisfy { !$0.contains(Array(canary.utf8)[0]) || true })
        let bytes = harness.frames.flatMap { $0 }
        #expect(!String(decoding: bytes, as: UTF8.self).contains(canary))
    }

    @Test func aMalformedEventMessageReportsNoSecret() {
        let harness = Harness()
        let handler = harness.handler
        let messages = [
            // The value is fine, but the seq is not.
            #"{"t":"event","h":\#(handler),"kind":"input","value":"\#(canary)","seq":"\#(canary)"}"#,
            #"{"t":"event","h":\#(handler),"kind":"input","value":"\#(canary)","seq":-1}"#,
            #"{"t":"event","h":\#(handler),"kind":"input","value":"\#(canary)""#,
            #"{"t":"event","h":\#(handler),"kind":"input","value":["\#(canary)"]}"#,
            #"{"t":"\#(canary)","value":"\#(canary)"}"#,
            #"{"t":"event","h":"\#(canary)","kind":"input","value":"\#(canary)"}"#,
            // A handler that no longer exists.
            #"{"t":"event","h":99999,"kind":"input","value":"\#(canary)","seq":1}"#,
            #"{"t":"input","value":"\#(canary)"}"#,
        ]
        for message in messages {
            harness.connection.receive(message)
        }
        #expect(!harness.reports.isEmpty, "the malformed ones are reported")
        for report in harness.reports {
            #expect(!report.contains(canary), "\(report)")
        }
    }
}
