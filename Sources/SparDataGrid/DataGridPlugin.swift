import SparCore
import SparRuntime

/// The DataGrid plugin: ``Table``.
///
/// An app that uses tables lists it in `App.plugins`:
///
/// ```swift
/// static var plugins: [any FrameworkPlugin.Type] { [DataGridPlugin.self] }
/// ```
public enum DataGridPlugin: FrameworkPlugin {
    /// The plugin's namespace.
    public static let id = "datagrid"
    /// The protocol versions its renderer speaks.
    public static let protocolVersions = 2...2

    /// Adds the grid's elements.
    public static func register(in registry: inout PluginRegistry) {
        registry.addElement(TableElement<EmptyView>.self)
        registry.addElement(BodyElement<EmptyView>.self)
        registry.addElement(RowElement<EmptyView>.self)
        registry.addElement(HeaderCellElement.self)
        registry.addElement(CellElement.self)
    }
}
