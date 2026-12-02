import Observation

/// Whether a window or page shows the layout overlay: an outline around every element, and for
/// the one under the pointer its size, the size its parent offers, the axes it fills, and whether it compresses.
///
/// The renderer draws the overlay; the runtime only tells it, with the root's
/// `data-spar-overlay`. It's a development aid: in debug builds, the browser page toggles it with
/// Control-Option-Command-L and the desktop host from its Debug menu.
@MainActor
@Observable
package final class LayoutOverlay {
    /// Whether the overlay is shown.
    package var isShown = false {
        didSet {
            if isShown != oldValue {
                onChange?()
            }
        }
    }

    /// Runs when ``isShown`` changes, so the runtime sends it in the next frame.
    @ObservationIgnored package var onChange: (@MainActor () -> Void)?

    package init() {}
}
