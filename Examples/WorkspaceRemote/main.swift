// Field Stations as a desktop app with nothing of Workspace's own code: its window shows
// Workspace from a Spar server, such as `swift run WorkspaceServer` (docs/server.md).
//
//   swift run WorkspaceRemote [--server <url>]
//   swift run WorkspaceRemote --spawn-server
//
// With `--spawn-server` the app starts the WorkspaceServer next to it as a child process, on a
// free port and with a secret of its own, and shows that server (docs/server.md, "A server the
// app starts"). `--spawn-server --check` starts the child, asks it for its page, stops it, and
// exits without opening a window.

import Foundation
import SparUI

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Writes a diagnostic to standard error.
func report(_ text: String) {
    try? FileHandle.standardError.write(contentsOf: Data(text.utf8))
}

/// The server a `--spawn-server` app started: a child process of the app's own.
@MainActor
final class ChildServer {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private var process: Process?
    private var input: Pipe?

    /// How long the server gets to say where it listens.
    nonisolated private static let startLimit = Duration.seconds(30)

    /// Starts the server and returns its address once it answers.
    ///
    /// The child's standard input is a pipe that this process holds, and the child runs with
    /// `--exit-with-parent`, so it ends when the pipe closes, as it does when this process dies
    /// by any means. The secret goes in its environment, not on its command line, where every
    /// process on the machine could read it.
    func start(secret: String) async throws -> URL {
        stop()
        guard let executable = Bundle.main.executableURL else {
            throw Failure("this app doesn't know where its own executable is")
        }
        #if os(Windows)
            let name = "WorkspaceServer.exe"
        #else
            let name = "WorkspaceServer"
        #endif
        let server = executable.deletingLastPathComponent().appendingPathComponent(name)
        guard FileManager.default.isExecutableFile(atPath: server.path) else {
            throw Failure(
                "\(name) isn't next to this app; build it with swift build --product WorkspaceServer"
            )
        }

        let child = Process()
        child.executableURL = server
        // Port 0 takes any free port, so there's no race for one; the server says which.
        child.arguments = ["--port", "0", "--exit-with-parent"]
        var environment = ProcessInfo.processInfo.environment
        environment["SPAR_DESKTOP_SECRET"] = secret
        child.environment = environment
        let stdin = Pipe()
        let stderr = Pipe()
        child.standardInput = stdin
        child.standardError = stderr
        // A line the server writes on standard error ends with where it listens, such as
        // `[Spar] serving on [IPv4]127.0.0.1/127.0.0.1:52301`; keep passing the rest on.
        let lines = AsyncStream<String> { continuation in
            stderr.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                    return
                }
                try? FileHandle.standardError.write(contentsOf: data)
                continuation.yield(String(decoding: data, as: UTF8.self))
            }
        }
        try child.run()
        process = child
        input = stdin

        do {
            let address = try await Self.address(from: lines)
            try await Self.waitUntilAnswering(address)
            return address
        } catch {
            stop()
            throw error
        }
    }

    /// Ends the server: closing its standard input is the signal it waits for, and it gets a
    /// moment to finish before it's ended.
    func stop() {
        guard let child = process else { return }
        process = nil
        try? input?.fileHandleForWriting.close()
        input = nil
        Task {
            for _ in 0..<40 where child.isRunning {
                try? await Task.sleep(for: .milliseconds(50))
            }
            if child.isRunning {
                child.terminate()
            }
        }
    }

    /// Closes the server's input and waits, up to `seconds`, for it to end on its own; its exit
    /// status, or `nil` when it was still running.
    func stopAndWait(seconds: Double) async -> Int32? {
        guard let child = process else { return nil }
        process = nil
        try? input?.fileHandleForWriting.close()
        input = nil
        let deadline = Date().addingTimeInterval(seconds)
        while child.isRunning, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if child.isRunning {
            child.terminate()
            return nil
        }
        return child.terminationStatus
    }

    /// The loopback address in the server's report, or why there isn't one in time.
    nonisolated private static func address(from lines: AsyncStream<String>) async throws -> URL {
        try await withThrowingTaskGroup(of: URL.self) { group in
            group.addTask {
                var text = ""
                for await chunk in lines {
                    text += chunk
                    if let port = port(in: text), let url = URL(string: "http://127.0.0.1:\(port)/")
                    {
                        return url
                    }
                }
                throw Failure("the server ended before it said where it listens:\n\(text)")
            }
            group.addTask {
                try await Task.sleep(for: startLimit)
                throw Failure("the server didn't start within \(startLimit)")
            }
            defer { group.cancelAll() }
            guard let url = try await group.next() else {
                throw Failure("the server didn't start")
            }
            return url
        }
    }

    /// The port in a `serving on` line.
    nonisolated private static func port(in text: String) -> Int? {
        for line in text.split(whereSeparator: \.isNewline) where line.contains("serving on") {
            if let colon = line.lastIndex(of: ":"),
                let port = Int(
                    line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            {
                return port
            }
        }
        return nil
    }

    /// Waits, a bounded time, until the server accepts a request for its page.
    nonisolated private static func waitUntilAnswering(_ address: URL) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if let (_, response) = try? await URLSession.shared.data(from: address),
                (response as? HTTPURLResponse)?.statusCode == 200
            {
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure("the server at \(address) didn't answer")
    }
}

let arguments = CommandLine.arguments

if arguments.contains("--spawn-server") {
    let child = ChildServer()
    if arguments.contains("--check") {
        // Starts the child as the app does, asks for its page, and checks it ends with its
        // parent's pipe.
        do {
            let address = try await child.start(secret: UUID().uuidString)
            print("WorkspaceRemote: the server answers at \(address)")
            guard let status = await child.stopAndWait(seconds: 10) else {
                report("WorkspaceRemote: the server didn't end when its input closed\n")
                exit(1)
            }
            print("WorkspaceRemote: the server ended with status \(status)")
            exit(status)
        } catch {
            report("WorkspaceRemote: \(error.localizedDescription)\n")
            exit(1)
        }
    }
    RemoteApp.run(
        name: "Field Stations",
        server: { secret in try await child.start(secret: secret) },
        onQuit: { child.stop() })
}

let address = arguments.firstIndex(of: "--server").flatMap { index in
    arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
}
guard let server = URL(string: address ?? "http://127.0.0.1:8080/") else {
    print("WorkspaceRemote: \(address ?? "") isn't a URL")
    exit(1)
}
RemoteApp.run(name: "Field Stations", server: server)
