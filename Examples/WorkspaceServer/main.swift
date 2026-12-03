// Workspace with its Swift on a server: each browser that opens the page gets a session of its
// own (docs/server.md).
//
//   swift run WorkspaceServer [--port <n>] [--reconnect-window <seconds>] [--exit-with-parent]
//
// An app that starts this server on its own machine (`WorkspaceRemote --spawn-server`) passes
// `--port 0`, which takes any free port and reports it on standard error, `--exit-with-parent`,
// which ends the server when its standard input closes, and the per-launch secret in the
// environment variable `SPAR_DESKTOP_SECRET`, which every session must then present.

import Foundation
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

let secret = ProcessInfo.processInfo.environment["SPAR_DESKTOP_SECRET"]

SparServer.run(
    WorkspaceApp.self,
    configuration: .init(
        port: option("--port") ?? 8080,
        reconnectWindow: .seconds(option("--reconnect-window") ?? 60),
        desktopSecret: secret?.isEmpty == false ? secret : nil,
        exitWithParent: CommandLine.arguments.contains("--exit-with-parent")))
