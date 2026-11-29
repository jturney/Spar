#if os(macOS)
    import AppKit

    /// The strip of a window's title bar that its content runs under, which moves the window as
    /// a title bar does: a drag moves it, and a double-click does what the user chose in System
    /// Settings, zoom or minimize.
    ///
    /// A window with a full-size content view puts the web view under its title bar, and a web
    /// view never lets a press move the window, so the strip sits above the web view, as tall as
    /// the title bar. The window's buttons are above the content view and keep their clicks; the
    /// page pads its content below the title bar, so the strip covers nothing of it.
    @MainActor
    final class TitleBarStrip: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window.performMiniaturize(nil)
                case "None": break
                default: window.performZoom(nil)
                }
            } else {
                window.performDrag(with: event)
            }
        }

        /// Fits the strip to the top `height` points of its superview.
        func fit(height: CGFloat) {
            guard let bounds = superview?.bounds else { return }
            frame = NSRect(x: 0, y: bounds.maxY - height, width: bounds.width, height: height)
        }
    }
#endif
