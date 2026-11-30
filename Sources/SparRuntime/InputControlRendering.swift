import SparCore
import SparProtocol

/// The structural styles of controls that the graph passes down: settings that change an
/// element's kind, role or children, so a class alone cannot carry them.
struct ControlStyles: Equatable {
    var toggle = ToggleStyle.automatic
}

/// What one modifier changes in the structural styles; a style it leaves `nil` stays.
struct ControlStyleChange: Equatable {
    var toggle: ToggleStyle?

    var isEmpty: Bool { toggle == nil }
}

extension ControlStyles {
    /// The styles with a modifier's change applied; the nearest modifier is applied last.
    mutating func apply(_ change: ControlStyleChange) {
        if let toggle = change.toggle { self.toggle = toggle }
    }
}
