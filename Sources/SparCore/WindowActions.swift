/// Opens a window, from ``EnvironmentValues/openWindow``.
///
/// ```swift
/// @Environment(\.openWindow) private var openWindow
/// ...
/// Button("Open") { openWindow(value: record.id) }
/// ```
///
/// On desktop, it opens a window of the matching ``WindowGroup``, or brings that window to the
/// front if it is already open. The browser has one window, so there it reports a warning and
/// does nothing.
public struct OpenWindowAction: Sendable {
    package let handler: @MainActor @Sendable (_ id: String?, _ value: AnyHashable?) -> Void

    package init(handler: @escaping @MainActor @Sendable (String?, AnyHashable?) -> Void) {
        self.handler = handler
    }

    /// Opens a window of the group with this id.
    @MainActor public func callAsFunction(id: String) {
        handler(id, nil)
    }

    /// Opens the window for a value, in the group whose windows show values of its type.
    @MainActor public func callAsFunction<Value: Hashable & Codable & Sendable>(value: Value) {
        handler(nil, AnyHashable(value))
    }
}

/// Closes the window a view is in, from ``EnvironmentValues/dismissWindow``.
public struct DismissWindowAction: Sendable {
    package let handler: @MainActor @Sendable () -> Void

    package init(handler: @escaping @MainActor @Sendable () -> Void) {
        self.handler = handler
    }

    /// Closes the window.
    @MainActor public func callAsFunction() {
        handler()
    }
}

/// Asks the user to choose files to open, from ``EnvironmentValues/openPanel``.
///
/// On desktop, it shows the system's open panel attached to the view's window and returns the
/// chosen files' paths, or none if the user cancels. The browser doesn't support it yet; there it
/// reports a warning and returns none.
public struct OpenPanelAction: Sendable {
    package let handler:
        @MainActor @Sendable (_ types: [String], _ allowsMultiple: Bool) async -> [String]

    package init(
        handler: @escaping @MainActor @Sendable ([String], Bool) async -> [String]
    ) {
        self.handler = handler
    }

    /// Asks for files.
    ///
    /// - Parameters:
    ///   - types: The file name extensions allowed, such as `"json"`; empty allows any file.
    ///   - allowsMultiple: Whether the user can choose more than one file.
    /// - Returns: The chosen files' paths.
    @MainActor public func callAsFunction(
        types: [String] = [], allowsMultiple: Bool = false
    ) async -> [String] {
        await handler(types, allowsMultiple)
    }
}

/// Asks the user where to save a file, from ``EnvironmentValues/savePanel``.
///
/// On desktop, it shows the system's save panel attached to the view's window and returns the
/// chosen path, or `nil` if the user cancels. The browser doesn't support it yet; there it
/// reports a warning and returns `nil`.
public struct SavePanelAction: Sendable {
    package let handler: @MainActor @Sendable (_ name: String, _ types: [String]) async -> String?

    package init(handler: @escaping @MainActor @Sendable (String, [String]) async -> String?) {
        self.handler = handler
    }

    /// Asks where to save.
    ///
    /// - Parameters:
    ///   - suggestedName: The file name to start with.
    ///   - types: The file name extensions allowed; empty allows any.
    /// - Returns: The chosen path.
    @MainActor public func callAsFunction(
        suggestedName: String = "", types: [String] = []
    ) async -> String? {
        await handler(suggestedName, types)
    }
}

/// Quits the app, from ``EnvironmentValues/quit``.
///
/// ```swift
/// @Environment(\.quit) private var quit
/// ...
/// Button("Quit") { quit() }
/// ```
///
/// It runs the same quit as the Quit command and Command-Q do: the app's pages are told they're
/// leaving, the app's quit handlers run against their deadlines, and then the app ends. It's for
/// any app's own Quit button, and the only way out of an app that has a ``MenuBarExtra`` and no
/// windows, which has no menu bar. On the macOS, Windows and Linux desktops it works; the browser
/// has nothing to quit, so there it reports a warning and does nothing.
public struct QuitAction: Sendable {
    package let handler: @MainActor @Sendable () -> Void

    package init(handler: @escaping @MainActor @Sendable () -> Void) {
        self.handler = handler
    }

    /// Starts the quit. A quit already running isn't started again.
    @MainActor public func callAsFunction() {
        handler()
    }
}

/// Opens the app's settings window, from ``EnvironmentValues/openSettings``.
///
/// ```swift
/// @Environment(\.openSettings) private var openSettings
/// ...
/// Button("Settings") { openSettings() }
/// ```
///
/// On desktop, it opens the window of the app's ``Settings`` scene, or brings it to the front if
/// it is already open. An app with no `Settings` scene gets a warning, once, and nothing opens;
/// the browser and a server's sessions have no settings window, so there it reports a warning
/// and does nothing.
public struct OpenSettingsAction: Sendable {
    package let handler: @MainActor @Sendable () -> Void

    package init(handler: @escaping @MainActor @Sendable () -> Void) {
        self.handler = handler
    }

    /// Opens the settings window.
    @MainActor public func callAsFunction() {
        handler()
    }

    /// Whether the warning for an app with no settings has been given in this process.
    @MainActor package static var warnedOfMissingSettings = false

    /// Says once, through `emit`, that the app has no ``Settings`` scene to open.
    @MainActor package static func warnOfMissingSettings(
        emit: (String) -> Void = { print($0) }
    ) {
        guard !warnedOfMissingSettings else { return }
        warnedOfMissingSettings = true
        emit("[Spar] warning: openSettings() does nothing: the app has no Settings scene")
    }
}

private func unsupported(_ what: String) {
    print("[Spar] warning: \(what) isn't available on this platform")
}

private struct OpenWindowKey: EnvironmentKey {
    static let defaultValue = OpenWindowAction { _, _ in unsupported("opening a window") }
}

private struct DismissWindowKey: EnvironmentKey {
    static let defaultValue = DismissWindowAction { unsupported("closing a window") }
}

private struct OpenPanelKey: EnvironmentKey {
    static let defaultValue = OpenPanelAction { _, _ in
        unsupported("the open panel")
        return []
    }
}

private struct SavePanelKey: EnvironmentKey {
    static let defaultValue = SavePanelAction { _, _ in
        unsupported("the save panel")
        return nil
    }
}

private struct OpenSettingsKey: EnvironmentKey {
    static let defaultValue = OpenSettingsAction { unsupported("the settings window") }
}

private struct QuitKey: EnvironmentKey {
    static let defaultValue = QuitAction { unsupported("quitting") }
}

extension EnvironmentValues {
    /// Quits the app; see ``QuitAction``.
    public var quit: QuitAction {
        get { self[QuitKey.self] }
        set { self[QuitKey.self] = newValue }
    }

    /// Opens the settings window; see ``OpenSettingsAction``.
    public package(set) var openSettings: OpenSettingsAction {
        get { self[OpenSettingsKey.self] }
        set { self[OpenSettingsKey.self] = newValue }
    }

    /// Opens windows; see ``OpenWindowAction``.
    public var openWindow: OpenWindowAction {
        get { self[OpenWindowKey.self] }
        set { self[OpenWindowKey.self] = newValue }
    }

    /// Closes the window a view is in; see ``DismissWindowAction``.
    public var dismissWindow: DismissWindowAction {
        get { self[DismissWindowKey.self] }
        set { self[DismissWindowKey.self] = newValue }
    }

    /// Asks for files to open; see ``OpenPanelAction``.
    public var openPanel: OpenPanelAction {
        get { self[OpenPanelKey.self] }
        set { self[OpenPanelKey.self] = newValue }
    }

    /// Asks where to save a file; see ``SavePanelAction``.
    public var savePanel: SavePanelAction {
        get { self[SavePanelKey.self] }
        set { self[SavePanelKey.self] = newValue }
    }
}
