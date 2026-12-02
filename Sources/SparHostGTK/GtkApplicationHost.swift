// A Spar app on Linux: a GtkApplication with the app's window groups, its open windows, and its
// menu bar.

#if os(Linux)
    import CGtk
    import Foundation
    import Observation
    import SparCore
    import SparNative
    import SparRuntime

    /// Runs a Spar app on Linux with GTK 4 and WebKitGTK.
    @MainActor
    public enum GtkApplicationHost {
        /// The running app, made when GTK first activates it.
        private static var running: GtkDesktopApplication?
        private static var scene: (@MainActor () -> any Scene)?
        private static var plugins: [any FrameworkPlugin.Type] = []
        private static var name = ""

        /// Runs an app until the user quits. Doesn't return.
        public static func run(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            _ makeScene: @escaping @MainActor () -> any Scene
        ) -> Never {
            self.name = name
            self.plugins = plugins
            scene = makeScene
            MainLoop.runMainQueueInGTK()
            let identifier = ApplicationID.forApp(named: name)
            let status = spar_application_run(
                identifier, unsafeBitCast(activate, to: GCallback.self), nil)
            exit(status)
        }

        /// GTK activates the app when it starts, and again each time it's launched while it
        /// runs: the first time opens its first window, and later ones bring a window forward.
        private static let activate:
            @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) ->
                Void = { application, _ in
                    // An address, which is Sendable, into the main actor.
                    let address = application.map { UInt(bitPattern: $0) }
                    MainActor.assumeIsolated {
                        PageServer.trace("activate")
                        if let running {
                            running.activate()
                            return
                        }
                        guard let address, let makeScene = scene,
                            let application = UnsafeMutableRawPointer(bitPattern: address)
                        else { return }
                        let desktop = GtkDesktopApplication(
                            name: name, application: application, plugins: plugins,
                            placements: WindowPlacements(
                                file: WindowPlacements.stateFile(appName: name)),
                            scene: makeScene())
                        running = desktop
                        desktop.activate()
                        PageServer.trace("activate done")
                    }
                }
    }

    /// A Spar app on Linux: its window groups, its open windows, and its menu bar.
    ///
    /// Each window has its own page and runtime; windows share state through the app's models.
    /// The first window group without a value type opens at launch; the others open through
    /// ``EnvironmentValues/openWindow``.
    @MainActor
    package final class GtkDesktopApplication {
        package let scenes: SceneContents
        package let keyWindow = KeyWindowValues()
        package let menuBar: GtkMenuBar
        package private(set) var windows: [GtkDesktopWindow] = []
        package let plugins: [any FrameworkPlugin.Type]
        /// Each group's first window's saved placement.
        package let placements: WindowPlacements
        /// The extensions every window's page can use, one helper each for the whole app.
        package let extensions: DesktopExtensions
        /// Opens the URLs the app's views ask for; tests replace its `launch` to watch it instead.
        package let openURL = OpenURLService.system()
        /// The `GtkApplication`, registered.
        private let application: UnsafeMutableRawPointer

        package init(
            name: String, application: UnsafeMutableRawPointer,
            plugins: [any FrameworkPlugin.Type] = [], placements: WindowPlacements,
            extensions: DesktopExtensions? = nil, scene: any Scene
        ) {
            self.application = application
            self.plugins = plugins
            self.placements = placements
            // Shipped beside the app or installed in the user's data, sealed with its publisher's
            // key (docs/extensions.md).
            self.extensions =
                extensions
                ?? DesktopExtensions.forThisApp(
                    named: name,
                    report: { level, message in
                        let label = level == .error ? "error" : "warning"
                        FileHandle.standardError.write(Data("[Spar] \(label): \(message)\n".utf8))
                    })
            let program = CommandLine.arguments.first.map {
                URL(fileURLWithPath: $0).lastPathComponent
            }
            spar_set_application_name(name, program ?? name)
            if ApplicationID.isPackaged() {
                // The package installs its icon under the app's identifier; X11 windows carry it
                // from here, and Wayland finds it through the desktop entry of the same name.
                gtk_window_set_default_icon_name(ApplicationID.forApp(named: name))
            }
            scenes = SceneContents(scene)
            menuBar = GtkMenuBar(
                application: application, appName: name, commandSources: scenes.commandSources,
                keyWindow: keyWindow)
            menuBar.activePage = { [weak self] in
                guard let self else { return nil }
                return (windows.first { $0.window.isActive } ?? windows.last)?.window.page
            }
        }

        /// What GTK's activation asks: the first window when none is open, or else the most
        /// recent one, brought forward.
        package func activate() {
            if let last = windows.last {
                last.window.present()
            } else {
                openInitialWindow()
            }
        }

        /// Opens the first window group without a value type.
        @discardableResult
        package func openInitialWindow() -> GtkDesktopWindow? {
            guard let group = scenes.windowGroups.first(where: { $0.groupValueType == nil }) else {
                report("the app has no WindowGroup without a value type to open at launch")
                return nil
            }
            return open(id: group.groupID, value: nil)
        }

        /// Opens a window of a group, by its id or by the type of value it shows; a window
        /// already showing the same value is brought to the front instead.
        @discardableResult
        package func open(id: String?, value: AnyHashable?) -> GtkDesktopWindow? {
            guard let group = scenes.group(id: id, value: value) else {
                report(
                    "no WindowGroup for \(id.map { "id \($0)" } ?? "a value of \(value.map { "\(type(of: $0.base))" } ?? "no type")")"
                )
                return nil
            }
            if value != nil,
                let existing = windows.first(where: {
                    $0.groupID == group.groupID && $0.value == value
                })
            {
                existing.window.present()
                return existing
            }
            guard let content = group.makeView(for: value) else {
                report("WindowGroup \(group.groupID) can't show \(String(describing: value))")
                return nil
            }
            let window = GtkDesktopWindow(
                application: self, gtkApplication: application, group: group, value: value,
                content: content, autosaves: !windows.contains { $0.groupID == group.groupID })
            windows.append(window)
            return window
        }

        fileprivate func didClose(_ window: GtkDesktopWindow) {
            windows.removeAll { $0 === window }
        }

        private func report(_ message: String) {
            FileHandle.standardError.write(Data("[Spar] warning: \(message)\n".utf8))
        }
    }

    /// One window of a ``GtkDesktopApplication``: its group, the value it shows, and its
    /// ``GtkAppWindow``.
    @MainActor
    package final class GtkDesktopWindow {
        package let window: GtkAppWindow
        package let groupID: String
        package let value: AnyHashable?
        private let groupTitle: String

        fileprivate init(
            application: GtkDesktopApplication, gtkApplication: UnsafeMutableRawPointer,
            group: any WindowGroupProtocol, value: AnyHashable?, content: any View,
            autosaves: Bool
        ) {
            groupID = group.groupID
            groupTitle = group.groupTitle
            self.value = value
            let actions = WindowEnvironment()
            let groupID = group.groupID
            let window = GtkAppWindow(
                application: gtkApplication, title: group.groupTitle, plugins: application.plugins,
                extensions: application.extensions,
                size: (autosaves ? application.placements[groupID] : nil)
                    ?? SavedWindowPlacement(application.scenes.defaultSize(for: groupID)),
                root: withWindowEnvironment(content, actions.values, openURL: application.openURL))
            self.window = window
            actions.bind(to: self, application: application)

            let keyWindow = application.keyWindow
            let focusedValues = window.focusedValues
            window.onActiveChange = { [weak window] isActive in
                guard let window else { return }
                if isActive {
                    window.becomeKey(of: keyWindow)
                } else if keyWindow.store === focusedValues {
                    GtkAppWindow.resignKey(of: keyWindow)
                }
            }
            window.onCloseRequest = { [weak window, weak application] in
                guard autosaves, let window else { return }
                application?.placements[groupID] = window.savedPlacement
            }
            window.onDestroy = { [weak self, weak application] in
                if keyWindow.store === focusedValues {
                    GtkAppWindow.resignKey(of: keyWindow)
                }
                if let self {
                    application?.didClose(self)
                }
            }
            // The menus follow the newest window until GTK says which one is active.
            window.becomeKey(of: keyWindow)
            observeTitle()
        }

        /// Closes the window as its close button would.
        package func close() {
            window.requestClose()
        }

        /// Titles the window from its top screen's `.navigationTitle`, or its group's title.
        private func observeTitle() {
            let store = window.focusedValues
            let title = withObservationTracking {
                store.values.navigationTitle
            } onChange: { [weak self] in
                Task { @MainActor in self?.observeTitle() }
            }
            window.title = title ?? groupTitle
        }
    }

    /// One GTK window showing a page.
    @MainActor
    package final class GtkAppWindow {
        package let page: GtkPage
        /// The `GtkWindow`.
        private let window: UnsafeMutableRawPointer
        /// Where the page's views publish `.focusedSceneValue`s, for the menus.
        package let focusedValues = FocusedValueStore()
        /// Called when the window becomes active or stops being active.
        package var onActiveChange: (@MainActor (Bool) -> Void)?
        /// Called when the window is about to close, while it still has its size.
        package var onCloseRequest: (@MainActor () -> Void)?
        /// Called once the window is gone.
        package var onDestroy: (@MainActor () -> Void)?
        private var isClosed = false

        /// Each open window, by its `GtkWindow`, for the signals.
        private static var windows: [UnsafeMutableRawPointer: GtkAppWindow] = [:]

        package static let defaultSize = SavedWindowPlacement(SceneContents.standardWindowSize)

        /// Opens a window showing `root`.
        ///
        /// - Parameters:
        ///   - application: The `GtkApplication` the window belongs to, if any.
        ///   - size: The size to open at; by default ``defaultSize``.
        package init(
            application: UnsafeMutableRawPointer?, title: String,
            plugins: [any FrameworkPlugin.Type], extensions: DesktopExtensions? = nil,
            size: SavedWindowPlacement? = nil, root: any View
        ) {
            let focusedValues = self.focusedValues
            page = GtkPage(
                server: PageServer(
                    focusedValues: focusedValues, plugins: plugins, extensions: extensions,
                    makeRoot: { root }))
            guard let window = spar_window_new(application) else {
                fatalError("GTK couldn't make a window")
            }
            self.window = window
            Self.windows[window] = self
            spar_signal_connect(
                window, "notify::is-active",
                unsafeBitCast(GtkAppWindow.activeChanged, to: GCallback.self), window)
            spar_signal_connect(
                window, "close-request",
                unsafeBitCast(GtkAppWindow.closeRequested, to: GCallback.self), window)
            spar_signal_connect(
                window, "destroy", unsafeBitCast(GtkAppWindow.destroyed, to: GCallback.self),
                window)
            let size = size ?? Self.defaultSize
            if size.isMaximized {
                spar_window_maximize(window)
            }
            spar_window_show_menubar(window)
            spar_window_show(window, page.webView, title, Int32(size.width), Int32(size.height))
            // Loaded once the web view is in its window for good.
            page.load()
        }

        package var title: String {
            get { spar_window_title(window).map { String(cString: $0) } ?? "" }
            set { spar_window_set_title(window, newValue) }
        }

        package var isActive: Bool { spar_window_is_active(window) != 0 }

        /// The GTK window, for tests that read what it shows.
        package var widget: UnsafeMutableRawPointer { window }

        /// The size to reopen at: the size it has when it's not maximized, and whether it is.
        package var savedPlacement: SavedWindowPlacement {
            var width: Int32 = 0
            var height: Int32 = 0
            spar_window_default_size(window, &width, &height)
            return SavedWindowPlacement(
                width: Int(width), height: Int(height),
                isMaximized: spar_window_is_maximized(window) != 0)
        }

        /// Sets the size the window has when it's not maximized.
        package func resize(width: Int, height: Int) {
            spar_window_set_default_size(window, Int32(width), Int32(height))
        }

        package func present() {
            spar_window_present(window)
        }

        /// Asks for files to open, in a dialog over this window; none when the user cancels.
        package func openPanel(types: [String], allowsMultiple: Bool) async -> [String] {
            await GtkFileDialogs.open(over: window, types: types, allowsMultiple: allowsMultiple)
        }

        /// Asks where to save, in a dialog over this window; `nil` when the user cancels.
        package func savePanel(name: String, types: [String]) async -> String? {
            await GtkFileDialogs.save(over: window, name: name, types: types)
        }

        /// Makes this the window the menus follow: its focused values, history and tools.
        package func becomeKey(of keyWindow: KeyWindowValues) {
            keyWindow.store = focusedValues
            keyWindow.history = page.server.navigationHistory
            keyWindow.layoutOverlay = page.server.layoutOverlay
            #if DEBUG
                let server = page.server
                keyWindow.graphInspector = { server.graphInspector }
            #endif
        }

        /// Leaves the menus following no window.
        package static func resignKey(of keyWindow: KeyWindowValues) {
            keyWindow.store = nil
            keyWindow.history = nil
            keyWindow.layoutOverlay = nil
            #if DEBUG
                keyWindow.graphInspector = nil
            #endif
        }

        /// Asks the window to close, as its close button does.
        package func requestClose() {
            guard !isClosed else { return }
            spar_window_close(window)
        }

        /// Closes the window at once and stops serving its page.
        package func close() {
            guard !isClosed else { return }
            spar_window_destroy(window)
        }

        private func finish() {
            guard !isClosed else { return }
            isClosed = true
            Self.windows[window] = nil
            page.close()
            onDestroy?()
        }

        // MARK: Signals

        private static let activeChanged:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> Void = { _, _, data in
                let address = data.map { UInt(bitPattern: $0) }
                MainActor.assumeIsolated {
                    guard let address, let key = UnsafeMutableRawPointer(bitPattern: address),
                        let window = windows[key]
                    else { return }
                    window.onActiveChange?(window.isActive)
                }
            }

        private static let closeRequested:
            @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> gboolean = {
                _, data in
                let address = data.map { UInt(bitPattern: $0) }
                MainActor.assumeIsolated {
                    guard let address, let key = UnsafeMutableRawPointer(bitPattern: address)
                    else { return }
                    windows[key]?.onCloseRequest?()
                }
                return 0  // Let it close.
            }

        private static let destroyed:
            @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = {
                _, data in
                let address = data.map { UInt(bitPattern: $0) }
                MainActor.assumeIsolated {
                    guard let address, let key = UnsafeMutableRawPointer(bitPattern: address)
                    else { return }
                    windows[key]?.finish()
                }
            }
    }

    /// The window actions a window's views see in their environment. The actions are bound to
    /// the window after it exists, so they hold it weakly.
    @MainActor
    private struct WindowEnvironment {
        private final class Target {
            weak var window: GtkDesktopWindow?
            weak var application: GtkDesktopApplication?
        }

        private let target = Target()

        func bind(to window: GtkDesktopWindow, application: GtkDesktopApplication) {
            target.window = window
            target.application = application
        }

        var values: (OpenWindowAction, DismissWindowAction, OpenPanelAction, SavePanelAction) {
            let target = target
            return (
                OpenWindowAction { id, value in target.application?.open(id: id, value: value) },
                DismissWindowAction { target.window?.close() },
                OpenPanelAction { types, allowsMultiple in
                    await target.window?.window.openPanel(
                        types: types, allowsMultiple: allowsMultiple) ?? []
                },
                SavePanelAction { name, types in
                    await target.window?.window.savePanel(name: name, types: types)
                }
            )
        }
    }

    /// A window's content with the window actions in its environment.
    @MainActor
    private func withWindowEnvironment(
        _ content: any View,
        _ actions: (OpenWindowAction, DismissWindowAction, OpenPanelAction, SavePanelAction),
        openURL: OpenURLService
    ) -> any View {
        // The panels choose files, which are read and written on this machine.
        let files = LocalFiles.actions(openPanel: actions.2, savePanel: actions.3)
        func wrap<Content: View>(_ content: Content) -> any View {
            content
                .environment(\.openWindow, actions.0)
                .environment(\.dismissWindow, actions.1)
                .environment(\.openPanel, actions.2)
                .environment(\.savePanel, actions.3)
                .environment(\.openFiles, files.0)
                .environment(\.saveFile, files.1)
                .environment(\.openURL, openURL.action)
        }
        return wrap(content)
    }
#endif
