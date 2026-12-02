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

        /// Runs an app until the user quits. Doesn't return.
        public static func run(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            _ makeScene: @escaping @MainActor () -> any Scene
        ) -> Never {
            let desktop = Win32DesktopApplication(
                name: name, plugins: plugins,
                placements: WindowPlacements(
                    file: WindowPlacements.localAppDataFile(appName: name)),
                userData: Win32AppWindow.userDataFolder(appName: name), scene: makeScene())
            desktop.onLastWindowClosed = { spar_win_quit(0) }
            running = desktop
            guard desktop.openInitialWindow() != nil else { exit(1) }
            exit(MainLoop.run())
        }
    }

    /// A Spar app on Windows: its window groups, its open windows, and its menu bar.
    ///
    /// Each window has its own page and runtime; windows share state through the app's models.
    /// The first window group without a value type opens at launch; the others open through
    /// ``EnvironmentValues/openWindow``.
    @MainActor
    package final class Win32DesktopApplication {
        package let name: String
        package let scenes: SceneContents
        package private(set) var windows: [Win32DesktopWindow] = []
        package let plugins: [any FrameworkPlugin.Type]
        /// Each group's first window's saved placement.
        package let placements: WindowPlacements
        /// Where WebView2 keeps the app's profile.
        package let userData: URL
        /// The extensions every window's page can use, one helper each for the whole app.
        package let extensions: DesktopExtensions
        /// Opens the URLs the app's views ask for; tests replace its `launch` to watch it instead.
        package let openURL = OpenURLService.system()
        /// Called when the app's last window has closed; the app quits.
        package var onLastWindowClosed: @MainActor () -> Void = {}

        package init(
            name: String, plugins: [any FrameworkPlugin.Type] = [],
            placements: WindowPlacements, userData: URL, extensions: DesktopExtensions? = nil,
            scene: any Scene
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
                        FileHandle.standardError.write(Data("[Spar] \(label): \(message)\n".utf8))
                    })
            scenes = SceneContents(scene)
        }

        /// The window that's active, or the newest when none is.
        package var activeWindow: Win32DesktopWindow? {
            windows.first { $0.window.isActive } ?? windows.last
        }

        /// Opens the first window group without a value type.
        @discardableResult
        package func openInitialWindow() -> Win32DesktopWindow? {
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
            let window = Win32DesktopWindow(
                application: self, group: group, value: value, content: content,
                autosaves: !windows.contains { $0.groupID == group.groupID })
            windows.append(window)
            return window
        }

        fileprivate func didClose(_ window: Win32DesktopWindow) {
            windows.removeAll { $0 === window }
            if windows.isEmpty {
                onLastWindowClosed()
            }
        }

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
                for open in windows {
                    open.close()
                }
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
            FileHandle.standardError.write(Data("[Spar] warning: \(message)\n".utf8))
        }
    }

    /// One window of a ``Win32DesktopApplication``: its group, the value it shows, and its
    /// ``Win32AppWindow``.
    @MainActor
    package final class Win32DesktopWindow {
        package let window: Win32AppWindow
        package let groupID: String
        package let value: AnyHashable?
        private let groupTitle: String
        /// What the window's menu bar reads: its focused values, history and tools.
        package let menuBarValues: KeyWindowValues

        fileprivate init(
            application: Win32DesktopApplication, group: any WindowGroupProtocol,
            value: AnyHashable?, content: any View, autosaves: Bool
        ) {
            groupID = group.groupID
            groupTitle = group.groupTitle
            self.value = value
            let actions = WindowEnvironment()
            let groupID = group.groupID
            // The window's menu bar, drawn in its page: Windows' classic menu bar can't follow
            // dark mode. It reads this window's focused values, history and tools.
            let menuBarValues = KeyWindowValues()
            self.menuBarValues = menuBarValues
            let menuBar = CommandsMenuBar(
                appName: application.name, commandSources: application.scenes.commandSources,
                platform: .windows, keyWindow: menuBarValues,
                performStandard: { [weak application] command in
                    if let window = actions.window {
                        application?.perform(command, in: window)
                    }
                })
            let window = Win32AppWindow(
                title: group.groupTitle, plugins: application.plugins,
                extensions: application.extensions, userData: application.userData,
                placement: autosaves ? application.placements[groupID] : nil,
                size: application.scenes.defaultSize(for: groupID),
                root: withMenuBar(
                    menuBar,
                    withWindowEnvironment(content, actions.values, openURL: application.openURL)))
            self.window = window
            actions.bind(to: self, application: application)
            window.becomeKey(of: menuBarValues)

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
            placement: SavedWindowPlacement? = nil, size: Size? = nil, root: any View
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
                    makeRoot: { root }),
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
            ) -> Int = { context, _, message, wparam, _, _ in
                // Every message also goes on to Windows' default handling: the shim starts each
                // one unhandled, and nothing here replaces what Windows does.
                let number = Int(bitPattern: context)
                return MainActor.assumeIsolated {
                    guard let window = windows[number] else { return 0 }
                    switch message {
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
                    return 0
                }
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
                    FileHandle.standardError.write(
                        Data("[Spar] error: \(String(cString: spar_wv2_error()))\n".utf8))
                }
                return []
            }
            defer { spar_free_strings(paths, count) }
            return (0..<Int(count)).compactMap { paths[$0].map { String(cString: $0) } }
        }
    }
#endif
