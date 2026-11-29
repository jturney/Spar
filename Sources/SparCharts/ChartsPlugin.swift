import SparCore
import SparRuntime

/// The Charts plugin: ``Chart``.
///
/// An app that uses charts lists it in `App.plugins`:
///
/// ```swift
/// static var plugins: [any FrameworkPlugin.Type] { [ChartsPlugin.self] }
/// ```
public enum ChartsPlugin: FrameworkPlugin {
    /// The plugin's namespace.
    public static let id = "charts"
    /// The protocol versions its renderer speaks.
    public static let protocolVersions = 2...3

    /// Adds the chart's element.
    public static func register(in registry: inout PluginRegistry) {
        registry.addElement(ChartElement.self)
    }
}
