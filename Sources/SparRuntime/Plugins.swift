import SparCore
import SparProtocol

/// A plugin module: Swift views linked into the app, drawn by a renderer the page loads the
/// first time one of them appears.
///
/// ```swift
/// public enum ChartsPlugin: FrameworkPlugin {
///     public static let id = "charts"
///     public static let protocolVersions = 2...5
///     public static func register(in registry: inout PluginRegistry) {
///         registry.addElement(LineChart.self)
///     }
/// }
/// ```
///
/// An app lists its plugins in `App.plugins`.
@MainActor
public protocol FrameworkPlugin {
    /// The plugin's namespace, the part of its elements' kinds before the `/`.
    static var id: String { get }
    /// The patch protocol versions the plugin speaks.
    static var protocolVersions: ClosedRange<Int> { get }
    /// Adds the plugin's elements.
    static func register(in registry: inout PluginRegistry)
}

/// The plugins an app uses and their element kinds.
public struct PluginRegistry: Sendable {
    /// The element kinds each registered plugin adds, by plugin id.
    public private(set) var kinds: [String: Set<String>] = [:]
    /// The plugin being registered, whose namespace elements must use.
    private var registering: String?

    /// Creates an empty registry.
    public init() {}

    /// Registers a plugin, refusing one that doesn't speak this runtime's protocol version.
    @MainActor
    public mutating func register(_ plugin: any FrameworkPlugin.Type) throws(PluginError) {
        let version = Int(FrameHeader.protocolVersion)
        guard plugin.protocolVersions.contains(version) else {
            throw .unsupportedProtocol(
                plugin: plugin.id, speaks: plugin.protocolVersions, runtime: version)
        }
        guard Self.isName(plugin.id) else { throw .invalidID(plugin.id) }
        kinds[plugin.id, default: []] = []
        registering = plugin.id
        defer { registering = nil }
        plugin.register(in: &self)
    }

    /// Adds an element type to the plugin being registered.
    @MainActor
    public mutating func addElement<Element: PluginElement>(_ type: Element.Type) {
        guard let plugin = registering else { return }
        kinds[plugin, default: []].insert(Element.kind)
    }

    /// Why an element of this kind can't be shown, or `nil` when it can.
    public func problem(with kind: String) -> String? {
        let parts = kind.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, Self.isName(parts[0]), Self.isName(parts[1]) else {
            return "\"\(kind)\" isn't a plugin kind: it must be namespace/name"
        }
        let namespace = String(parts[0])
        guard let registered = kinds[namespace] else {
            return
                "\"\(kind)\" belongs to plugin \"\(namespace)\", which the app doesn't register; "
                + "add it to App.plugins"
        }
        guard registered.contains(kind) else {
            return "plugin \"\(namespace)\" doesn't add an element \"\(kind)\""
        }
        return nil
    }

    /// Whether a namespace or name matches `[a-z][a-z0-9-]*`.
    package static func isName(_ name: some StringProtocol) -> Bool {
        guard let first = name.unicodeScalars.first, ("a"..."z").contains(first) else {
            return false
        }
        return name.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }
    }
}

/// Why a plugin was refused.
public enum PluginError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The plugin doesn't speak the runtime's protocol version.
    case unsupportedProtocol(plugin: String, speaks: ClosedRange<Int>, runtime: Int)
    /// The plugin's id isn't a valid namespace.
    case invalidID(String)

    /// The reason, naming the plugin.
    public var description: String {
        switch self {
        case .unsupportedProtocol(let plugin, let speaks, let runtime):
            "plugin \"\(plugin)\" speaks protocol \(speaks.lowerBound)...\(speaks.upperBound), "
                + "but this runtime speaks \(runtime)"
        case .invalidID(let id):
            "plugin id \"\(id)\" isn't a valid namespace: it must match [a-z][a-z0-9-]*"
        }
    }
}
