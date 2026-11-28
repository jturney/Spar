// Workspace with its Swift on a server: each browser that opens the page gets a session of its
// own (docs/server.md).
//
//   swift run WorkspaceServer [--port <n>] [--reconnect-window <seconds>]

import SparServer
import WorkspaceCore

/// The number after an option, if it's there.
func option(_ name: String) -> Int? {
    let arguments = CommandLine.arguments
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else {
        return nil
    }
    return Int(arguments[index + 1])
}

SparServer.run(
    WorkspaceApp.self,
    configuration: .init(
        port: option("--port") ?? 8080,
        reconnectWindow: .seconds(option("--reconnect-window") ?? 60)))
