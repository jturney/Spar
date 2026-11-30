import Observation
import SparCore
import SparProtocol

/// An extension: an isolated plugin, loaded at run time, that runs its own Spar runtime and
/// renders into a slot an app gives it.
///
/// Its elements take a `Codable` input and send `Codable` events; nothing else crosses between
/// the app and the extension.
///
/// ```swift
/// @main
/// struct Reports: Extension {
///     static let id = "reports"
///     static func register(in registry: inout ExtensionRegistry) {
///         registry.addElement("summary", input: SummaryInput.self, event: SummaryEvent.self) {
///             input, emit in
///             SummaryView(input: input, onOpen: { emit(.open($0)) })
///         }
///     }
/// }
/// ```
///
/// In the browser it builds to a Wasm module of its own, which the page loads the first time
/// one of its slots appears.
@MainActor
public protocol Extension {
    /// The extension's id, the part of its elements' names before the `/`.
    static var id: String { get }
    /// The patch protocol versions the extension speaks. By default, this runtime's.
    static var protocolVersions: ClosedRange<Int> { get }
    /// Adds the extension's elements.
    static func register(in registry: inout ExtensionRegistry)
}

extension Extension {
    /// This runtime's protocol version.
    public static var protocolVersions: ClosedRange<Int> {
        let version = Int(FrameHeader.protocolVersion)
        return version...version
    }
}

/// The elements an extension shows, by name.
public struct ExtensionRegistry {
    /// How to show one element.
    struct Element {
        /// Decodes an input from its JSON text.
        let decode: (String) throws -> Any
        /// Makes an instance's root view from its input box and a function that sends an
        /// event's JSON text.
        let make:
            @MainActor (_ input: InstanceInput, _ emit: @escaping @MainActor (String) -> Void) ->
                any View
    }

    private(set) var elements: [String: Element] = [:]

    /// Creates an empty registry.
    public init() {}

    /// Adds an element.
    ///
    /// - Parameters:
    ///   - name: The element's name, matching `[a-z][a-z0-9-]*`; an app shows it as
    ///     `<extension id>/<name>`.
    ///   - input: The type of the input the app gives each instance.
    ///   - event: The type of the events an instance sends the app.
    ///   - content: Makes the instance's view from its input and a function that sends an
    ///     event. A new input re-renders the same view, so its state survives.
    @MainActor
    public mutating func addElement<Input: Decodable, Event: Encodable, Content: View>(
        _ name: String, input: Input.Type, event: Event.Type,
        content: @escaping @MainActor (Input, ExtensionEmitter<Event>) -> Content
    ) {
        elements[name] = Element(
            decode: { try JSONCoding.decode(Input.self, from: $0) },
            make: { box, emit in
                InstanceRoot<Input, Content>(
                    input: box, content: { content($0, ExtensionEmitter(send: emit)) })
            })
    }

    /// The element names, sorted.
    public var names: [String] { elements.keys.sorted() }
}

/// Sends an extension instance's events to the app.
@MainActor
public struct ExtensionEmitter<Event: Encodable> {
    let send: @MainActor (String) -> Void

    /// Sends an event to the app.
    public func callAsFunction(_ event: Event) {
        do {
            send(try JSONCoding.encode(event))
        } catch {
            print("[Spar] error: an extension's event couldn't be encoded: \(error)")
        }
    }
}

/// An instance's latest input, as JSON text and decoded.
@Observable
@MainActor
final class InstanceInput {
    /// The decoded input, or `nil` before the first one arrives.
    var value: Any?
}

/// An instance's root: nothing until its first input, then the element's view for the latest.
private struct InstanceRoot<Input, Content: View>: View {
    let input: InstanceInput
    let content: @MainActor (Input) -> Content

    var body: some View {
        if let value = input.value as? Input {
            content(value)
        }
    }
}

/// The instances of one extension, each with a runtime of its own, behind one connection to a
/// page or a desktop host.
///
/// Every message names its instance. The first message for an instance is its renderer's
/// `hello`, which names the element to show; `input` gives it a new input, and `end` ends it.
@MainActor
public final class ExtensionSessions {
    /// What the extension is.
    public let info: Info
    private let registry: ExtensionRegistry
    private let send: @MainActor (_ instance: String, _ bytes: [UInt8]) -> Void
    private let report: @MainActor (RendererConnection.Level, String) -> Void
    private let scheduler: any FrameScheduler
    private var instances: [String: Instance] = [:]

    /// What a host tells the page about an extension before it opens any instance.
    public struct Info: Equatable, Sendable {
        /// The extension's id.
        public var id: String
        /// The protocol versions it speaks.
        public var protocolVersions: ClosedRange<Int>
        /// Its element names, sorted.
        public var elements: [String]

        /// Creates an extension's info.
        public init(id: String, protocolVersions: ClosedRange<Int>, elements: [String]) {
            self.id = id
            self.protocolVersions = protocolVersions
            self.elements = elements
        }

        /// The info as JSON text: `{"id":…,"protocol":[low,high],"elements":[…]}`.
        public var json: String {
            JSONValue.object([
                "id": .string(id),
                "protocol": .array([
                    .number(Double(protocolVersions.lowerBound)),
                    .number(Double(protocolVersions.upperBound)),
                ]),
                "elements": .array(elements.map { .string($0) }),
            ]).text
        }
    }

    private struct Instance {
        let connection: RendererConnection
        let input: InstanceInput
        let element: ExtensionRegistry.Element
    }

    /// Creates the sessions for an extension.
    ///
    /// - Parameters:
    ///   - extension: The extension.
    ///   - scheduler: Decides when each instance's update passes run.
    ///   - send: Delivers an encoded frame to an instance's renderer, in order.
    ///   - report: Receives warnings and errors.
    public init(
        _ extension: any Extension.Type,
        scheduler: any FrameScheduler = TaskFrameScheduler(),
        send: @escaping @MainActor (_ instance: String, _ bytes: [UInt8]) -> Void,
        report: @escaping @MainActor (RendererConnection.Level, String) -> Void
    ) {
        var registry = ExtensionRegistry()
        `extension`.register(in: &registry)
        self.registry = registry
        info = Info(
            id: `extension`.id, protocolVersions: `extension`.protocolVersions,
            elements: registry.names)
        self.scheduler = scheduler
        self.send = send
        self.report = report
    }

    /// The instances running now, sorted.
    public var instanceIDs: [String] { instances.keys.sorted() }

    /// Handles one message from an instance's renderer: its UTF-8 JSON text.
    public func receive(_ text: String, instance id: String) {
        let message: RendererMessage
        do {
            message = try RendererMessage(json: text)
        } catch {
            report(
                .warning,
                "ignoring a message for instance \(id) that isn't valid: "
                    + ((error as? MessageError)?.redactedDescription ?? "unreadable"))
            return
        }
        if let instance = instances[id] {
            switch message {
            case .input(let json):
                apply(json, to: instance, id: id)
            case .end:
                // Unmounting first runs the views' disappear actions; then the runtime goes.
                instance.connection.runtime?.mount(EmptyView())
                instances[id] = nil
            case .hello:
                report(.warning, "ignoring a second hello for instance \(id)")
            default:
                instance.connection.receive(message)
            }
            return
        }
        guard case .hello(let hello) = message else {
            report(.warning, "ignoring a message for instance \(id), which hasn't said hello")
            return
        }
        start(id, hello: hello, message: message)
    }

    private func start(_ id: String, hello: RendererMessage.Hello, message: RendererMessage) {
        // The id the messages arrive with names the instance: a desktop host gives each page's
        // instances ids of its own, so the page's id in the hello can differ.
        guard let instance = hello.instance else {
            report(.error, "the hello for instance \(id) isn't an extension instance's")
            return
        }
        let parts = instance.element.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == info.id,
            let element = registry.elements[String(parts[1])]
        else {
            report(.error, "extension \"\(info.id)\" has no element \"\(instance.element)\"")
            return
        }
        let input = InstanceInput()
        let send = self.send
        let connection = RendererConnection(
            scheduler: scheduler, diagnostics: .forThisBuild, logRenders: false,
            focusedValues: nil, mirrorsHistory: false,
            send: { bytes in send(id, bytes) },
            report: report,
            mount: { runtime in
                let root = element.make(input) { [weak runtime] json in runtime?.emitEvent(json) }
                runtime.mount(root)
            })
        instances[id] = Instance(connection: connection, input: input, element: element)
        connection.receive(message)
    }

    private func apply(_ json: String, to instance: Instance, id: String) {
        do {
            instance.input.value = try instance.element.decode(json)
        } catch {
            report(.error, "instance \(id)'s input couldn't be decoded: \(error)")
        }
    }
}

/// Where an ``ExtensionView``'s instance stands.
public enum ExtensionStatus: Equatable, Sendable {
    /// The extension is loading, or the instance hasn't rendered yet.
    case loading
    /// The instance has rendered.
    case ready
    /// The instance can't run, or stopped: the reason names the extension and the problem.
    case failed(String)

    init(reported value: String) {
        switch value {
        case "loading": self = .loading
        case "ready": self = .ready
        default:
            let prefix = "failed: "
            self = .failed(value.hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : value)
        }
    }
}

/// Shows an instance of an extension's element, which runs in the extension, isolated.
///
/// ```swift
/// ExtensionView("stamps/card", input: StampInput(city: city)) { (event: StampEvent) in
///     lastStamp = event
/// }
/// ```
///
/// Each `ExtensionView` is one instance. A new input re-renders that instance and keeps its
/// state; a different element starts a new one, and the instance ends when the view leaves.
/// It fills the space it's offered, which never depends on what the extension shows, so size
/// it with frames.
public struct ExtensionView<Input: Encodable, Event: Decodable>: View {
    private let element: String
    private let input: Input
    private let onEvent: @MainActor (Event) -> Void
    private let onStatus: @MainActor (ExtensionStatus) -> Void

    /// Creates a view of an extension's element.
    ///
    /// - Parameters:
    ///   - element: The element, `<extension id>/<element>`.
    ///   - input: The instance's input.
    ///   - onStatus: Receives each status: loading, ready, or failed with the reason.
    ///   - onEvent: Receives each event the instance sends.
    public init(
        _ element: String, input: Input,
        onStatus: @escaping @MainActor (ExtensionStatus) -> Void = { _ in },
        onEvent: @escaping @MainActor (Event) -> Void = { (_: Event) in }
    ) {
        self.element = element
        self.input = input
        self.onEvent = onEvent
        self.onStatus = onStatus
    }

    /// The slot the page runs the instance in.
    public var body: some View {
        let element = element
        let onEvent = onEvent
        let onStatus = onStatus
        let json: String
        do {
            json = try JSONCoding.encode(input)
        } catch {
            print("[Spar] error: the input for \(element) couldn't be encoded: \(error)")
            json = "null"
        }
        return ExtensionSlot(
            element: element, input: json,
            onStatus: { onStatus(ExtensionStatus(reported: $0)) },
            onEvent: { text in
                do {
                    onEvent(try JSONCoding.decode(Event.self, from: text))
                } catch {
                    print("[Spar] error: an event from \(element) couldn't be decoded: \(error)")
                }
            })
    }
}
