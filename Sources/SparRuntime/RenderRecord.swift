/// One run of a view's `body` during an update, and why it ran: the start of the graph
/// inspector. Receive these with ``Runtime/init(scheduler:sink:diagnostics:onRender:onWarning:)``.
public struct RenderRecord: Hashable, Sendable, CustomStringConvertible {
    /// The type of the view, or of the custom modifier, whose `body` ran.
    public var view: String
    /// Why it ran. A view can be invalidated more than once before the pass that renders it.
    public var reasons: [RenderReason]
    /// The update pass it ran in, counting from the first; renders in one pass share it.
    public var pass: Int
    /// The node it ran for, as the graph inspector names it.
    package var node: String?

    /// Creates a record.
    public init(view: String, reasons: [RenderReason], pass: Int = 0) {
        self.view = view
        self.reasons = reasons
        self.pass = pass
    }

    /// For example `Counter: @State count changed`.
    public var description: String {
        "\(view): \(reasons.map(\.description).joined(separator: "; "))"
    }
}

/// Why a view's `body` ran again.
public enum RenderReason: Hashable, Sendable, CustomStringConvertible {
    /// A `@State` property it read changed; the name is the property's, in the view that owns it.
    case state(String)
    /// An environment value it read changed, or an override of it turned on or off.
    case environment(String)
    /// A property of an `@Observable` model it read changed.
    case observable
    /// Its parent re-rendered and gave it a new value; views that are `Equatable` and unchanged
    /// are skipped instead.
    case parent

    /// A short explanation.
    public var description: String {
        switch self {
        case .state(let name): "@State \(name) changed"
        case .environment(let key): "environment \(key) changed"
        case .observable: "an @Observable property it read changed"
        case .parent: "its parent re-rendered"
        }
    }
}

/// A node of the view graph as the graph inspector shows it.
package struct InspectedNode: Hashable, Sendable {
    package enum Kind: String, Hashable, Sendable {
        case view, modifier, element
    }

    /// The node's id, stable while it's mounted.
    package var id: String
    /// Its type's name, without generic arguments.
    package var name: String
    package var kind: Kind
    /// Its element's node id, for an element.
    package var element: UInt64?
    /// How often its body ran in an update since the counts last started.
    package var renders: Int
    /// The pass it last rendered in.
    package var lastPass: Int
    /// Why it last rendered.
    package var reasons: [RenderReason]
    /// The `@State` it reads, as `Owner.property`.
    package var states: [String]
    /// The environment values it reads.
    package var environment: [String]
    package var children: [InspectedNode]
}
