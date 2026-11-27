import SparCore

/// An app's scenes, flattened: its window groups in order, and where its commands come from.
@MainActor
package struct SceneContents {
    package var windowGroups: [any WindowGroupProtocol] = []
    /// Each builds its commands again when called, so menus can follow the app's state.
    package var commandSources: [@MainActor () -> any Commands] = []
    /// Whether the browser shows the app's menu bar, from `.browserMenuBar(_:)`.
    package var browserMenuBar: Visibility = .automatic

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
