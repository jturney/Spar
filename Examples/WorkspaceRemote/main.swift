// Field Stations as a desktop app with nothing of Workspace's own code: its window shows
// Workspace from a Spar server, such as `swift run WorkspaceServer` (docs/server.md).
//
//   swift run WorkspaceRemote [--server <url>]

import Foundation
import SparUI

let arguments = CommandLine.arguments
let address = arguments.firstIndex(of: "--server").flatMap { index in
    arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
}
guard let server = URL(string: address ?? "http://127.0.0.1:8080/") else {
    print("WorkspaceRemote: \(address ?? "") isn't a URL")
    exit(1)
}
RemoteApp.run(name: "Field Stations", server: server)
