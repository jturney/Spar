import SparCore
import SparRuntime

/// The Diagrams plugin: ``MermaidView``.
///
/// An app that shows diagrams lists it in `App.plugins`:
///
/// ```swift
/// static var plugins: [any FrameworkPlugin.Type] { [DiagramsPlugin.self] }
/// ```
public enum DiagramsPlugin: FrameworkPlugin {
    /// The plugin's namespace.
    public static let id = "diagrams"
    /// The protocol versions its renderer speaks.
    public static let protocolVersions = 2...9

    /// Adds the diagram's element.
    public static func register(in registry: inout PluginRegistry) {
        registry.addElement(MermaidElement.self)
    }
}
