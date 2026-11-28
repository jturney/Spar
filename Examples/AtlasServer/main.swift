// Atlas with its Swift on a server, and the Stamps extension's helper there too (docs/server.md).
//
//   swift run AtlasServer [--port <n>] [--extensions <folder>]
//
// `--extensions` names a folder of signed extension bundles with the publisher's key beside
// them as `extensions.pub`, as `scripts/server-extensions.sh` makes it.

import AtlasCore
import Foundation
import SparServer

/// The value after an option, if it's there.
func option(_ name: String) -> String? {
    let arguments = CommandLine.arguments
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else {
        return nil
    }
    return arguments[index + 1]
}

let extensions = option("--extensions").map { path in
    let folder = URL(fileURLWithPath: path, isDirectory: true)
    let key = try? String(
        contentsOf: folder.appendingPathComponent("extensions.pub"), encoding: .utf8)
    return ServerExtensions(folder: folder, publicKey: key ?? "")
}

SparServer.run(
    AtlasApp.self,
    configuration: .init(
        port: option("--port").flatMap { Int($0) } ?? 8080, extensions: extensions))
