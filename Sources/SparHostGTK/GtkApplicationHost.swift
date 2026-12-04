// A Spar app on Linux: a GtkApplication with the app's window groups, its open windows, and its
// menu bar.

#if os(Linux)
    import CGtk
    import Foundation
    import Observation
    import SparCore
    import SparMenus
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
        private static var prepare: (@MainActor (GtkDesktopApplication) -> Void)?

        /// The running app, once GTK has activated it.
        package static var current: GtkDesktopApplication? { running }

        /// Runs an app until the user quits. Doesn't return.
        public static func run(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            _ makeScene: @escaping @MainActor () -> any Scene
        ) -> Never {
            run(name: name, plugins: plugins, prepare: { _ in }, makeScene)
        }

        /// Runs an app until the user quits, calling `prepare` with it before its first window
        /// opens. Doesn't return.
        package static func run(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            prepare: @escaping @MainActor (GtkDesktopApplication) -> Void,
            _ makeScene: @escaping @MainActor () -> any Scene
        ) -> Never {
            self.name = name
            self.prepare = prepare
            self.plugins = plugins
            scene = makeScene
            MainLoop.runMainQueueInGTK()
            let identifier = ApplicationID.forApp(named: name)
            let status = spar_application_run(
                identifier, unsafeBitCast(activate, to: GCallback.self), signalReceived)
            exit(status)
        }

        /// SIGTERM and SIGINT, on GTK's main loop: the app quits through its quit coordinator, as
        /// its Quit command does.
        private static let signalReceived: @convention(c) (Int32) -> Void = { number in
            MainActor.assumeIsolated {
                quit(onSignal: number, running: running)
            }
        }

        /// Ends the app for a signal: through `desktop`'s quit coordinator, so its windows, menu
        /// bar items and quit handlers wind down in order, and a second signal while that runs
        /// ends the process at once. Before the app has activated there is nothing to wind down,
        /// so the `GtkApplication` quits itself.
        package static func quit(onSignal number: Int32, running desktop: GtkDesktopApplication?) {
            guard let desktop else {
                spar_default_application_quit()
                return
            }
            desktop.quitCoordinator.signalled(number)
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
                        prepare?(desktop)
                        // The app ends itself, through its quit, once it has nothing left to show.
                        desktop.keepRunning()
                        desktop.activate()
                        desktop.syncMenuBarExtras()
                        desktop.quitIfNothingLeft()
                        PageServer.trace("activate done")
                    }
                }
    }

    /// A Spar app on Linux: its window groups, its open windows, its menu bar, and its menu bar
    /// items.
    ///
    /// Each window has its own page and runtime; windows share state through the app's models.
    /// The first window group without a value type opens at launch; the others open through
    /// ``EnvironmentValues/openWindow``. Each ``MenuBarExtra`` the app declares is an item in the
    /// desktop's tray, where there is one, with a page of its own in a window.
    @MainActor
    package final class GtkDesktopApplication {
        package let name: String
        package let scenes: SceneContents
        package let keyWindow = KeyWindowValues()
        package let menuBar: GtkMenuBar
        package private(set) var windows: [GtkDesktopWindow] = []
        /// The windows of the app's `RemoteWindowGroup`, if it has one.
        package private(set) var remote: GtkRemoteGroup?
        /// The menu bar items now on the bus, by their place in the app's scenes.
        package private(set) var menuBarItems: [Int: GtkMenuBarExtraItem] = [:]
        package let plugins: [any FrameworkPlugin.Type]
        /// Each group's first window's saved placement.
        package let placements: WindowPlacements
        /// The extensions every window's page can use, one helper each for the whole app.
        package let extensions: DesktopExtensions
        /// Opens the URLs the app's views ask for; tests replace its `launch` to watch it instead.
        package let openURL = OpenURLService.system()
        /// The app's `Assets` folder, where the menu bar items' images are.
        package let appAssets: AppAssets?
        /// How the app quits, whether the Quit command, the last window or a view asks.
        package let quitCoordinator: QuitCoordinator
        /// Whether the app quits, through ``quitCoordinator``, once no window and no menu bar item
        /// is left; set by ``keepRunning()``, which holds the `GtkApplication` so that GTK
        /// doesn't quit first.
        package var quitsWhenNothingIsLeft = false
        /// Whether ``keepRunning()`` has held the `GtkApplication`.
        package private(set) var isHolding = false
        /// The `GtkApplication`, registered.
        package let application: UnsafeMutableRawPointer

        /// What a view's ``EnvironmentValues/quit`` does.
        package var quitAction: QuitAction {
            QuitAction { [weak self] in self?.quitCoordinator.requestQuit() }
        }

        /// What a view's ``EnvironmentValues/openSettings`` does.
        package var openSettingsAction: OpenSettingsAction {
            OpenSettingsAction { [weak self] in self?.openSettings() }
        }

        package init(
            name: String, application: UnsafeMutableRawPointer,
            plugins: [any FrameworkPlugin.Type] = [], placements: WindowPlacements,
            extensions: DesktopExtensions? = nil, appAssets: AppAssets? = AppAssets.discover(),
            scene: any Scene
        ) {
            self.name = name
            self.application = application
            self.appAssets = appAssets
            let contents = SceneContents(scene)
            scenes = contents
            // The menu's item and the remote windows' callbacks reach the app through a box, set
            // once it exists.
            let owner = GtkApplicationOwner()
            // The remote windows' pages leave first, so their sessions end before the handlers
            // stop what serves them; the quit then runs the handlers and ends the application.
            quitCoordinator = QuitCoordinator(
                handlers: contents.quitHandlers.map {
                    QuitHandler(timeout: $0.timeout, action: $0.action)
                },
                leave: { done in
                    guard let remote = owner.application?.remote else { return done() }
                    remote.leaveForQuit(then: done)
                },
                quit: { spar_application_quit(application) })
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
                        StandardError.write("[Spar] \(label): \(message)\n")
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
            var openSettings: (@MainActor () -> Void)?
            if contents.settings != nil {
                openSettings = { owner.application?.openSettings() }
            }
            menuBar = GtkMenuBar(
                application: application, appName: name, commandSources: contents.commandSources,
                keyWindow: keyWindow, openSettings: openSettings)
            owner.application = self
            if let group = contents.remoteGroup {
                remote = GtkRemoteGroup(
                    name: name, scene: group, defaultSize: contents.remoteDefaultSize,
                    application: self)
            }
            if contents.ignoredSettingsCount > 0 {
                report("an app has one Settings scene; the others are ignored")
            }
            if contents.ignoredRemoteGroupCount > 0 {
                report("an app has one RemoteWindowGroup; the others are ignored")
            }
            menuBar.activePage = { [weak self] in
                guard let self else { return nil }
                return (windows.first { $0.window.isActive } ?? windows.last)?.window.page
            }
            // Quit runs the app's quit, as a view's quit action does; editing acts in a remote
            // window's web view when that's the active window, as its page has no part in the
            // menus.
            menuBar.performStandard = { [weak self] command in
                switch command {
                case .quit:
                    self?.quitCoordinator.requestQuit()
                    return true
                case .undo: return self?.edit("Undo") ?? false
                case .redo: return self?.edit("Redo") ?? false
                case .cut: return self?.edit("Cut") ?? false
                case .copy: return self?.edit("Copy") ?? false
                case .paste: return self?.edit("Paste") ?? false
                case .selectAll: return self?.edit("SelectAll") ?? false
                default: return false
                }
            }
        }

        /// Runs an editing command in the active remote window's web view; `false` when the
        /// active window isn't one.
        private func edit(_ command: String) -> Bool {
            guard let window = remote?.activeWindow else { return false }
            window.edit(command)
            return true
        }

        /// The open windows other than the settings window, which doesn't keep the app alive.
        package var nonSettingsWindows: [GtkDesktopWindow] { windows.filter { !$0.isSettings } }

        /// Whether a window that keeps the app alive is open: one of its own other than the
        /// settings window, or a remote one.
        package var hasOpenWindows: Bool {
            !nonSettingsWindows.isEmpty || !(remote?.windows.windows.isEmpty ?? true)
        }

        /// The settings window, while it's open.
        package var settingsWindow: GtkDesktopWindow? { windows.first { $0.isSettings } }

        /// Holds the `GtkApplication`, so that it keeps running with no window, and makes the app
        /// quit itself once it has no window and no menu bar item: the last window closing with
        /// no item inserted, and the last item removed with no window open, both end it.
        package func keepRunning() {
            guard !isHolding else { return }
            isHolding = true
            spar_application_hold(application)
            quitsWhenNothingIsLeft = true
        }

        /// What GTK's activation asks: the first window when none is open, or else the most
        /// recent one, brought forward. An app that is only menu bar items has no window to open,
        /// so it shows the first item's page.
        package func activate() {
            if let last = windows.last {
                last.window.present()
            } else if let last = remote?.windows.windows.last {
                last.bringToFront()
            } else if scenes.windowGroups.isEmpty,
                let first = menuBarItems.sorted(by: { $0.key < $1.key }).first
            {
                first.value.showPage()
            } else {
                openInitialWindow()
            }
        }

        /// Opens the first window group without a value type, or the remote group's first window
        /// when no such group comes before it, which returns `nil`.
        @discardableResult
        package func openInitialWindow() -> GtkDesktopWindow? {
            if let remote, scenes.remoteGroupOpensAtLaunch {
                remote.open()
                return nil
            }
            // An app that is only menu bar items has no window to open.
            if scenes.windowGroups.isEmpty && !scenes.menuBarExtras.isEmpty { return nil }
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
                    !$0.isSettings && $0.groupID == group.groupID && $0.value == value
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
                application: self, gtkApplication: application, groupID: group.groupID,
                title: group.groupTitle, defaultSize: scenes.defaultSize(for: group.groupID),
                value: value, content: content,
                autosaves: !windows.contains { !$0.isSettings && $0.groupID == group.groupID })
            windows.append(window)
            return window
        }

        /// The id the settings window saves its placement under.
        package static let settingsGroupID = "settings"

        /// Opens the settings window, or brings it to the front if it's open; an app with no
        /// `Settings` scene says so, once, and opens nothing.
        @discardableResult
        package func openSettings() -> GtkDesktopWindow? {
            guard let settings = scenes.settings else {
                OpenSettingsAction.warnOfMissingSettings { StandardError.write($0 + "\n") }
                return nil
            }
            if let existing = settingsWindow {
                existing.window.present()
                return existing
            }
            let window = GtkDesktopWindow(
                application: self, gtkApplication: application, groupID: Self.settingsGroupID,
                title: "Settings", defaultSize: scenes.settingsWindowSize, value: nil,
                content: settings.makeSettingsView(), autosaves: true, isSettings: true)
            windows.append(window)
            return window
        }

        /// Puts each menu bar item on the bus while its `isInserted` is true, and takes it off
        /// while it's false, and follows the app's state from then on.
        package func syncMenuBarExtras() {
            for index in scenes.menuBarExtras.indices {
                sync(extraAt: index)
            }
        }

        private func sync(extraAt index: Int) {
            let extra = scenes.menuBarExtras[index]
            let inserted = withObservationTracking {
                extra.extraIsInserted
            } onChange: { [weak self] in
                Task { @MainActor in self?.sync(extraAt: index) }
            }
            if inserted, menuBarItems[index] == nil {
                let item = GtkMenuBarExtraItem(
                    extra: extra, id: index == 0 ? name : "\(name)-\(index + 1)",
                    application: self, assets: appAssets)
                menuBarItems[index] = item
                item.begin()
            } else if !inserted, let item = menuBarItems.removeValue(forKey: index) {
                item.remove()
                quitIfNothingLeft()
            }
        }

        /// Whether any menu bar item needs the app to keep running.
        package var hasInsertedMenuBarExtra: Bool {
            menuBarItems.values.contains { $0.keepsAppAlive }
        }

        /// Whether any menu bar item's page is open in a window.
        package var hasOpenMenuBarExtraPage: Bool {
            menuBarItems.values.contains { $0.page != nil }
        }

        /// A menu bar item was shown, hidden or closed its page.
        package func menuBarItemChanged() {
            quitIfNothingLeft()
        }

        /// Quits when the app has no window, no open page and no menu bar item that needs it:
        /// nothing is left to show, and nothing to quit it by.
        package func quitIfNothingLeft() {
            guard quitsWhenNothingIsLeft, !hasOpenWindows, !hasOpenMenuBarExtraPage,
                !hasInsertedMenuBarExtra
            else { return }
            quitCoordinator.requestQuit()
        }

        fileprivate func didClose(_ window: GtkDesktopWindow) {
            windows.removeAll { $0 === window }
            quitIfNothingLeft()
        }

        /// A remote window closed: with none left, the bar is the app's own again, and with
        /// nothing else left the app quits.
        func remoteWindowClosed() {
            if remote?.windows.windows.isEmpty ?? true {
                menuBar.showsSession = false
            }
            quitIfNothingLeft()
        }

        private func report(_ message: String) {
            Self.writeWarning("[Spar] warning: \(message)\n")
        }

        /// Where the app's warnings go: standard error; tests replace it to read them.
        package static var writeWarning: @MainActor (String) -> Void = { StandardError.write($0) }
    }

    /// One window of a ``GtkDesktopApplication``: its group, the value it shows, and its
    /// ``GtkAppWindow``.
    @MainActor
    package final class GtkDesktopWindow {
        package let window: GtkAppWindow
        package let groupID: String
        package let value: AnyHashable?
        /// Whether this is the app's settings window.
        package let isSettings: Bool
        private let groupTitle: String

        fileprivate init(
            application: GtkDesktopApplication, gtkApplication: UnsafeMutableRawPointer,
            groupID: String, title: String, defaultSize: Size, value: AnyHashable?,
            content: any View, autosaves: Bool, isSettings: Bool = false
        ) {
            self.groupID = groupID
            groupTitle = title
            self.value = value
            self.isSettings = isSettings
            let actions = WindowEnvironment()
            let window = GtkAppWindow(
                application: gtkApplication, title: title, plugins: application.plugins,
                extensions: application.extensions, appAssets: application.appAssets,
                size: (autosaves ? application.placements[groupID] : nil)
                    ?? SavedWindowPlacement(defaultSize),
                openURL: application.openURL,
                root: withWindowEnvironment(
                    content, actions.values, openURL: application.openURL,
                    quit: application.quitAction, openSettings: application.openSettingsAction))
            self.window = window
            actions.bind(to: self, application: application)

            let keyWindow = application.keyWindow
            let focusedValues = window.focusedValues
            let menuBar = application.menuBar
            window.onActiveChange = { [weak window] isActive in
                guard let window else { return }
                if isActive {
                    // The app's own menus own the bar while one of its windows is active.
                    menuBar.showsSession = false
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
            appAssets: AppAssets? = AppAssets.discover(), size: SavedWindowPlacement? = nil,
            openURL: OpenURLService? = nil, root: any View
        ) {
            let focusedValues = self.focusedValues
            page = GtkPage(
                server: PageServer(
                    focusedValues: focusedValues, plugins: plugins, extensions: extensions,
                    appAssets: appAssets, openURL: openURL, makeRoot: { root }))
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

        /// How much of the window's height is the window's own chrome, such as its title bar,
        /// once it has been laid out; zero before.
        package var chromeHeight: Int {
            Int(spar_window_chrome_height(window, page.webView))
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
        openURL: OpenURLService, quit: QuitAction, openSettings: OpenSettingsAction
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
                .environment(\.quit, quit)
                .environment(\.openSettings, openSettings)
        }
        return wrap(content)
    }

    /// Reaches the app from the closures its menu holds, which are made before it exists.
    @MainActor
    private final class GtkApplicationOwner {
        weak var application: GtkDesktopApplication?
    }
#endif
