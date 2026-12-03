#if os(macOS)
    import AppKit
    import SparCore
    import SparNative
    import SparRuntime

    /// Where a menu bar item's icon sits and its popover shows: the system's status bar, or, in
    /// tests, nothing on the screen.
    @MainActor
    package protocol StatusItemSurface: AnyObject {
        /// Shows `image`, or `title` as text when there is none, and calls `onClick` when the user
        /// clicks the item.
        func configure(image: NSImage?, title: String, onClick: @escaping @MainActor () -> Void)
        /// Shows the popover under the item.
        func present(_ popover: NSPopover)
        /// Closes the popover.
        func dismiss(_ popover: NSPopover)
        /// Takes the item out of the menu bar.
        func remove()
    }

    /// An item in the system's status bar.
    @MainActor
    package final class SystemStatusItem: NSObject, StatusItemSurface {
        private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        private var onClick: (@MainActor () -> Void)?

        package func configure(
            image: NSImage?, title: String, onClick: @escaping @MainActor () -> Void
        ) {
            self.onClick = onClick
            guard let button = item.button else { return }
            if let image {
                button.image = image
                button.title = ""
            } else {
                button.image = nil
                button.title = title
            }
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.target = self
            button.action = #selector(clicked(_:))
        }

        @objc private func clicked(_ sender: Any?) {
            onClick?()
        }

        package func present(_ popover: NSPopover) {
            guard let button = item.button else { return }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            // A transient popover closes when its window loses focus, so it needs to have it.
            NSApplication.shared.activate()
        }

        package func dismiss(_ popover: NSPopover) {
            popover.performClose(nil)
        }

        package func remove() {
            NSStatusBar.system.removeStatusItem(item)
        }
    }

    /// A status item that is never on the screen: what an app runs with when its windows are
    /// kept offscreen, as tests do. It records what the system's item would have been given.
    @MainActor
    package final class HiddenStatusItem: StatusItemSurface {
        package private(set) var image: NSImage?
        package private(set) var title = ""
        package private(set) var isRemoved = false
        /// How many times the popover was shown.
        package private(set) var presentations = 0
        private var onClick: (@MainActor () -> Void)?

        package init() {}

        package func configure(
            image: NSImage?, title: String, onClick: @escaping @MainActor () -> Void
        ) {
            self.image = image
            self.title = title
            self.onClick = onClick
        }

        /// Clicks the item, as the user does.
        package func click() {
            onClick?()
        }

        package func present(_ popover: NSPopover) {
            presentations += 1
        }

        package func dismiss(_ popover: NSPopover) {}

        package func remove() {
            isRemoved = true
        }
    }

    /// What shows the file panels of a popover's page: the system's standalone panels, or, in
    /// tests, something that shows nothing.
    package struct PanelPresenter {
        package var open: @MainActor (_ types: [String], _ allowsMultiple: Bool) async -> [String]
        package var save: @MainActor (_ name: String, _ types: [String]) async -> String?

        package init(
            open: @escaping @MainActor ([String], Bool) async -> [String],
            save: @escaping @MainActor (String, [String]) async -> String?
        ) {
            self.open = open
            self.save = save
        }

        /// The system's panels, shown over no window.
        package static let system = PanelPresenter(
            open: { types, multiple in
                await FilePanels.openStandalone(types: types, allowsMultiple: multiple)
            },
            save: { name, types in await FilePanels.saveStandalone(name: name, types: types) })
    }

    /// One menu bar item of the app: its status item, and the popover with a page of its own.
    ///
    /// The page's runtime starts when the item is inserted and lives until it's removed, so the
    /// popover opens at once and keeps its state while it's closed. The popover is as wide as the
    /// content makes itself and as tall as the content is, which the page reports through the
    /// `resize` event of an element behind the content (`docs/desktop.md`).
    @MainActor
    package final class MenuBarExtraItem: NSObject, NSPopoverDelegate {
        /// The width a popover has until the page has reported the content's size.
        package static let initialSize = NSSize(width: 320, height: 200)
        /// The least height a popover has, so an empty page doesn't close it up.
        package static let minimumHeight: Double = 1

        package let title: String
        package let imageName: String
        package let surface: any StatusItemSurface
        package let popover = NSPopover()
        package let host: DesktopHost
        /// The size the page reported for its content, once it has.
        package private(set) var measuredSize: Size?
        /// Whether the popover is open.
        package private(set) var isOpen = false
        /// What shows the page's file panels.
        package var panels = PanelPresenter.system
        /// How many panels are up; the popover stays open while there are any.
        private var panelsUp = 0
        /// How tall the popover may be: the screen's visible height, less a margin.
        package var maximumHeight: () -> Double = {
            (NSScreen.main?.visibleFrame.height ?? 800) - 40
        }

        package init(
            extra: any MenuBarExtraProtocol, surface: any StatusItemSurface,
            application: DesktopApplication, assets: AppAssets?
        ) {
            title = extra.extraTitle
            imageName = extra.extraImage
            self.surface = surface
            let content = extra.makeExtraView()
            let owner = Owner()
            host = DesktopHost(
                focusedValues: nil, plugins: application.plugins,
                extensions: application.extensions, appAssets: assets,
                openURL: application.openURL
            ) {
                withExtraEnvironment(
                    content, application: application, openURL: application.openURL,
                    close: { owner.item?.close() },
                    openPanel: { await owner.item?.openPanel(types: $0, allowsMultiple: $1) ?? [] },
                    savePanel: { await owner.item?.savePanel(name: $0, types: $1) },
                    resized: { owner.item?.pageResized(to: $0) })
            }
            super.init()
            owner.item = self

            let controller = NSViewController()
            host.webView.frame = NSRect(origin: .zero, size: Self.initialSize)
            controller.view = host.webView
            popover.contentViewController = controller
            popover.contentSize = Self.initialSize
            popover.behavior = .transient
            popover.delegate = self
            host.clearBackground()

            let image = assets.flatMap { MenuBarImage.load(imageName, from: $0) }
            if image == nil {
                StandardError.write(
                    "[Spar] warning: the menu bar image \(imageName) isn't in the app's Assets; showing \(title) instead\n"
                )
            }
            surface.configure(image: image, title: title) { [weak self] in self?.toggle() }
            host.load()
        }

        /// Opens the popover if it's closed, and closes it if it's open.
        package func toggle() {
            isOpen ? close() : open()
        }

        package func open() {
            guard !isOpen else { return }
            isOpen = true
            surface.present(popover)
        }

        package func close() {
            guard isOpen else { return }
            isOpen = false
            surface.dismiss(popover)
        }

        /// Shows an open panel for the page, with the popover held open under it.
        fileprivate func openPanel(types: [String], allowsMultiple: Bool) async -> [String] {
            await whilePanelIsUp { await panels.open(types, allowsMultiple) }
        }

        /// Shows a save panel for the page, with the popover held open under it.
        fileprivate func savePanel(name: String, types: [String]) async -> String? {
            await whilePanelIsUp { await panels.save(name, types) }
        }

        /// Runs `show`, which shows a panel. A transient popover closes when the user interacts
        /// outside it, and a panel is outside it, so the popover ignores that until the last
        /// panel is gone. It stays open after, or opens again if the system closed it anyway.
        private func whilePanelIsUp<Result>(_ show: () async -> Result) async -> Result {
            if panelsUp == 0 { popover.behavior = .applicationDefined }
            panelsUp += 1
            let result = await show()
            panelsUp -= 1
            if panelsUp == 0 {
                popover.behavior = .transient
                if isOpen, !popover.isShown { surface.present(popover) }
            }
            return result
        }

        /// Takes the item out of the menu bar and ends its page.
        package func remove() {
            close()
            host.detachExtensions()
            surface.remove()
        }

        /// The page reported the size of its content: the popover takes it.
        fileprivate func pageResized(to size: Size) {
            guard size.width.isFinite, size.height.isFinite, size.width > 0 else { return }
            measuredSize = size
            let height = min(max(size.height, Self.minimumHeight), maximumHeight())
            popover.contentSize = NSSize(
                width: size.width.rounded(.up), height: height.rounded(.up))
        }

        // The user closed it, by clicking elsewhere.
        package func popoverDidClose(_ notification: Notification) {
            isOpen = false
        }
    }

    /// Reaches an item from the closures its page holds, which are made before it exists.
    @MainActor
    private final class Owner {
        weak var item: MenuBarExtraItem?
    }

    /// A popover's content with the actions a page in it can use, and an element behind it that
    /// reports the content's size.
    @MainActor
    private func withExtraEnvironment(
        _ content: any View, application: DesktopApplication, openURL: OpenURLService,
        close: @escaping @MainActor () -> Void,
        openPanel: @escaping @MainActor ([String], Bool) async -> [String],
        savePanel: @escaping @MainActor (String, [String]) async -> String?,
        resized: @escaping @MainActor (Size) -> Void
    ) -> any View {
        let openPanelAction = OpenPanelAction { types, multiple in
            await openPanel(types, multiple)
        }
        let savePanelAction = SavePanelAction { name, types in await savePanel(name, types) }
        let files = LocalFiles.actions(openPanel: openPanelAction, savePanel: savePanelAction)
        func wrap<Content: View>(_ content: Content) -> any View {
            content
                .environment(
                    \.openWindow,
                    OpenWindowAction { id, value in application.open(id: id, value: value) }
                )
                .environment(\.dismissWindow, DismissWindowAction { close() })
                .environment(\.openPanel, openPanelAction)
                .environment(\.savePanel, savePanelAction)
                .environment(\.openFiles, files.0)
                .environment(\.saveFile, files.1)
                .environment(\.openURL, openURL.action)
                .environment(\.quit, application.quitAction)
                .environment(\.openSettings, application.openSettingsAction)
                // The layer is exactly the content's box, so the width and the height it
                // reports are the content's.
                .background {
                    MeasuredBox<EmptyView>(onResize: resized, content: nil)
                }
        }
        return wrap(content)
    }

    /// Loads a menu bar item's image from the app's `Assets`.
    package enum MenuBarImage {
        /// The PNG `name` names, as a template image, with the `@2x` file beside it as the
        /// sharper representation if there is one; `nil` when there's no such file or it isn't
        /// an image.
        package static func load(_ name: String, from assets: AppAssets) -> NSImage? {
            guard name.lowercased().hasSuffix(".png"), let file = assets.file(named: name),
                let data = try? Data(contentsOf: file),
                let rep = NSBitmapImageRep(data: data), rep.pixelsWide > 0, rep.pixelsHigh > 0
            else { return nil }
            let points = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
            let image = NSImage(size: points)
            rep.size = points
            image.addRepresentation(rep)
            if let sharperFile = assets.highResolutionFile(for: name),
                let sharperData = try? Data(contentsOf: sharperFile),
                let sharper = NSBitmapImageRep(data: sharperData)
            {
                sharper.size = points
                image.addRepresentation(sharper)
            }
            image.isTemplate = true
            image.accessibilityDescription = name
            return image
        }
    }
#endif
