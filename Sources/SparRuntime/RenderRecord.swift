/// One run of a view's `body` during an update, and why it ran: the start of the graph
/// inspector. Receive these with ``Runtime/init(scheduler:sink:diagnostics:onRender:onWarning:)``.
public struct RenderRecord: Hashable, Sendable, CustomStringConvertible {
    /// The type of the view, or of the custom modifier, whose `body` ran.
    public var view: String
    /// Why it ran. A view can be invalidated more than once before the pass that renders it.
    public var reasons: [RenderReason]

    /// Creates a record.
    public init(view: String, reasons: [RenderReason]) {
        self.view = view
        self.reasons = reasons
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
