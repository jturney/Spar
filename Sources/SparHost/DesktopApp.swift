#if os(macOS)
    import AppKit
    import SparCore

    extension DesktopHost {
        /// Runs an app in a window of its own until the user quits. Doesn't return.
        ///
        /// The window holds the host's web view; quitting and the standard editing commands are
        /// in the menu bar.
        public static func run<Root: View>(
            title: String, _ makeRoot: @escaping @MainActor () -> Root
        ) {
            let application = NSApplication.shared
            application.setActivationPolicy(.regular)
            let delegate = ApplicationDelegate()
            application.delegate = delegate
            application.mainMenu = standardMenu(title: title)

            let host = DesktopHost(makeRoot: makeRoot)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false)
            window.title = title
            window.contentView = host.webView
            window.center()
            window.makeKeyAndOrderFront(nil)
            delegate.keepAlive = (host, window)
            host.load()

            application.activate()
            application.run()
        }

        /// The app menu with Quit, and an Edit menu whose commands reach the web view's fields.
        private static func standardMenu(title: String) -> NSMenu {
            let menu = NSMenu()
            let appItem = NSMenuItem()
            appItem.submenu = NSMenu(title: title)
            appItem.submenu?.addItem(
                withTitle: "Quit \(title)", action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q")
            menu.addItem(appItem)

            let editItem = NSMenuItem()
            let edit = NSMenu(title: "Edit")
            edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
            edit.addItem(.separator())
            edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            edit.addItem(
                withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            edit.addItem(
                withTitle: "Select All", action: #selector(NSText.selectAll(_:)),
                keyEquivalent: "a")
            editItem.submenu = edit
            menu.addItem(editItem)
            return menu
        }
    }

    @MainActor
    private final class ApplicationDelegate: NSObject, NSApplicationDelegate {
        /// The host and its window, kept alive for as long as the app runs.
        var keepAlive: (DesktopHost, NSWindow)?

        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
            true
        }
    }
#endif
