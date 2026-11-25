// Plugin elements: the primitives a plugin module adds, rendered by the plugin's own renderer.

/// A value a plugin element's attribute or DOM property takes.
public enum PluginValue: Hashable, Sendable {
    /// No value; removes the attribute or clears the property.
    case null
    /// A Boolean. As an attribute, `true` sets it empty and `false` removes it.
    case bool(Bool)
    /// An integer.
    case int(Int)
    /// A floating-point number.
    case double(Double)
    /// A string.
    case string(String)
}

/// An event a plugin element's renderer forwarded: its DOM name and, for most, a value.
public struct PluginEvent: Hashable, Sendable {
    /// The DOM event name, such as `select`.
    public var kind: String
    /// The event's value, as the plugin's renderer reports it.
    public var value: String?

    /// Creates a plugin event.
    public init(kind: String, value: String? = nil) {
        self.kind = kind
        self.value = value
    }
}

/// What a plugin element looks like to the page: everything the runtime sends for it.
public struct PluginElementDescription {
    /// Attributes, by name.
    public var attributes: [String: PluginValue] = [:]
    /// DOM properties of the plugin's element, by name, for values attributes can't carry well.
    public var properties: [String: PluginValue] = [:]
    /// What happens on each DOM event the element dispatches, by event name.
    public var actions: [String: @MainActor (PluginEvent) -> Void] = [:]
    /// Views inside the element, if it holds any.
    public var content: (any View)?
    /// Whether the element takes all the width it's offered; otherwise it's as wide as it draws.
    public var fillsWidth = false
    /// Whether the element takes all the height it's offered.
    public var fillsHeight = false

    /// Creates an empty description.
    public init() {}
}

/// A primitive view a plugin module adds, which the plugin's renderer draws.
///
/// ```swift
/// public struct LineChart: PluginElement {
///     public static let kind = "charts/line"
///     let points: [Double]
///
///     public func describe(into element: inout PluginElementDescription) {
///         element.properties["points"] = .string(points.map(String.init).joined(separator: " "))
///         element.fillsWidth = true
///     }
/// }
/// ```
///
/// The kind is the plugin's namespace and the element's name, `namespace/name`, each matching
/// `[a-z][a-z0-9-]*`; the page shows it as the custom element `<spar-namespace-name>`, which the
/// plugin's renderer defines when it loads. The app must register the plugin, so the runtime
/// knows the kind; see `FrameworkPlugin`.
public protocol PluginElement: View where Body == Never {
    /// The element's kind: `namespace/name`.
    static var kind: String { get }

    /// Describes the element as the page should show it.
    func describe(into element: inout PluginElementDescription)
}

extension PluginElement {
    /// Plugin elements are primitives, with no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension PluginElement {
    /// The kind of this element's type, read from an instance of any plugin element.
    package var elementKind: String { Self.kind }
}
