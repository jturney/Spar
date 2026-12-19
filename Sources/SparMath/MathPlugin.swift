import SparCore
import SparRuntime

/// The Math plugin: ``MathView``.
///
/// An app that shows math lists it in `App.plugins`:
///
/// ```swift
/// static var plugins: [any FrameworkPlugin.Type] { [MathPlugin.self] }
/// ```
public enum MathPlugin: FrameworkPlugin {
    /// The plugin's namespace.
    public static let id = "math"
    /// The protocol versions its renderer speaks.
    public static let protocolVersions = 2...9

    /// Adds the formula's element.
    public static func register(in registry: inout PluginRegistry) {
        registry.addElement(MathElement.self)
    }
}
