// A Spar app on Windows: its window groups, its open windows, and its menu bar, with Win32
// windows each showing the app's page in WebView2.

#if os(Windows)
    import CWebView2
    import Foundation
    import Observation
    import SparCore
    import SparNative
    import SparRuntime

    /// Runs a Spar app on Windows with Win32 and WebView2.
    @MainActor
    public enum Win32ApplicationHost {
        /// The running app.
        private static var running: Win32DesktopApplication?

        /// The running app's current instance, once it has started.
        package static var current: Win32DesktopApplication? { running }

        /// Called when a later launch of an app that shows a server's windows has asked this one
        /// to come forward, after its window has; tests watch it.
        package static var onSecondLaunch: (@MainActor () -> Void)?

        /// Runs an app until the user quits. Doesn't return.
        public static func run(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            _ makeScene: @escaping @MainActor () -> any Scene
        ) -> Never {
            run(name: name, plugins: plugins, prepare: { _ in }, makeScene)
        }

        /// Runs an app until the user quits, calling `prepare` with it before its first window
        /// opens. Doesn't return.
        ///
        /// An app with a `RemoteWindowGroup` runs once per user session: a later launch brings the
        /// first one's window forward and exits without starting anything, so a closure that
        /// starts a server runs once.
        package static func run(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            prepare: @escaping @MainActor (Win32DesktopApplication) -> Void,
            _ makeScene: @escaping @MainActor () -> any Scene
        ) -> Never {
            let desktop = Win32DesktopApplication(
                name: name, plugins: plugins,
                placements: WindowPlacements(
                    file: WindowPlacements.localAppDataFile(appName: name)),
                userData: Win32AppWindow.userDataFolder(appName: name), scene: makeScene())
            if desktop.remote != nil {
                let identifier = ApplicationID.forApp(named: name)
                guard spar_instance_claim(identifier) == 1 else {
                    _ = spar_instance_activate(identifier, 10_000)
                    exit(0)
                }
                _ = spar_instance_listen(identifier, secondLaunchReceived, nil)
            }
            running = desktop
            prepare(desktop)
            let opened = desktop.openInitialWindow()
            desktop.syncMenuBarExtras()
            // An app with no window and no menu bar item has nothing to show.
            guard opened != nil || desktop.hasOpenWindows || desktop.hasInsertedMenuBarExtra
            else { exit(1) }
            let code = MainLoop.run()
            // The shell keeps an icon whose app ended until the mouse crosses it.
            desktop.removeMenuBarItems()
            exit(code)
        }

        private static let secondLaunchReceived: @convention(c) (UnsafeMutableRawPointer?) -> Void =
            {
                _ in
                MainActor.assumeIsolated { running?.secondLaunchArrived() }
            }
    }

    /// A Spar app on Windows: its window groups, its open windows, and its menu bar.
    ///
    /// Each window has its own page and runtime; windows share state through the app's models.
    /// The first window group without a value type opens at launch; the others open through
    /// ``EnvironmentValues/openWindow``. Each ``MenuBarExtra`` the app declares is an icon in the
    /// notification area, with a popup that holds a page of its own.
    @MainActor
    package final class Win32DesktopApplication {
        package let name: String
        package let scenes: SceneContents
        package private(set) var windows: [Win32DesktopWindow] = []
        /// The windows of the app's `RemoteWindowGroup`, if it has one.
        package private(set) var remote: Win32RemoteGroup?
        /// The menu bar items now in the notification area, by their place in the app's scenes.
        package private(set) var menuBarItems: [Int: Win32MenuBarExtraItem] = [:]
        package let plugins: [any FrameworkPlugin.Type]
        /// Each group's first window's saved placement.
        package let placements: WindowPlacements
        /// Where WebView2 keeps the app's profile.
        package let userData: URL
        /// The extensions every window's page can use, one helper each for the whole app.
        package let extensions: DesktopExtensions
        /// Opens the URLs the app's views ask for; tests replace its `launch` to watch it instead.
        package let openURL = OpenURLService.system()
        /// The app's `Assets` folder, where the menu bar items' images are.
        package let appAssets: AppAssets?
        /// The notification area the menu bar items' icons go in; tests replace it with one that
        /// shows nothing.
        package var trayShell: any TrayShell = SystemTrayShell()
        /// How the app quits, whether the Quit command, the last window or a view asks: it closes
        /// the windows, runs the app's quit handlers, and ends the message loop, which tests
        /// replace through the coordinator's `quit` to watch it instead.
        package let quitCoordinator: QuitCoordinator
        /// Starts the app's quit; tests watch it instead.
        package var terminate: @MainActor () -> Void = {}
        /// What a view's ``EnvironmentValues/quit`` does.
        package var quitAction: QuitAction {
            QuitAction { [weak self] in self?.terminate() }
        }
        /// What a view's ``EnvironmentValues/openSettings`` does.
        package var openSettingsAction: OpenSettingsAction {
            OpenSettingsAction { [weak self] in self?.openSettings() }
        }

        package init(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            placements: WindowPlacements, userData: URL, extensions: DesktopExtensions? = nil,
            appAssets: AppAssets? = AppAssets.discover(), scene: any Scene
        ) {
            self.name = name
            self.plugins = plugins
            self.placements = placements
            self.userData = userData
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
            self.appAssets = appAssets
            let contents = SceneContents(scene)
            scenes = contents
            // The coordinator's closures and the remote windows' callbacks reach the app through a
            // box, set once it exists.
            let owner = Win32ApplicationOwner()
            // The remote windows' pages leave first, so their sessions end before the handlers
            // stop what serves them; the quit then runs the handlers and ends the message loop.
            quitCoordinator = QuitCoordinator(
                handlers: contents.quitHandlers.map {
                    QuitHandler(timeout: $0.timeout, action: $0.action)
                },
                leave: { done in
                    guard let application = owner.application else { return done() }
                    application.closeWindowsForQuit()
                    guard let remote = application.remote else { return done() }
                    remote.leaveForQuit(then: done)
                },
                quit: { spar_win_quit(0) })
            owner.application = self
            terminate = { [weak self] in self?.quitCoordinator.requestQuit() }
            if let group = contents.remoteGroup {
                remote = Win32RemoteGroup(
                    name: name, scene: group, defaultSize: contents.remoteDefaultSize,
                    application: self)
            }
            if contents.ignoredSettingsCount > 0 {
                report("an app has one Settings scene; the others are ignored")
            }
            if contents.ignoredRemoteGroupCount > 0 {
                report("an app has one RemoteWindowGroup; the others are ignored")
            }
        }

        /// The open windows other than the settings window, which doesn't keep the app alive.
        package var nonSettingsWindows: [Win32DesktopWindow] { windows.filter { !$0.isSettings } }

        /// Whether a window that keeps the app alive is open: one of its own other than the
        /// settings window, or a remote one.
        package var hasOpenWindows: Bool {
            !nonSettingsWindows.isEmpty || !(remote?.windows.windows.isEmpty ?? true)
        }

        /// The settings window, while it's open.
        package var settingsWindow: Win32DesktopWindow? { windows.first { $0.isSettings } }

        /// Whether any menu bar item is in the notification area now.
        package var hasInsertedMenuBarExtra: Bool { !menuBarItems.isEmpty }

        /// The window that's active, or the newest when none is.
        package var activeWindow: Win32DesktopWindow? {
            windows.first { $0.window.isActive } ?? windows.last
        }

        /// Opens the first window group without a value type, or the remote group's first window
        /// when no such group comes before it, which returns `nil`.
        @discardableResult
        package func openInitialWindow() -> Win32DesktopWindow? {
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
        package func open(id: String?, value: AnyHashable?) -> Win32DesktopWindow? {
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
            let window = Win32DesktopWindow(
                application: self, groupID: group.groupID, title: group.groupTitle,
                size: scenes.defaultSize(for: group.groupID), value: value, content: content,
                autosaves: !windows.contains { !$0.isSettings && $0.groupID == group.groupID })
            windows.append(window)
            return window
        }

        /// The id the settings window saves its placement under.
        package static let settingsGroupID = "settings"

        /// Opens the settings window, or brings it to the front if it's open; an app with no
        /// `Settings` scene says so, once, and opens nothing.
        @discardableResult
        package func openSettings() -> Win32DesktopWindow? {
            guard let settings = scenes.settings else {
                OpenSettingsAction.warnOfMissingSettings { StandardError.write($0 + "\n") }
                return nil
            }
            if let existing = settingsWindow {
                existing.window.present()
                return existing
            }
            let window = Win32DesktopWindow(
                application: self, groupID: Self.settingsGroupID, title: "Settings",
                size: scenes.settingsWindowSize, value: nil, content: settings.makeSettingsView(),
                autosaves: true, isSettings: true)
            windows.append(window)
            return window
        }

        /// Puts each menu bar item in the notification area while its `isInserted` is true, and
        /// takes it out while it's false, and follows the app's state from then on.
        ///
        /// An app left with no window and no item has nothing to show and nothing to quit it by,
        /// so it quits, as it does when the last window closes.
        package func syncMenuBarExtras() {
            guard !quitCoordinator.isQuitting else { return }
            var removed = false
            for (index, extra) in scenes.menuBarExtras.enumerated() {
                let inserted = withObservationTracking {
                    extra.extraIsInserted
                } onChange: { [weak self] in
                    Task { @MainActor in self?.syncMenuBarExtras() }
                }
                if inserted, menuBarItems[index] == nil {
                    menuBarItems[index] = Win32MenuBarExtraItem(
                        extra: extra, application: self, shell: trayShell)
                } else if !inserted, let item = menuBarItems.removeValue(forKey: index) {
                    item.remove()
                    removed = true
                }
            }
            if removed && !hasOpenWindows && !hasInsertedMenuBarExtra {
                terminate()
            }
        }

        /// Takes every menu bar item out of the notification area.
        package func removeMenuBarItems() {
            let items = menuBarItems.values
            menuBarItems = [:]
            for item in items {
                item.remove()
            }
        }

        /// The quit's first step: the windows close, as their close buttons do, so each saves
        /// where it is, and the menu bar items' icons leave the notification area.
        private func closeWindowsForQuit() {
            for window in windows {
                window.close()
            }
            removeMenuBarItems()
        }

        fileprivate func didClose(_ window: Win32DesktopWindow) {
            windows.removeAll { $0 === window }
            // The settings window doesn't keep the app alive: with the last other window gone,
            // the quit closes it too.
            if !hasOpenWindows && !hasInsertedMenuBarExtra {
                terminate()
            }
        }

        /// A remote window closed: with nothing else left, the app quits, as when its last own
        /// window closes.
        func remoteWindowClosed() {
            if !hasOpenWindows && !hasInsertedMenuBarExtra {
                terminate()
            }
        }

        /// A later launch of the app asked this one to come forward: its window does.
        fileprivate func secondLaunchArrived() {
            guard !quitCoordinator.isQuitting else { return }
            if let window = remote?.windows.windows.first {
                spar_win_bring_forward(window.handle)
            } else if let window = windows.last {
                spar_win_bring_forward(window.window.handle)
            }
            Win32ApplicationHost.onSecondLaunch?()
        }

        /// How long the app may take over its quit when the user's session ends: Windows shows
        /// the user which apps hold the session open after 5 seconds, so the app takes less.
        package static let sessionEndCap: Duration = .seconds(2)

        /// The user's session is ending, and Windows may end the process as soon as the window
        /// procedure returns: the quit runs here, pumping messages and the main queue, for at
        /// most the handlers' timeout or the cap, whichever is shorter.
        package func sessionEnding() {
            let started = ContinuousClock.now
            quitCoordinator.requestQuit()
            let longest = min(
                quitCoordinator.longestTimeout + .seconds(1), Self.sessionEndCap)
            let deadline = started + longest
            while !quitCoordinator.hasFinished, ContinuousClock.now < deadline {
                if let code = MainLoop.pumpOnce(waitingAtMost: .milliseconds(10)) {
                    exit(code)
                }
            }
            didHandleSessionEnd?(ContinuousClock.now - started, quitCoordinator.hasFinished)
        }

        /// Hears how long the window took to answer `WM_ENDSESSION`, and whether the quit had
        /// finished by then; for tests.
        package var didHandleSessionEnd: (@MainActor (Duration, Bool) -> Void)?

        /// Carries out a standard command chosen in a window's menu bar: an editing command in
        /// that window's page, or the app's own.
        fileprivate func perform(_ command: StandardCommand, in window: Win32DesktopWindow) {
            switch command {
            case .undo: window.window.page.edit("undo")
            case .redo: window.window.page.edit("redo")
            case .cut: window.window.page.edit("cut")
            case .copy: window.window.page.edit("copy")
            case .paste: window.window.page.edit("paste")
            case .selectAll: window.window.page.edit("selectAll")
            case .quit:
                terminate()
            case .close:
                window.close()
            case .about:
                spar_win_about(window.window.handle, name)
            case .hide, .hideOthers, .showAll, .minimize, .zoom, .bringAllToFront:
                // macOS's alone; Windows' layout has none of them.
                break
            }
        }

        private func report(_ message: String) {
            Self.writeWarning("[Spar] warning: \(message)\n")
        }

        /// Where the app's warnings go: standard error; tests replace it to read them.
        package static var writeWarning: @MainActor (String) -> Void = { StandardError.write($0) }
    }

    /// One window of a ``Win32DesktopApplication``: its group, the value it shows, and its
    /// ``Win32AppWindow``.
    @MainActor
    package final class Win32DesktopWindow {
        package let window: Win32AppWindow
        package let groupID: String
        package let value: AnyHashable?
        /// Whether this is the app's settings window.
        package let isSettings: Bool
        private let groupTitle: String
        /// What the window's menu bar reads: its focused values, history and tools.
        package let menuBarValues: KeyWindowValues

        fileprivate init(
            application: Win32DesktopApplication, groupID: String, title: String, size: Size,
            value: AnyHashable?, content: any View, autosaves: Bool, isSettings: Bool = false
        ) {
            self.groupID = groupID
            groupTitle = title
            self.value = value
            self.isSettings = isSettings
            let actions = WindowEnvironment()
            // The window's menu bar, drawn in its page: Windows' classic menu bar can't follow
            // dark mode. It reads this window's focused values, history and tools.
            let menuBarValues = KeyWindowValues()
            self.menuBarValues = menuBarValues
            var openSettings: (@MainActor () -> Void)?
            if application.scenes.settings != nil {
                openSettings = { [weak application] in application?.openSettings() }
            }
            let menuBar = CommandsMenuBar(
                appName: application.name, commandSources: application.scenes.commandSources,
                platform: .windows, keyWindow: menuBarValues,
                performStandard: { [weak application] command in
                    if let window = actions.window {
                        application?.perform(command, in: window)
                    }
                },
                openSettings: openSettings)
            let window = Win32AppWindow(
                title: title, plugins: application.plugins,
                extensions: application.extensions, userData: application.userData,
                placement: autosaves ? application.placements[groupID] : nil,
                size: size,
                appAssets: application.appAssets, openURL: application.openURL,
                root: withMenuBar(
                    menuBar,
                    withWindowEnvironment(
                        content, actions.values, openURL: application.openURL,
                        quit: application.quitAction, openSettings: application.openSettingsAction
                    )))
            self.window = window
            actions.bind(to: self, application: application)
            window.becomeKey(of: menuBarValues)

            window.onSessionEnd = { [weak application] in application?.sessionEnding() }
            window.onCloseRequest = { [weak window, weak application] in
                guard autosaves, let window else { return }
                application?.placements[groupID] = window.placement
            }
            window.onDestroy = { [weak self, weak application] in
                if let self {
                    application?.didClose(self)
                }
            }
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

    /// One Win32 window showing a page.
    @MainActor
    package final class Win32AppWindow {
        package let page: Win32Page
        /// The `HWND`.
        package let handle: UnsafeMutableRawPointer
        /// Where the page's views publish `.focusedSceneValue`s, for the menus.
        package let focusedValues = FocusedValueStore()
        /// Called when the window becomes active or stops being active.
        package var onActiveChange: (@MainActor (Bool) -> Void)?
        /// Called when the window is about to close, while it still has its placement.
        package var onCloseRequest: (@MainActor () -> Void)?
        /// Called once the window is gone.
        package var onDestroy: (@MainActor () -> Void)?
        /// Called when the user's session is ending.
        package var onSessionEnd: (@MainActor () -> Void)?
        private var isClosed = false
        private let number: Int

        /// Each open window, by the number its procedure carries.
        private static var windows: [Int: Win32AppWindow] = [:]
        private static var nextNumber = 1

        /// Where WebView2 keeps an app's profile: `%LOCALAPPDATA%\<app>\WebView2`.
        package static func userDataFolder(appName: String) -> URL {
            let local =
                ProcessInfo.processInfo.environment["LOCALAPPDATA"].map {
                    URL(fileURLWithPath: $0, isDirectory: true)
                } ?? FileManager.default.temporaryDirectory
            return local.appendingPathComponent(appName, isDirectory: true)
                .appendingPathComponent("WebView2", isDirectory: true)
        }

        /// Opens a window showing `root`.
        ///
        /// - Parameters:
        ///   - placement: Where to open, in pixels, and whether maximized; by default, where
        ///     Windows places a new window, at `size`.
        ///   - size: The size to open at without a placement, in points; by default the standard
        ///     size.
        package init(
            title: String, plugins: [any FrameworkPlugin.Type],
            extensions: DesktopExtensions? = nil, userData: URL,
            placement: SavedWindowPlacement? = nil, size: Size? = nil,
            appAssets: AppAssets? = AppAssets.discover(), openURL: OpenURLService? = nil,
            root: any View
        ) {
            number = Self.nextNumber
            Self.nextNumber += 1
            // A saved placement is in pixels already; a size in points becomes pixels at the
            // display's scale.
            let opening = SavedWindowPlacement(
                size ?? SceneContents.standardWindowSize, scale: spar_win_scale())
            let width = placement?.width ?? opening.width
            let height = placement?.height ?? opening.height
            guard
                let handle = spar_win_new(
                    title, Int32(placement?.x ?? Int(Int32.min)),
                    Int32(placement?.y ?? Int(Int32.min)), Int32(width), Int32(height),
                    Self.procedure, UnsafeMutableRawPointer(bitPattern: number))
            else {
                fatalError("Windows couldn't make a window: \(String(cString: spar_wv2_error()))")
            }
            self.handle = handle
            let focusedValues = self.focusedValues
            page = Win32Page(
                server: PageServer(
                    focusedValues: focusedValues, plugins: plugins, extensions: extensions,
                    appAssets: appAssets, openURL: openURL, makeRoot: { root }),
                window: handle, userData: userData)
            Self.windows[number] = self
            spar_win_follow_theme(handle)
            spar_win_show(handle, placement?.isMaximized == true ? 1 : 0)
            page.load()
        }

        package var title: String {
            get {
                guard let raw = spar_win_title(handle) else { return "" }
                defer { spar_free(raw) }
                return String(cString: raw)
            }
            set { spar_win_set_title(handle, newValue) }
        }

        package var isActive: Bool { spar_win_is_active(handle) != 0 }

        /// Where the window is when it isn't maximized, and whether it is.
        package var placement: SavedWindowPlacement {
            get {
                var x: Int32 = 0
                var y: Int32 = 0
                var width: Int32 = 0
                var height: Int32 = 0
                var maximized: Int32 = 0
                spar_win_placement(handle, &x, &y, &width, &height, &maximized)
                return SavedWindowPlacement(
                    x: Int(x), y: Int(y), width: Int(width), height: Int(height),
                    isMaximized: maximized != 0)
            }
            set {
                spar_win_set_placement(
                    handle, Int32(newValue.x ?? 0), Int32(newValue.y ?? 0),
                    Int32(newValue.width), Int32(newValue.height), newValue.isMaximized ? 1 : 0)
            }
        }

        /// Brings the window to the front.
        package func present() {
            spar_win_focus(handle)
        }

        /// Asks for files to open, in the system's dialog over this window; none when the user
        /// cancels.
        package func openPanel(types: [String], allowsMultiple: Bool) -> [String] {
            Win32FileDialogs.show(
                over: handle, save: false, multiple: allowsMultiple, types: types, name: "")
        }

        /// Asks where to save, in the system's dialog over this window; `nil` when the user
        /// cancels.
        package func savePanel(name: String, types: [String]) -> String? {
            Win32FileDialogs.show(
                over: handle, save: true, multiple: false, types: types, name: name
            )
            .first
        }

        /// Makes this the window a menu bar follows: its focused values, history and tools.
        package func becomeKey(of keyWindow: KeyWindowValues) {
            keyWindow.store = focusedValues
            keyWindow.history = page.server.navigationHistory
            keyWindow.layoutOverlay = page.server.layoutOverlay
            #if DEBUG
                let server = page.server
                keyWindow.graphInspector = { server.graphInspector }
            #endif
        }

        /// Asks the window to close, as its close button does.
        package func requestClose() {
            guard !isClosed else { return }
            spar_win_close(handle)
        }

        /// Closes the window at once and stops serving its page.
        package func close() {
            guard !isClosed else { return }
            spar_win_destroy(handle)
        }

        private func finish() {
            guard !isClosed else { return }
            isClosed = true
            Self.windows[number] = nil
            page.close()
            onDestroy?()
        }

        // MARK: Messages

        private static let procedure:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32, UInt, Int,
                UnsafeMutablePointer<Int32>?
            ) -> Int = { context, _, message, wparam, _, handled in
                // Every message also goes on to Windows' default handling: the shim starts each
                // one unhandled, and nothing here replaces what Windows does, except the two
                // about the session ending, which the app answers.
                let number = Int(bitPattern: context)
                let answer = MainActor.assumeIsolated { () -> Int? in
                    guard let window = windows[number] else { return nil }
                    switch message {
                    case UInt32(SPAR_WM_QUERYENDSESSION):
                        // The app never holds the session open; it quits on WM_ENDSESSION.
                        return 1
                    case UInt32(SPAR_WM_ENDSESSION):
                        // wParam is TRUE when the session is ending, and FALSE when another app
                        // kept it open.
                        if wparam != 0 {
                            window.onSessionEnd?()
                        }
                        return 0
                    case UInt32(SPAR_WM_SIZE):
                        window.page.fit()
                    case UInt32(SPAR_WM_SETFOCUS):
                        // The page takes the keyboard whenever its window has it.
                        window.page.focus()
                    case UInt32(SPAR_WM_ACTIVATE):
                        // The low word is WA_INACTIVE (0) when the window stops being active.
                        window.onActiveChange?(wparam & 0xFFFF != 0)
                    case UInt32(SPAR_WM_SETTINGCHANGE):
                        // The system's theme changed, among other settings.
                        spar_win_follow_theme(window.handle)
                    case UInt32(SPAR_WM_CLOSE):
                        window.onCloseRequest?()
                    case UInt32(SPAR_WM_DESTROY):
                        window.finish()
                    default:
                        break
                    }
                    return nil
                }
                // A message Swift answers carries its result; any other goes on to Windows'
                // default handling.
                guard let answer else { return 0 }
                handled?.pointee = 1
                return answer
            }
    }

    /// The window actions a window's views see in their environment. The actions are bound to
    /// the window after it exists, so they hold it weakly.
    @MainActor
    private struct WindowEnvironment {
        private final class Target {
            weak var window: Win32DesktopWindow?
            weak var application: Win32DesktopApplication?
        }

        private let target = Target()

        /// The window, once bound.
        var window: Win32DesktopWindow? { target.window }

        func bind(to window: Win32DesktopWindow, application: Win32DesktopApplication) {
            target.window = window
            target.application = application
        }

        var values: (OpenWindowAction, DismissWindowAction, OpenPanelAction, SavePanelAction) {
            let target = target
            return (
                OpenWindowAction { id, value in target.application?.open(id: id, value: value) },
                DismissWindowAction { target.window?.close() },
                OpenPanelAction { types, allowsMultiple in
                    target.window?.window.openPanel(types: types, allowsMultiple: allowsMultiple)
                        ?? []
                },
                SavePanelAction { name, types in
                    target.window?.window.savePanel(name: name, types: types)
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

    /// Reaches the app from the closures its quit holds, which are made before it exists.
    @MainActor
    private final class Win32ApplicationOwner {
        weak var application: Win32DesktopApplication?
    }

    /// The system's file dialogs, over a window.
    @MainActor
    enum Win32FileDialogs {
        /// Shows a file dialog over the window `handle`, which runs its own message loop until
        /// the user answers.
        static func show(
            over handle: UnsafeMutableRawPointer, save: Bool, multiple: Bool, types: [String],
            name: String
        ) -> [String] {
            let suffixes = types.map { $0.hasPrefix(".") ? String($0.dropFirst()) : $0 }
            let filterName = suffixes.map { "*.\($0)" }.joined(separator: ", ")
            var paths: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
            let count = withCStrings(suffixes) { pointers in
                spar_file_dialog(
                    handle, save ? 1 : 0, multiple ? 1 : 0, pointers, Int32(suffixes.count),
                    filterName, name, &paths)
            }
            guard count > 0, let paths else {
                if count < 0 {
                    StandardError.write("[Spar] error: \(String(cString: spar_wv2_error()))\n")
                }
                return []
            }
            defer { spar_free_strings(paths, count) }
            return (0..<Int(count)).compactMap { paths[$0].map { String(cString: $0) } }
        }
    }
#endif
