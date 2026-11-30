import SparCore
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

private struct Greeting: Codable {
    var name: String
}

private enum GreetingEvent: Codable, Equatable {
    case waved(String)
}

private struct Card: View {
    let name: String
    let onWave: () -> Void
    @State private var waves = 0

    var body: some View {
        VStack {
            Text("Hello, \(name)")
            Button("Waves: \(waves)") {
                waves += 1
                onWave()
            }
        }
    }
}

private enum Greeter: Extension {
    static let id = "greeter"
    static func register(in registry: inout ExtensionRegistry) {
        registry.addElement("card", input: Greeting.self, event: GreetingEvent.self) {
            input, emit in
            Card(name: input.name, onWave: { emit(.waved(input.name)) })
        }
    }
}

/// An extension's sessions whose instances' frames go to a headless tree each.
@MainActor
private final class Harness {
    var trees: [String: HeadlessTree] = [:]
    var reports: [(RendererConnection.Level, String)] = []
    let scheduler = ManualFrameScheduler()
    var sessions: ExtensionSessions!

    init() {
        sessions = ExtensionSessions(
            Greeter.self, scheduler: scheduler,
            send: { [unowned self] instance, bytes in
                do {
                    try self.trees[instance, default: HeadlessTree()].apply(bytes)
                } catch {
                    Issue.record("\(error)")
                }
            },
            report: { [unowned self] level, message in self.reports.append((level, message)) })
    }

    func hello(_ instance: String, element: String = "greeter/card") {
        sessions.receive(
            #"{"t":"hello","protocol":[2,4],"instance":"\#(instance)","element":"\#(element)"}"#,
            instance: instance)
    }

    /// Sends an input and runs the update it causes, which the graph schedules from a task.
    func input(_ instance: String, name: String) async {
        let json = #"{\"name\":\"\#(name)\"}"#
        await send(#"{"t":"input","value":"\#(json)"}"#, to: instance)
    }

    func send(_ message: String, to instance: String) async {
        sessions.receive(message, instance: instance)
        for _ in 0..<10 where !scheduler.hasPendingFrame {
            await Task.yield()
        }
        scheduler.runPendingFrames()
    }

    func text(_ instance: String) -> String {
        trees[instance].map { $0.textContent(of: .root) } ?? ""
    }

    func click(_ instance: String) throws {
        let tree = try #require(trees[instance])
        let button = try #require(tree.descendants().first { $0.kind == "button" })
        let handler = try #require(button.listeners["click"])
        sessions.receive(
            #"{"t":"event","h":\#(handler.rawValue),"kind":"click"}"#, instance: instance)
        scheduler.runPendingFrames()
    }
}

@MainActor
@Suite struct ExtensionSessionTests {
    @Test func theInfoNamesTheExtensionItsProtocolAndItsElements() {
        let harness = Harness()
        #expect(
            harness.sessions.info
                == .init(id: "greeter", protocolVersions: 4...4, elements: ["card"]))
        #expect(
            harness.sessions.info.json
                == #"{"elements":["card"],"id":"greeter","protocol":[4,4]}"#)
    }

    @Test func anInstanceShowsNothingUntilItsFirstInput() async {
        let harness = Harness()
        harness.hello("x1")
        #expect(harness.text("x1") == "")
        await harness.input("x1", name: "Ada")
        #expect(harness.text("x1") == "Hello, AdaWaves: 0")
        #expect(harness.reports.isEmpty)
    }

    @Test func eventsReachTheAppAsEmitEventCallsOnTheRoot() async throws {
        let harness = Harness()
        harness.hello("x1")
        await harness.input("x1", name: "Ada")
        try harness.click("x1")
        #expect(harness.trees["x1"]?.emittedEvents == [#"{"waved":{"_0":"Ada"}}"#])
        #expect(harness.text("x1") == "Hello, AdaWaves: 1")
    }

    @Test func aNewInputReRendersTheSameInstanceAndKeepsItsState() async throws {
        let harness = Harness()
        harness.hello("x1")
        await harness.input("x1", name: "Ada")
        try harness.click("x1")
        await harness.input("x1", name: "Grace")
        #expect(harness.text("x1") == "Hello, GraceWaves: 1")
        try harness.click("x1")
        #expect(
            harness.trees["x1"]?.emittedEvents == [
                #"{"waved":{"_0":"Ada"}}"#, #"{"waved":{"_0":"Grace"}}"#,
            ])
    }

    @Test func instancesAreIndependent() async throws {
        let harness = Harness()
        harness.hello("x1")
        harness.hello("x2")
        await harness.input("x1", name: "Ada")
        await harness.input("x2", name: "Grace")
        try harness.click("x2")
        #expect(harness.text("x1") == "Hello, AdaWaves: 0")
        #expect(harness.text("x2") == "Hello, GraceWaves: 1")
        #expect(harness.sessions.instanceIDs == ["x1", "x2"])
    }

    @Test func endingAnInstanceFreesItAndLaterMessagesAreIgnored() async {
        let harness = Harness()
        harness.hello("x1")
        await harness.input("x1", name: "Ada")
        harness.sessions.receive(#"{"t":"end"}"#, instance: "x1")
        #expect(harness.sessions.instanceIDs == [])
        await harness.input("x1", name: "Grace")
        #expect(
            harness.reports.map(\.1) == [
                "ignoring a message for instance x1, which hasn't said hello"
            ])
    }

    @Test func anElementTheExtensionDoesntHaveIsAnError() {
        let harness = Harness()
        harness.hello("x1", element: "greeter/map")
        harness.hello("x2", element: "other/card")
        #expect(
            harness.reports.map(\.1) == [
                #"extension "greeter" has no element "greeter/map""#,
                #"extension "greeter" has no element "other/card""#,
            ])
        #expect(harness.sessions.instanceIDs == [])
    }

    @Test func anInputThatDoesntDecodeIsAnErrorAndKeepsTheLastOne() async {
        let harness = Harness()
        harness.hello("x1")
        await harness.input("x1", name: "Ada")
        await harness.send(#"{"t":"input","value":"{\"age\":3}"}"#, to: "x1")
        #expect(harness.text("x1") == "Hello, AdaWaves: 0")
        #expect(harness.reports.map(\.0) == [.error])
        #expect(
            harness.reports.first?.1.hasPrefix("instance x1's input couldn't be decoded") == true)
    }

    @Test func aHelloMustBeAnInstancesAndTheChannelsIDNamesIt() async {
        let harness = Harness()
        harness.sessions.receive(#"{"t":"hello","protocol":[2,4]}"#, instance: "x1")
        #expect(
            harness.reports.map(\.1) == ["the hello for instance x1 isn't an extension instance's"])
        // A desktop host renames each page's instances; the channel's id is the one that counts.
        harness.hello("1-x1")
        harness.sessions.receive(
            #"{"t":"hello","protocol":[2,4],"instance":"x1","element":"greeter/card"}"#,
            instance: "2-x1")
        await harness.input("2-x1", name: "Ada")
        #expect(harness.sessions.instanceIDs == ["1-x1", "2-x1"])
        #expect(harness.text("2-x1") == "Hello, AdaWaves: 0")
    }
}

/// An app's view of a Stamps-like card, with what it heard.
@MainActor
private final class Heard {
    var statuses: [ExtensionStatus] = []
    var events: [GreetingEvent] = []
}

private struct GreeterHost: View {
    let name: String
    let heard: Heard

    var body: some View {
        ExtensionView(
            "greeter/card", input: Greeting(name: name),
            onStatus: { heard.statuses.append($0) },
            onEvent: { (event: GreetingEvent) in heard.events.append(event) })
    }
}

@MainActor
@Suite struct ExtensionViewTests {
    @Test func anExtensionViewIsASlotWithItsElementAndInput() throws {
        let host = HeadlessHost()
        let heard = Heard()
        try host.mount(GreeterHost(name: "Ada", heard: heard))
        let slot = try #require(host.find(kind: "div"))
        #expect(slot.attributes["data-spar-extension"] == .string("greeter/card"))
        #expect(slot.attributes["data-spar-input"] == .string(#"{"name":"Ada"}"#))
        #expect(slot.classes.contains("spar-extension"))
        #expect(slot.classes.contains("spar-fill-h") && slot.classes.contains("spar-fill-v"))

        // A new input changes only the input attribute: the slot, and so the instance, stays.
        try host.update(GreeterHost(name: "Grace", heard: heard))
        #expect(host.lastOps.count == 1)
        #expect(host.lastOps.first?.contains("data-spar-input") == true)
        #expect(host.find(kind: "div")?.id == slot.id)
    }

    @Test func statusesAndEventsReachTheApp() throws {
        let host = HeadlessHost()
        let heard = Heard()
        try host.mount(GreeterHost(name: "Ada", heard: heard))
        let slot = host.find(kind: "div")
        for value in ["loading", "ready", #"failed: extension "greeter" crashed: trap"#] {
            try host.send(EventPayload(kind: "spar-extension-status", value: value), to: slot)
        }
        try host.send(
            EventPayload(kind: "spar-extension-event", value: #"{"waved":{"_0":"Ada"}}"#), to: slot)
        try host.send(EventPayload(kind: "spar-extension-event", value: #"{"nope":1}"#), to: slot)
        #expect(
            heard.statuses == [.loading, .ready, .failed(#"extension "greeter" crashed: trap"#)])
        #expect(heard.events == [.waved("Ada")])
    }
}
