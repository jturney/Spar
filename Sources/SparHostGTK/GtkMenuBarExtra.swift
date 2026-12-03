// A MenuBarExtra on Linux: a StatusNotifierItem in the desktop's tray, whose page is a window.

#if os(Linux)
    import CGtk
    import Foundation
    import SparCore
    import SparNative
    import SparRuntime

    /// One menu bar item of the app: a StatusNotifierItem on the session bus, and the page it
    /// shows.
    ///
    /// GTK 4 has no tray API, so the item is the desktop's: KDE, and GNOME with an AppIndicator
    /// extension, run a `StatusNotifierWatcher` that shows registered items, and the item registers
    /// with it. Activating the item opens the page, which is an ordinary GTK window with a
    /// runtime of its own: Wayland doesn't let an app place a window, so it can't be a popover at
    /// the icon. The window is as wide as the content makes itself and as tall as the content is,
    /// which the page reports through the `resize` event of an element behind the content.
    ///
    /// With no watcher on the bus, as on stock GNOME, nothing shows the item, so the page opens as
    /// a window at once, and the app is never unreachable.
    @MainActor
    package final class GtkMenuBarExtraItem {
        /// Whether a watcher shows the item.
        package enum Presence: Equatable {
            /// The bus hasn't said yet.
            case pending
            /// Registered with a watcher.
            case shown
            /// No watcher, or it refused the item.
            case absent
        }

        /// The size a page's window has until the page has reported the content's size.
        package static let initialSize = SavedWindowPlacement(width: 320, height: 200)

        package let title: String
        package let imageName: String
        package private(set) var presence = Presence.pending
        /// Whether a watcher has shown the item at any time; a watcher that goes away after
        /// that, as a desktop shell does when it restarts, is waited for.
        package private(set) var hasBeenShown = false
        /// The page's window, while it's open.
        package private(set) var page: GtkAppWindow?
        /// The size the page reported for its content, once it has.
        package private(set) var measuredSize: Size?
        /// How tall the page's window may be: the screen's height, less a margin.
        package var maximumHeight: () -> Double = {
            let height = Double(spar_primary_monitor_height())
            return height > 0 ? height - 80 : 800
        }

        private weak var application: GtkDesktopApplication?
        private let content: any View
        /// The `SparSni` the item is on the bus with; `nil` once it's removed.
        private var handle: UnsafeMutableRawPointer?
        private let token: UInt
        private var isRemoved = false
        /// The size the page's window had last, kept for the next time it opens.
        private var windowSize = GtkMenuBarExtraItem.initialSize

        /// The items by the token their callbacks carry.
        private static var live: [UInt: GtkMenuBarExtraItem] = [:]
        private static var nextToken: UInt = 1

        /// Makes the item, not yet on the bus: call ``begin()`` once it's kept somewhere.
        ///
        /// - Parameters:
        ///   - id: The item's `Id`, which names it to the shell.
        ///   - assets: The app's `Assets` folder, where the item's image is.
        package init(
            extra: any MenuBarExtraProtocol, id: String, application: GtkDesktopApplication,
            assets: AppAssets?
        ) {
            let title = extra.extraTitle
            self.title = title
            imageName = extra.extraImage
            content = extra.makeExtraView()
            self.application = application
            token = Self.nextToken
            Self.nextToken += 1
            // Until it has an icon of its own the item shows the app's, or a generic one.
            let fallback =
                ApplicationID.isPackaged()
                ? ApplicationID.forApp(named: application.name) : "application-x-executable"
            handle = spar_sni_new(
                id, title, fallback, Self.activated, Self.stateChanged,
                UnsafeMutableRawPointer(bitPattern: token))
            Self.live[token] = self
            addIcons(from: assets)
        }

        /// Reads the image's PNG, and the `@2x` file beside it, into the item's icons.
        private func addIcons(from assets: AppAssets?) {
            guard let handle else { return }
            var loaded = false
            if imageName.lowercased().hasSuffix(".png"),
                let file = assets?.file(named: imageName)
            {
                loaded = spar_sni_add_icon(handle, file.path) != 0
                if loaded, let sharper = assets?.highResolutionFile(for: imageName) {
                    _ = spar_sni_add_icon(handle, sharper.path)
                }
            }
            if !loaded {
                StandardError.write(
                    "[Spar] warning: the menu bar image \(imageName) isn't in the app's Assets; the item for \(title) shows a generic icon instead\n"
                )
            }
        }

        /// Puts the item on the bus. Without a session bus there is nothing to show it, which is
        /// the same as having no watcher.
        package func begin() {
            guard let handle, !isRemoved else { return }
            if spar_sni_start(handle) == 0 {
                presenceChanged(registered: false)
            }
        }

        /// The name the item owns on the bus; `nil` once it's removed.
        package var busName: String? {
            handle.flatMap { spar_sni_bus_name($0) }.map { String(cString: $0) }
        }

        /// Whether the app has to keep running for this item: while the bus hasn't answered, while
        /// a watcher shows it, and while a watcher that showed it is away. An item no watcher
        /// ever showed has no way for the user to reach the page but its window.
        package var keepsAppAlive: Bool {
            switch presence {
            case .pending, .shown: true
            case .absent: hasBeenShown
            }
        }

        /// Takes the item off the bus and ends its page.
        package func remove() {
            guard !isRemoved else { return }
            isRemoved = true
            if let handle {
                spar_sni_close(handle)
            }
            handle = nil
            Self.live[token] = nil
            page?.close()
        }

        /// Opens the page's window, or brings it forward when it's open.
        package func showPage() {
            guard !isRemoved else { return }
            if let page {
                page.present()
                return
            }
            guard let application else { return }
            let window = GtkAppWindow(
                application: application.application, title: title, plugins: application.plugins,
                extensions: application.extensions, appAssets: application.appAssets,
                size: windowSize, openURL: application.openURL,
                root: withExtraEnvironment(
                    content, application: application,
                    openURL: application.openURL, item: self))
            window.onDestroy = { [weak self] in self?.pageClosed() }
            page = window
        }

        private func pageClosed() {
            page = nil
            guard !isRemoved else { return }
            application?.menuBarItemChanged()
        }

        /// A watcher showed the item, or stopped showing it.
        fileprivate func presenceChanged(registered: Bool) {
            guard !isRemoved else { return }
            let first = presence == .pending
            presence = registered ? .shown : .absent
            if registered {
                hasBeenShown = true
            } else if first {
                // Nothing will show the item, so its page is the app's way in.
                showPage()
            }
            application?.menuBarItemChanged()
        }

        /// The page reported the size of its content: its window takes it.
        fileprivate func pageResized(to size: Size) {
            guard let page, size.width.isFinite, size.height.isFinite, size.width > 0,
                size.height > 0
            else { return }
            measuredSize = size
            let height = min(size.height, maximumHeight())
            windowSize = SavedWindowPlacement(
                width: Int(size.width.rounded(.up)),
                height: Int(height.rounded(.up)) + page.chromeHeight)
            page.resize(width: windowSize.width, height: windowSize.height)
        }

        // MARK: Callbacks from the bus

        // GTK calls these on the main thread; the token crosses into the main actor as a number.

        private static let activated:
            @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void =
                { data, _, _ in
                    let token = data.map { UInt(bitPattern: $0) } ?? 0
                    MainActor.assumeIsolated {
                        live[token]?.showPage()
                    }
                }

        private static let stateChanged: @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void =
            {
                data, registered in
                let token = data.map { UInt(bitPattern: $0) } ?? 0
                MainActor.assumeIsolated {
                    live[token]?.presenceChanged(registered: registered != 0)
                }
            }
    }

    /// A page's content with the actions a view in its window can use, and an element behind it
    /// that reports the content's size.
    @MainActor
    private func withExtraEnvironment(
        _ content: any View, application: GtkDesktopApplication, openURL: OpenURLService,
        item: GtkMenuBarExtraItem
    ) -> any View {
        let openPanel = OpenPanelAction { [weak item] types, allowsMultiple in
            await item?.page?.openPanel(types: types, allowsMultiple: allowsMultiple) ?? []
        }
        let savePanel = SavePanelAction { [weak item] name, types in
            await item?.page?.savePanel(name: name, types: types)
        }
        let files = LocalFiles.actions(openPanel: openPanel, savePanel: savePanel)
        let quit = application.quitAction
        let openSettings = application.openSettingsAction
        func wrap<Content: View>(_ content: Content) -> any View {
            content
                .environment(
                    \.openWindow,
                    OpenWindowAction { [weak application] id, value in
                        application?.open(id: id, value: value)
                    }
                )
                .environment(
                    \.dismissWindow,
                    DismissWindowAction { [weak item] in item?.page?.requestClose() }
                )
                .environment(\.openPanel, openPanel)
                .environment(\.savePanel, savePanel)
                .environment(\.openFiles, files.0)
                .environment(\.saveFile, files.1)
                .environment(\.openURL, openURL.action)
                .environment(\.quit, quit)
                .environment(\.openSettings, openSettings)
                // The layer is exactly the content's box, so the width and the height it
                // reports are the content's.
                .background {
                    MeasuredBox<EmptyView>(
                        onResize: { [weak item] size in item?.pageResized(to: size) },
                        content: nil)
                }
        }
        return wrap(content)
    }
#endif
