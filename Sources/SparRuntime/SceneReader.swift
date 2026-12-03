import SparCore

/// An app's scenes, flattened: its window groups in order, and where its commands come from.
@MainActor
package struct SceneContents {
    package var windowGroups: [any WindowGroupProtocol] = []
    /// Each builds its commands again when called, so menus can follow the app's state.
    package var commandSources: [@MainActor () -> any Commands] = []
    /// The app's menu bar items, in order.
    package var menuBarExtras: [any MenuBarExtraProtocol] = []
    /// Whether the browser shows the app's menu bar, from `.browserMenuBar(_:)`.
    package var browserMenuBar: Visibility = .automatic
    /// The size each group's windows open at the first time, by group id, from
    /// `.defaultSize(width:height:)`.
    package var defaultSizes: [String: Size] = [:]
    /// The app's settings window's content, from its `Settings` scene; the first one, if there
    /// are several.
    package var settings: (any SettingsSceneProtocol)?
    /// How many `Settings` scenes after the first were ignored.
    package var ignoredSettingsCount = 0
    /// The size the settings window opens at the first time, from `.defaultSize(width:height:)`
    /// on its scene.
    package var settingsDefaultSize: Size?
    /// What runs when the app quits, from `.onQuit(timeout:perform:)`: the innermost scene's
    /// first.
    package var quitHandlers: [(timeout: Duration, action: @MainActor () async -> Void)] = []

    /// The size windows open at the first time when their group asks for none.
    package static let standardWindowSize = Size(width: 1000, height: 720)

    /// The size the settings window opens at the first time when its scene asks for none.
    package static let standardSettingsSize = Size(width: 520, height: 420)

    /// Reads a scene and everything inside it.
    package init(_ scene: any Scene) {
        read(scene)
    }

    private mutating func read(_ scene: any Scene) {
        if let tuple = scene as? any TupleSceneProtocol {
            for child in tuple.childScenes {
                read(child)
            }
        } else if let group = scene as? any WindowGroupProtocol {
            windowGroups.append(group)
        } else if let extra = scene as? any MenuBarExtraProtocol {
            menuBarExtras.append(extra)
        } else if let settings = scene as? any SettingsSceneProtocol {
            if self.settings == nil {
                self.settings = settings
            } else {
                ignoredSettingsCount += 1
            }
        } else if let quit = scene as? any OnQuitSceneProtocol {
            read(quit.baseScene)
            quitHandlers.append((timeout: quit.quitTimeout, action: quit.quitAction))
        } else if let sized = scene as? any DefaultSizeSceneProtocol {
            let before = windowGroups.count
            let hadSettings = settings != nil
            read(sized.baseScene)
            let size = sized.defaultWindowSize
            // A size that isn't one, such as zero, leaves the standard size.
            guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite
            else { return }
            // A size nearer a group, read first, wins.
            for group in windowGroups[before...] where defaultSizes[group.groupID] == nil {
                defaultSizes[group.groupID] = size
            }
            if !hadSettings, settings != nil, settingsDefaultSize == nil {
                settingsDefaultSize = size
            }
        } else if let menuBar = scene as? any BrowserMenuBarSceneProtocol {
            browserMenuBar = menuBar.menuBarVisibility
            read(menuBar.baseScene)
        } else if let withCommands = scene as? any CommandsSceneProtocol {
            commandSources.append { withCommands.makeCommands() }
            read(withCommands.baseScene)
        } else if !scene.isPrimitiveScene {
            read(scene.erasedSceneBody)
        }
    }

    /// The size a group's windows open at the first time.
    package func defaultSize(for groupID: String) -> Size {
        defaultSizes[groupID] ?? Self.standardWindowSize
    }

    /// The size the settings window opens at the first time.
    package var settingsWindowSize: Size {
        settingsDefaultSize ?? Self.standardSettingsSize
    }

    /// The group a window opens in: by id, or by the type of the value it shows.
    package func group(id: String?, value: AnyHashable?) -> (any WindowGroupProtocol)? {
        if let id {
            return windowGroups.first { $0.groupID == id }
        }
        guard let value else { return windowGroups.first { $0.groupValueType == nil } }
        let valueType = type(of: value.base)
        return windowGroups.first { $0.groupValueType.map { $0 == valueType } ?? false }
    }
}

/// What a host that shows no settings window says about the app's `Settings` scene.
package enum SettingsSceneWarning {
    /// Whether the warning has been given in this process.
    @MainActor package static var given = false

    /// Says once, through `emit`, that `scenes`' `Settings` is ignored; nothing when it has none,
    /// or has already said so.
    @MainActor package static func warnOnce(
        about scenes: SceneContents, emit: (String) -> Void = { print($0) }
    ) {
        guard scenes.settings != nil, !given else { return }
        given = true
        emit(
            "[Spar] warning: Settings isn't shown in the browser; the app's Settings scene is ignored"
        )
    }
}

/// What a host that shows no menu bar items says about the app's.
package enum MenuBarExtraWarning {
    /// Whether the warning has been given in this process.
    @MainActor package static var given = false

    /// Says once, through `emit`, that `scenes`' menu bar items are ignored; nothing when it has
    /// none, or has already said so.
    @MainActor package static func warnOnce(
        about scenes: SceneContents, emit: (String) -> Void = { print($0) }
    ) {
        guard !scenes.menuBarExtras.isEmpty, !given else { return }
        given = true
        emit(
            "[Spar] warning: MenuBarExtra isn't shown in the browser; the app's menu bar items are ignored"
        )
    }
}
