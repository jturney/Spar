// A small app on a Spar server whose authentication and limits the server tests set, so they
// can try what a client may and may not do (Renderer/server-test/).
//
//   ServerFixture --port <n> [--reconnect-window <s>] [--rate <n>] [--burst <n>]
//       [--sessions-per-user <n>] [--sessions <n>] [--idle <s>] [--memory <bytes>]
//       [--message-size <bytes>] [--reauthenticate <s>] [--signed-out <file>]
//       [--allowed-origin <origin>] [--extensions <folder>] [--open]
//
// The user is the `fixture-user` cookie, refused without one, or if the file named by
// `--signed-out` lists them; `--open` admits everyone as anonymous, as a server without a hook.

import Foundation
import SparApp
import SparServer

struct FixtureView: View {
    @Environment(\.serverSession) private var session
    @State private var count = 0

    var body: some View {
        VStack(spacing: 8) {
            Text("Signed in as \(session?.user.name ?? session?.user.id ?? "nobody")")
            Text("Session \(ServerSession.current?.id ?? "none")")
            Text("Client \(session?.client.rawValue ?? "none")")
            Button("Count \(count)") { count += 1 }
            Button("Sign out") {
                if let session { session.endSessions(of: session.user.id) }
            }
        }
    }
}

struct FixtureApp: App {
    var body: some Scene {
        WindowGroup("Fixture") { FixtureView() }
    }
}

let arguments = CommandLine.arguments

func value(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else {
        return nil
    }
    return arguments[index + 1]
}

func number(_ name: String) -> Int? { value(name).flatMap { Int($0) } }

var limits = SparServer.Limits()
limits.messagesPerSecond = number("--rate") ?? limits.messagesPerSecond
limits.messageBurst = number("--burst") ?? limits.messageBurst
limits.sessionsPerUser = number("--sessions-per-user") ?? limits.sessionsPerUser
limits.sessions = number("--sessions") ?? limits.sessions
limits.idleTime = number("--idle").map { .seconds($0) } ?? limits.idleTime
limits.memoryPerSession = number("--memory") ?? limits.memoryPerSession
limits.messageSize = number("--message-size") ?? limits.messageSize

let signedOut = value("--signed-out")
let authenticate: SparServer.Authenticate = { request in
    guard let id = request.cookies["fixture-user"], !id.isEmpty else { return nil }
    if let signedOut,
        let list = try? String(contentsOfFile: signedOut, encoding: .utf8),
        list.split(separator: "\n").contains(Substring(id))
    {
        return nil
    }
    return ServerUser(id: id, name: id.capitalized)
}

let extensions = value("--extensions").map { path in
    let folder = URL(fileURLWithPath: path, isDirectory: true)
    let key = try? String(
        contentsOf: folder.appendingPathComponent("extensions.pub"), encoding: .utf8)
    return ServerExtensions(folder: folder, publicKey: key ?? "")
}

SparServer.run(
    FixtureApp.self,
    configuration: .init(
        port: number("--port") ?? 8090,
        reconnectWindow: .seconds(number("--reconnect-window") ?? 60),
        allowedOrigins: value("--allowed-origin").map { [$0] } ?? [],
        authenticate: arguments.contains("--open") ? nil : authenticate,
        reauthenticateEvery: number("--reauthenticate").map { .seconds($0) },
        limits: limits,
        extensions: extensions))
