import SparCore
import SparRuntime

/// The Forms plugin: currency, percent and date fields, and forms that validate them.
///
/// An app that uses the fields lists it in `App.plugins`:
///
/// ```swift
/// @main
/// struct BudgetApp: App {
///     static var plugins: [any FrameworkPlugin.Type] { [FormsPlugin.self] }
///     ...
/// }
/// ```
public enum FormsPlugin: FrameworkPlugin {
    /// The plugin's namespace.
    public static let id = "forms"
    /// The protocol versions its renderer speaks.
    public static let protocolVersions = 2...5

    /// Adds the field elements.
    public static func register(in registry: inout PluginRegistry) {
        registry.addElement(NumberInput.self)
        registry.addElement(DateInput.self)
    }
}
