#if os(macOS)
    import AppKit
    import Observation
    import SparCore
    import SparNative
    import SparRuntime
    import UniformTypeIdentifiers

    /// A Spar app on macOS: its window groups, its open windows, and its menu bar.
    ///
    /// Each window is a ``DesktopHost`` of its own, with its own runtime; windows share state
    /// through the app's models. The first window group without a value type opens at launch;
    /// the others open through ``EnvironmentValues/openWindow``. Each ``MenuBarExtra`` the app
    /// declares is an item in the status bar, with a popover that holds a page of its own. A
    /// `RemoteWindowGroup` adds windows on a Spar server's page beside the app's own
    /// (`RemoteGroup`), and the menu bar follows the kind of window that is key.
    @MainActor
    public final class DesktopApplication {
        /// The running app, kept alive for as long as it runs.
        private static var running: DesktopApplication?

        package let scenes: SceneContents
        package let menuBar: MenuBar
        package let keyWindow = KeyWindowValues()
        package private(set) var windows: [DesktopWindow] = []
        /// The menu bar items now in the status bar, by their place in the app's scenes.
        package private(set) var menuBarItems: [Int: MenuBarExtraItem] = [:]
        /// The windows of the app's `RemoteWindowGroup`, if it has one.
        package private(set) var remote: RemoteGroup?
        /// Whether windows appear on screen; tests keep them offscreen.
        package let showsWindows: Bool
        fileprivate let appAssets: AppAssets?
        /// Makes the surface of a menu bar item: the system's status bar, or, while windows are
        /// kept offscreen, one that shows nothing on the screen. Tests replace it.
        package var makeStatusItem: @MainActor () -> any StatusItemSurface
        /// How the app quits, whether the Quit command, the last window or a view asks.
        package let quitCoordinator: QuitCoordinator
        /// Answers AppKit's question whether to terminate, once the quit has run; tests watch it
        /// instead.
        package var replyToTerminate: @MainActor (Bool) -> Void = {
            NSApplication.shared.reply(toApplicationShouldTerminate: $0)
        }
        /// Asks AppKit to quit, as Command-Q does; tests watch it instead.
        package var terminate: @MainActor () -> Void = { NSApplication.shared.terminate(nil) }
        /// What a view's ``EnvironmentValues/quit`` does.
        package var quitAction: QuitAction {
            QuitAction { [weak self] in self?.terminate() }
        }
        /// What a view's ``EnvironmentValues/openSettings`` does.
        package var openSettingsAction: OpenSettingsAction {
            OpenSettingsAction { [weak self] in self?.openSettings() }
        }
        package let delegate = ApplicationDelegate()
        private var signalSources: [DispatchSourceSignal] = []
        /// The plugin modules the app uses, registered by each window's runtime.
        package let plugins: [any FrameworkPlugin.Type]
        /// The extensions every window's page can use, one helper each for the whole app.
        package let extensions: DesktopExtensions
        /// Opens the URLs the app's views ask for; tests replace its `launch` to watch it instead.
        package let openURL = OpenURLService.system()

        /// Creates the app's state without running it.
        ///
        /// - Parameters:
        ///   - name: The app's name, for its menu.
        ///   - showsWindows: Whether windows appear on screen; tests keep them offscreen.
        ///   - plugins: The plugin modules the app uses.
        ///   - extensions: The extensions its pages can use; by default, those in the app's
        ///     `Contents/PlugIns` and in `~/Library/Application Support/<name>/Extensions`,
        ///     signed by the app's own team.
        ///   - appAssets: The app's `Assets` folder, where the menu bar items' images are.
        ///   - scene: The app's scenes.
        package init(
            name: String, showsWindows: Bool = true, plugins: [any FrameworkPlugin.Type] = [],
            extensions: DesktopExtensions? = nil, appAssets: AppAssets? = AppAssets.discover(),
            scene: any Scene
        ) {
            self.plugins = plugins
            self.extensions = extensions ?? Self.defaultExtensions(name: name)
            self.appAssets = appAssets
            scenes = SceneContents(scene)
            // The menu's and the coordinator's closures reach the app through a box, set once it
            // exists.
            let owner = Owner()
            var openSettings: (@MainActor () -> Void)?
            if scenes.settings != nil {
                openSettings = { owner.application?.openSettings() }
            }
            menuBar = MenuBar(
                appName: name, commandSources: scenes.commandSources, keyWindow: keyWindow,
                openSettings: openSettings)
            self.showsWindows = showsWindows
            if showsWindows {
                makeStatusItem = { SystemStatusItem() }
            } else {
                makeStatusItem = { HiddenStatusItem() }
            }
            quitCoordinator = QuitCoordinator(
                handlers: scenes.quitHandlers.map {
                    QuitHandler(timeout: $0.timeout, action: $0.action)
                },
                // The remote windows' pages leave first, so their sessions end before the
                // handlers stop what serves them.
                leave: { done in
                    guard let remote = owner.application?.remote else { return done() }
                    remote.leaveForQuit(then: done)
                },
                quit: { owner.application?.replyToTerminate(true) })
            owner.application = self
            delegate.application = self
            if let group = scenes.remoteGroup {
                remote = RemoteGroup(
                    name: name, scene: group, defaultSize: scenes.remoteDefaultSize,
                    application: self)
            }
            if scenes.ignoredSettingsCount > 0 {
                report("an app has one Settings scene; the others are ignored")
            }
            if scenes.ignoredRemoteGroupCount > 0 {
                report("an app has one RemoteWindowGroup; the others are ignored")
            }
        }

        /// The open windows other than the settings window, which doesn't keep the app alive.
        package var nonSettingsWindows: [DesktopWindow] { windows.filter { !$0.isSettings } }

        /// Whether a window that keeps the app alive is open: one of its own other than the
        /// settings window, or a remote one.
        package var hasOpenWindows: Bool {
            !nonSettingsWindows.isEmpty || !(remote?.windows.windows.isEmpty ?? true)
        }

        /// The settings window, while it's open.
        package var settingsWindow: DesktopWindow? { windows.first { $0.isSettings } }

        /// The activation policy an app with these scenes runs under: with no window group it
        /// has no windows to show, so no Dock icon and no app menu, and with windows it's an
        /// ordinary app.
        package var activationPolicy: NSApplication.ActivationPolicy {
            scenes.windowGroups.isEmpty && remote == nil && !scenes.menuBarExtras.isEmpty
                ? .accessory : .regular
        }

        /// Whether any menu bar item is in the status bar now.
        package var hasInsertedMenuBarExtra: Bool { !menuBarItems.isEmpty }

        /// Runs an app until the user quits. Doesn't return.
        public static func run(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            _ makeScene: @escaping @MainActor () -> any Scene
        ) {
            run(name: name, plugins: plugins, prepare: { _ in }, makeScene)
        }

        /// Runs an app until the user quits, calling `prepare` with it before its first window
        /// opens. Doesn't return.
        package static func run(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            prepare: @MainActor (DesktopApplication) -> Void,
            _ makeScene: @escaping @MainActor () -> any Scene
        ) {
            let application = NSApplication.shared
            let desktop = DesktopApplication(name: name, plugins: plugins, scene: makeScene())
            prepare(desktop)
            application.setActivationPolicy(desktop.activationPolicy)
            application.delegate = desktop.delegate
            running = desktop
            desktop.menuBar.install(in: application)
            desktop.handleSignals()
            desktop.openInitialWindow()
            desktop.syncMenuBarExtras()
            application.activate()
            application.run()
        }

        /// Quits on SIGTERM and SIGINT as Quit does, through ``terminate``, so the app's quit
        /// handlers run; a second one while the quit runs ends the app at once.
        package func handleSignals() {
            for number in [SIGTERM, SIGINT] {
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
                source.setEventHandler { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.quitCoordinator.signalled(number) { [weak self] in
                            self?.terminateOutsideTheMainQueue()
                        }
                    }
                }
                source.resume()
                signalSources.append(source)
            }
        }

        /// Calls ``terminate`` from the run loop, not from the main queue's callout that the
        /// signal source's handler runs in: `terminate:` answers `.terminateLater` by running a
        /// nested loop until the quit replies, and a nested loop can't drain the main queue
        /// while it is inside one of its callouts.
        private func terminateOutsideTheMainQueue() {
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.terminate() }
            }
        }

        /// Stops handling SIGTERM and SIGINT, which end the process again; for tests.
        package func stopHandlingSignals() {
            for source in signalSources {
                source.cancel()
            }
            signalSources = []
            signal(SIGTERM, SIG_DFL)
            signal(SIGINT, SIG_DFL)
        }

        /// Opens the first window group without a value type, or the remote group's first window
        /// when no such group comes before it, which returns `nil`.
        @discardableResult
        package func openInitialWindow() -> DesktopWindow? {
            if let remote, scenes.remoteGroupOpensAtLaunch {
                menuBar.showsSession = true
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
        package func open(id: String?, value: AnyHashable?) -> DesktopWindow? {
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
                if showsWindows {
                    existing.window.makeKeyAndOrderFront(nil)
                }
                return existing
            }
            guard let content = group.makeView(for: value) else {
                report("WindowGroup \(group.groupID) can't show \(String(describing: value))")
                return nil
            }
            let window = DesktopWindow(
                application: self, groupID: group.groupID, title: group.groupTitle,
                size: scenes.defaultSize(for: group.groupID), value: value, content: content,
                autosaves: !windows.contains { !$0.isSettings && $0.groupID == group.groupID })
            windows.append(window)
            window.show(onScreen: showsWindows)
            return window
        }

        /// Opens the settings window, or brings it to the front if it's open; an app with no
        /// `Settings` scene says so, once, and opens nothing.
        @discardableResult
        package func openSettings() -> DesktopWindow? {
            guard let settings = scenes.settings else {
                OpenSettingsAction.warnOfMissingSettings { StandardError.write($0 + "\n") }
                return nil
            }
            if let existing = settingsWindow {
                if showsWindows {
                    existing.window.makeKeyAndOrderFront(nil)
                }
                return existing
            }
            let window = DesktopWindow(
                application: self, groupID: Self.settingsGroupID, title: "Settings",
                size: scenes.settingsWindowSize, value: nil, content: settings.makeSettingsView(),
                autosaves: true, isSettings: true)
            windows.append(window)
            window.show(onScreen: showsWindows)
            return window
        }

        /// The id the settings window saves its frame under: `Spar settings`.
        package static let settingsGroupID = "settings"

        /// Puts each menu bar item in the status bar while its `isInserted` is true, and takes it
        /// out while it's false, and follows the app's state from then on.
        ///
        /// An app left with no window and no item has nothing to show and nothing to quit it by,
        /// so it quits, as it does when the last window closes.
        package func syncMenuBarExtras() {
            var removed = false
            for (index, extra) in scenes.menuBarExtras.enumerated() {
                let inserted = withObservationTracking {
                    extra.extraIsInserted
                } onChange: { [weak self] in
                    Task { @MainActor in self?.syncMenuBarExtras() }
                }
                if inserted, menuBarItems[index] == nil {
                    menuBarItems[index] = MenuBarExtraItem(
                        extra: extra, surface: makeStatusItem(), application: self,
                        assets: appAssets)
                } else if !inserted, let item = menuBarItems.removeValue(forKey: index) {
                    item.remove()
                    removed = true
                }
            }
            if removed && !hasOpenWindows && !hasInsertedMenuBarExtra {
                terminate()
            }
        }

        fileprivate func didClose(_ window: DesktopWindow) {
            window.host.detachExtensions()
            windows.removeAll { $0 === window }
            closeSettingsIfAlone()
        }

        /// A remote window closed: with none left, the bar is the app's own again.
        func remoteWindowClosed() {
            if remote?.windows.windows.isEmpty ?? true {
                menuBar.showsSession = false
            }
            closeSettingsIfAlone()
        }

        /// The settings window doesn't keep the app alive: with the last other window gone,
        /// remote ones included, and no menu bar item to keep the app running, it closes too,
        /// and AppKit, finding no window left, quits.
        private func closeSettingsIfAlone() {
            if !hasOpenWindows, !hasInsertedMenuBarExtra {
                settingsWindow?.close()
            }
        }

        /// Runs the menu item titled `title`, as the user choosing it does; `false` when there's
        /// no such item, or it's disabled.
        package func choose(_ title: String) -> Bool {
            menuBar.choose(title)
        }

        /// The app's extensions: shipped in its bundle, or installed later, and signed by its
        /// own team.
        private static func defaultExtensions(name: String) -> DesktopExtensions {
            var directories = [Bundle.main.builtInPlugInsURL].compactMap { $0 }
            if let support = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first {
                directories.append(
                    support.appendingPathComponent(name).appendingPathComponent("Extensions"))
            }
            let team = DesktopExtensions.teamOfThisProcess()
            return DesktopExtensions(
                directories: directories,
                requirement: team.map {
                    "anchor apple generic and certificate leaf[subject.OU] = \"\($0)\""
                },
                noRequirementReason:
                    "this app isn't signed by a team, so it can't check extensions",
                report: { level, message in
                    let label = level == .error ? "error" : "warning"
                    StandardError.write("[Spar] \(label): \(message)\n")
                })
        }

        private func report(_ message: String) {
            Self.writeWarning("[Spar] warning: \(message)\n")
        }

        /// Where the app's warnings go: standard error; tests replace it to read them.
        package static var writeWarning: @MainActor (String) -> Void = { StandardError.write($0) }
    }

    /// One open window: an `NSWindow` holding a ``DesktopHost``.
    @MainActor
    package final class DesktopWindow: NSObject, NSWindowDelegate {
        package let window: NSWindow
        package let host: DesktopHost
        package let groupID: String
        package let value: AnyHashable?
        /// Whether this is the app's settings window.
        package let isSettings: Bool
        private let groupTitle: String
        /// The title bar's strip, above the web view, which moves the window.
        private let titleBar = TitleBarStrip()
        /// What this window's views publish with `.focusedSceneValue`.
        package let focusedValues = FocusedValueStore()
        private weak var application: DesktopApplication?

        /// The name a group's first window saves its frame under.
        package static func autosaveName(for groupID: String) -> String { "Spar \(groupID)" }

        /// - Parameter size: The size, the first time; a saved frame, restored below, wins.
        fileprivate init(
            application: DesktopApplication, groupID: String, title: String, size: Size,
            value: AnyHashable?, content: any View, autosaves: Bool, isSettings: Bool = false
        ) {
            self.application = application
            self.groupID = groupID
            groupTitle = title
            self.value = value
            self.isSettings = isSettings
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            let actions = WindowEnvironment()
            let focusedValues = focusedValues
            host = DesktopHost(
                focusedValues: focusedValues, plugins: application.plugins,
                extensions: application.extensions, appAssets: application.appAssets,
                openURL: application.openURL
            ) {
                withWindowEnvironment(
                    content, actions.values, openURL: application.openURL,
                    quit: application.quitAction, openSettings: application.openSettingsAction)
            }
            super.init()

            window.title = title
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            // The window's content is vibrancy, behind a web view with no background of its own:
            // the page is opaque except where it's clear, as in a split view's sidebar.
            // Both start at the window's content size, so installing them can't resize the window.
            let vibrancy = NSVisualEffectView(
                frame: window.contentRect(forFrameRect: window.frame))
            vibrancy.material = .sidebar
            vibrancy.blendingMode = .behindWindow
            vibrancy.state = .followsWindowActiveState
            host.webView.frame = vibrancy.bounds
            host.webView.autoresizingMask = [.width, .height]
            vibrancy.addSubview(host.webView)
            titleBar.autoresizingMask = [.width, .minYMargin]
            vibrancy.addSubview(titleBar)
            window.contentView = vibrancy
            host.clearBackground()
            window.delegate = self
            window.center()
            if autosaves {
                // Restores the frame saved for this group, if there is one.
                window.setFrameAutosaveName(Self.autosaveName(for: groupID))
            }
            actions.bind(to: self, application: application)
            observeTitle()
        }

        fileprivate func show(onScreen: Bool) {
            fitTitleBar()
            host.load()
            if onScreen {
                window.makeKeyAndOrderFront(nil)
            }
        }

        package func close() {
            window.close()
        }

        /// Tells the page how tall the title bar is, and fits the strip that moves the window to
        /// it.
        private func fitTitleBar() {
            let height = window.frame.height - window.contentLayoutRect.height
            host.setSafeAreaTop(height)
            titleBar.fit(height: height)
        }

        package func windowWillClose(_ notification: Notification) {
            resignKey()
            application?.didClose(self)
        }

        package func windowDidBecomeKey(_ notification: Notification) {
            // The app's own menus own the bar while one of its windows is key.
            application?.menuBar.showsSession = false
            application?.keyWindow.store = focusedValues
            application?.keyWindow.history = host.navigationHistory
            application?.keyWindow.layoutOverlay = host.layoutOverlay
            #if DEBUG
                application?.keyWindow.graphInspector = { [weak host] in host?.graphInspector }
            #endif
        }

        package func windowDidResignKey(_ notification: Notification) {
            resignKey()
        }

        private func resignKey() {
            if application?.keyWindow.store === focusedValues {
                application?.keyWindow.store = nil
                application?.keyWindow.history = nil
                application?.keyWindow.layoutOverlay = nil
                #if DEBUG
                    application?.keyWindow.graphInspector = nil
                #endif
            }
        }

        /// Titles the window from its top screen's `.navigationTitle`, or its group's title.
        private func observeTitle() {
            let store = focusedValues
            let title = withObservationTracking {
                store.values.navigationTitle
            } onChange: { [weak self] in
                Task { @MainActor in self?.observeTitle() }
            }
            window.title = title ?? groupTitle
        }

        package func windowDidResize(_ notification: Notification) {
            fitTitleBar()
        }

        fileprivate func openPanel(types: [String], allowsMultiple: Bool) async -> [String] {
            await FilePanels.open(over: window, types: types, allowsMultiple: allowsMultiple)
        }

        fileprivate func savePanel(name: String, types: [String]) async -> String? {
            await FilePanels.save(over: window, name: name, types: types)
        }
    }

    /// The system's panels for choosing files, as sheets over a window.
    @MainActor
    enum FilePanels {
        /// Asks for files to open; none when the user cancels.
        static func open(over window: NSWindow, types: [String], allowsMultiple: Bool) async
            -> [String]
        {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = allowsMultiple
            if !types.isEmpty {
                panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
            }
            let response = await panel.beginSheetModal(for: window)
            return response == .OK ? panel.urls.map(\.path) : []
        }

        /// Asks for files to open in a panel of its own, for a page that has no window.
        static func openStandalone(types: [String], allowsMultiple: Bool) async -> [String] {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = allowsMultiple
            if !types.isEmpty {
                panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
            }
            let response = await showStandalone(panel)
            return response == .OK ? panel.urls.map(\.path) : []
        }

        /// Asks where to save in a panel of its own; `nil` when the user cancels.
        static func saveStandalone(name: String, types: [String]) async -> String? {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            if !types.isEmpty {
                panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
            }
            let response = await showStandalone(panel)
            return response == .OK ? panel.url?.path : nil
        }

        /// Shows a panel over nothing. An accessory app isn't frontmost, and a panel behind the
        /// other apps' windows can't be answered, so the app comes forward first.
        private static func showStandalone(_ panel: NSSavePanel) async
            -> NSApplication.ModalResponse
        {
            NSApplication.shared.activate()
            return await withCheckedContinuation { continuation in
                panel.begin { continuation.resume(returning: $0) }
            }
        }

        /// Asks where to save; `nil` when the user cancels.
        static func save(over window: NSWindow, name: String, types: [String]) async -> String? {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            if !types.isEmpty {
                panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
            }
            let response = await panel.beginSheetModal(for: window)
            return response == .OK ? panel.url?.path : nil
        }
    }

    /// The window actions a window's views see in their environment. The actions are bound to
    /// the window after it exists, so they hold it weakly.
    @MainActor
    private struct WindowEnvironment {
        private final class Target {
            weak var window: DesktopWindow?
            weak var application: DesktopApplication?
        }

        private let target = Target()

        func bind(to window: DesktopWindow, application: DesktopApplication) {
            target.window = window
            target.application = application
        }

        var values: (OpenWindowAction, DismissWindowAction, OpenPanelAction, SavePanelAction) {
            let target = target
            return (
                OpenWindowAction { id, value in target.application?.open(id: id, value: value) },
                DismissWindowAction { target.window?.close() },
                OpenPanelAction { types, allowsMultiple in
                    await target.window?.openPanel(types: types, allowsMultiple: allowsMultiple)
                        ?? []
                },
                SavePanelAction { name, types in
                    await target.window?.savePanel(name: name, types: types)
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
    private final class Owner {
        weak var application: DesktopApplication?
    }

    /// Ends the app when its last window closes, unless a menu bar item is in the status bar, and
    /// runs every quit through the app's ``QuitCoordinator``.
    @MainActor
    package final class ApplicationDelegate: NSObject, NSApplicationDelegate {
        weak var application: DesktopApplication?

        /// The settings window doesn't keep the app alive, so only the other windows count, the
        /// remote ones included.
        package func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication)
            -> Bool
        {
            guard let application else { return true }
            return !application.hasOpenWindows && !application.hasInsertedMenuBarExtra
        }

        /// Starts the quit, which answers once it has run.
        package func applicationShouldTerminate(_ sender: NSApplication)
            -> NSApplication.TerminateReply
        {
            guard let application else { return .terminateNow }
            application.quitCoordinator.requestQuit()
            return .terminateLater
        }
    }
#endif
