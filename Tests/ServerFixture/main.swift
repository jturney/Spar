// A small app on a Spar server whose authentication and limits the server tests set, so they
// can try what a client may and may not do (Renderer/server-test/).
//
//   ServerFixture --port <n> [--reconnect-window <s>] [--rate <n>] [--burst <n>]
//       [--sessions-per-user <n>] [--sessions <n>] [--idle <s>] [--memory <bytes>]
//       [--message-size <bytes>] [--file-rate <bytes>] [--open-files <n>]
//       [--reauthenticate <s>] [--signed-out <file>]
//       [--allowed-origin <origin>] [--extensions <folder>] [--open]
//       [--trusted-proxy <address or range>]... [--forwarded-header <name>]
//       [--settings-directory <folder>]
//       [--require-address <address>] [--desktop-secret <secret>] [--exit-with-parent]
//
// The user is the `fixture-user` cookie, refused without one, or if the file named by
// `--signed-out` lists them; `--open` admits everyone as anonymous, as a server without a hook.
// `--require-address` makes the hook refuse a client whose resolved address is another.
// `--desktop-secret` and `--exit-with-parent` set the configuration's fields of those names, as a
// desktop app that starts its own server does; a real app never puts the secret on a command line.
//
// For a desktop app showing it (Renderer/browser/server-desktop.spec.ts), it has a Fixture menu
// whose commands change a model every window shares and follow the frontmost window, and a group
// of note windows that the main window opens by number and each note closes itself.
//
// It remembers a word with `AppStorage`, which `--settings-directory` keeps in a file per user
// (Renderer/server-test/security.test.ts).
//
// Its files (Renderer/browser/server-files.spec.ts) open and save through the page: a file opened
// is read 4 bytes at a time, so even a short one takes many reads.

import Foundation
import SparApp
import SparServer

/// What every window of a session shares: one per session, since each is a process.
@MainActor
@Observable
final class FixtureModel {
    var shared = 0
}

extension FixtureModel {
    static let current = FixtureModel()
}

/// Which window is frontmost, as its views publish it for the menu bar.
struct FixtureWindowKey: FocusedValueKey {
    typealias Value = String
}

extension FocusedValues {
    var fixtureWindow: String? {
        get { self[FixtureWindowKey.self] }
        set { self[FixtureWindowKey.self] = newValue }
    }
}

struct FixtureCommands: Commands {
    @FocusedValue(\.fixtureWindow) private var window

    var body: some Commands {
        CommandMenu("Fixture") {
            Button("Add One") { FixtureModel.current.shared += 1 }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("Frontmost: \(window ?? "none")") {}
                .disabled(window == nil)
        }
    }
}

struct NoteView: View {
    let number: Int
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 8) {
            Text("Note \(number)")
            Text("Shared \(FixtureModel.current.shared)")
            Button("Close note") { dismissWindow() }
        }
        .focusedSceneValue(\.fixtureWindow, "Note \(number)")
    }
}

struct FixtureFiles: View {
    @Environment(\.openFiles) private var openFiles
    @Environment(\.saveFile) private var saveFile
    @State private var opened = "Nothing opened"
    @State private var saved = "Nothing saved"

    var body: some View {
        VStack(spacing: 8) {
            Button("Open file") { Task { await open() } }
            Text(opened)
            Button("Save file") { Task { await save() } }
            Text(saved)
        }
    }

    private func open() async {
        guard let file = await openFiles(types: ["txt"]).first else {
            opened = "Nothing opened"
            return
        }
        var bytes: [UInt8] = []
        do {
            for try await chunk in file.bytes(chunkSize: 4) {
                bytes += chunk
            }
            opened = "Opened \(file.name): \(String(decoding: bytes, as: UTF8.self))"
        } catch {
            opened = "\(file.name) couldn't be read: \(error)"
        }
    }

    private func save() async {
        guard let destination = await saveFile(suggestedName: "Notes.txt", types: ["txt"]) else {
            saved = "Nothing saved"
            return
        }
        do {
            for piece in ["one ", "two ", "three"] {
                try await destination.write(Array(piece.utf8))
            }
            try await destination.finish()
            saved = "Saved \(destination.name)"
        } catch {
            saved = "\(destination.name) couldn't be saved: \(error)"
        }
    }
}

/// Links the session opens through its page or its desktop app.
struct FixtureLinks: View {
    @Environment(\.openURL) private var openURL
    @State private var result = "No link opened"

    private static let links = [
        ("Help address", "https://docs.example/help"),
        ("Mail address", "mailto:help@docs.example"),
        ("File address", "file:///etc/hosts"),
        ("Custom address", "slack://open"),
    ]

    private static func address(_ text: String) -> URL {
        URL(string: text) ?? URL(fileURLWithPath: "/")
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Self.links, id: \.0) { title, address in
                Button(title) {
                    guard let url = URL(string: address) else { return }
                    Task {
                        let opened = await openURL(url)
                        result = "\(address) opened: \(opened)"
                    }
                }
            }
            // Anchors the browser, or the desktop shell, opens itself.
            Link("Help link", destination: Self.address("https://docs.example/help"))
            Link("Sign-in link", destination: Self.address("https://login.example/start"))
            Link("File link", destination: Self.address("file:///etc/hosts"))
            Text(result)
        }
    }
}

extension AppStorageKey where Value == String {
    static let fixtureWord = AppStorageKey("fixture.word", default: "nothing")
}

/// A word the session remembers between sessions of the same signed-in user.
struct FixtureWord: View {
    @AppStorage(.fixtureWord) private var word

    var body: some View {
        VStack(spacing: 8) {
            Button("Remember apple") { word = "apple" }
            Button("Remember pear") { word = "pear" }
            Text("Remembered \(word)")
        }
    }
}

struct FixtureView: View {
    @Environment(\.serverSession) private var session
    @Environment(\.openWindow) private var openWindow
    @State private var count = 0

    var body: some View {
        VStack(spacing: 8) {
            Image("fixture-mark.png", label: "Fixture mark", scale: 2)
            Text("Signed in as \(session?.user.name ?? session?.user.id ?? "nobody")")
            Text("Session \(ServerSession.current?.id ?? "none")")
            Text("Client \(session?.client.rawValue ?? "none")")
            Text("Address \(session?.remoteAddress ?? "none")")
            Button("Count \(count)") { count += 1 }
            Button("Sign out") {
                if let session { session.endSessions(of: session.user.id) }
            }
            Text("Shared \(FixtureModel.current.shared)")
            Button("Open note 1") { openWindow(value: 1) }
            Button("Open note 2") { openWindow(value: 2) }
            FixtureFiles()
            FixtureLinks()
            FixtureWord()
        }
        .focusedSceneValue(\.fixtureWindow, "Main")
    }
}

struct FixtureApp: App {
    #if DEBUG
        static let assetsSource: String? = #filePath
    #endif

    var body: some Scene {
        WindowGroup("Fixture") { FixtureView() }
            .commands { FixtureCommands() }
        WindowGroup("Note", for: Int.self) { number in NoteView(number: number) }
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
limits.fileBytesPerSecond = number("--file-rate") ?? limits.fileBytesPerSecond
limits.openFiles = number("--open-files") ?? limits.openFiles

let signedOut = value("--signed-out")
let requiredAddress = value("--require-address")
let authenticate: SparServer.Authenticate = { request in
    guard let id = request.cookies["fixture-user"], !id.isEmpty else { return nil }
    if let requiredAddress, request.remoteAddress != requiredAddress { return nil }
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

let trustedProxies = arguments.indices.compactMap { index in
    arguments[index] == "--trusted-proxy" && arguments.indices.contains(index + 1)
        ? arguments[index + 1] : nil
}
let forwardedHeader: SparServer.ForwardedHeader =
    value("--forwarded-header")?.lowercased() == "forwarded" ? .forwarded : .xForwardedFor

// `--parent-exit-hook` writes a marker to standard error; `--parent-exit-hook-slow` sleeps
// well past the 5 seconds the server allows. `--parent-exit-marker <file>` makes the hook write
// the file instead, for a test that closes the server's standard error.
func writeToStandardError(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

let parentExitHook: (@Sendable () async -> Void)? =
    arguments.contains("--parent-exit-hook-slow")
    ? { @Sendable in
        writeToStandardError("hook started")
        try? await Task.sleep(for: .seconds(30))
        writeToStandardError("hook finished")
    }
    : value("--parent-exit-marker").map { path in
        { @Sendable in try? Data("hook ran\n".utf8).write(to: URL(fileURLWithPath: path)) }
    }
        ?? (arguments.contains("--parent-exit-hook")
            ? { @Sendable in writeToStandardError("hook ran") } : nil)

SparServer.run(
    FixtureApp.self,
    configuration: .init(
        port: number("--port") ?? 8090,
        reconnectWindow: .seconds(number("--reconnect-window") ?? 60),
        allowedOrigins: value("--allowed-origin").map { [$0] } ?? [],
        trustedProxies: trustedProxies,
        forwardedHeader: forwardedHeader,
        authenticate: arguments.contains("--open") ? nil : authenticate,
        reauthenticateEvery: number("--reauthenticate").map { .seconds($0) },
        limits: limits,
        extensions: extensions,
        desktopSecret: value("--desktop-secret"),
        exitWithParent: arguments.contains("--exit-with-parent"),
        onParentExit: parentExitHook,
        settingsDirectory: value("--settings-directory").map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }))
