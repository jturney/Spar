import SparCore

/// Why a ``MermaidView`` has nothing to show.
public enum MermaidViewError: Error, Equatable {
    /// Mermaid couldn't read the source. The text is Mermaid's own message, which may span lines and says where.
    case syntax(String)
}

/// A Mermaid diagram, drawn in the page as SVG.
///
/// ```swift
/// MermaidView(source: "graph TD; A[Draft] --> B[Review] --> C[Done]") { error in
///     message = "Can't show the diagram: \(error)"
/// }
/// ```
///
/// The diagram is drawn at its natural size up to the width the view is offered, and scaled down
/// to fit past that, so the whole diagram stays in view; the cost is small text in a very wide
/// one. The text is selectable SVG text.
///
/// The colours follow the page's colour scheme: Mermaid's `default` theme in light mode and its
/// `dark` theme in dark mode, with the design system's font, and the diagram is drawn again when
/// the scheme changes.
///
/// Swift has no Mermaid parser; the page reports a source it can't read. `onFailure` is then
/// called with Mermaid's message and the view shows nothing, so the app can show the source
/// instead. It is called once for each source that fails, not on every render.
///
/// An app that shows diagrams lists ``DiagramsPlugin`` in `App.plugins`. The page downloads
/// Mermaid only when the first diagram appears, and then only the code of the diagram types it
/// shows.
public struct MermaidView: View {
    let source: String
    let onFailure: (@MainActor (MermaidViewError) -> Void)?

    /// Creates a diagram.
    ///
    /// - Parameters:
    ///   - source: The diagram in Mermaid's text syntax.
    ///   - onFailure: Called when Mermaid can't read the source.
    public init(source: String, onFailure: (@MainActor (MermaidViewError) -> Void)? = nil) {
        self.source = source
        self.onFailure = onFailure
    }

    /// The diagram's element.
    public var body: some View {
        MermaidElement(source: source, onFailure: onFailure)
    }
}

/// The diagram's element, `diagrams/mermaid`.
struct MermaidElement: PluginElement {
    static var kind: String { "diagrams/mermaid" }
    let source: String
    let onFailure: (@MainActor (MermaidViewError) -> Void)?

    func describe(into element: inout PluginElementDescription) {
        element.properties["source"] = .string(source)
        if let onFailure {
            element.actions["failure"] = { event in
                onFailure(.syntax(event.value ?? ""))
            }
        }
    }
}
