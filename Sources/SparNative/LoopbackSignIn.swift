// Signing in through the default browser, where the system has no authentication session: a
// listener on the loopback address that takes the one callback the sign-in page sends the user
// back with (docs/desktop.md, "Signing in to a server").

#if !os(WASI)
    import Foundation

    #if canImport(Darwin)
        import Darwin
    #elseif canImport(Glibc)
        import Glibc
    #elseif canImport(Musl)
        import Musl
    #elseif os(Windows)
        import WinSDK
    #endif

    /// How the loopback listener answers a request, with no socket: the one it takes as the
    /// callback, and the ones it turns away.
    package enum LoopbackCallback {
        /// What to write back, and the callback it carried, if it was one.
        package struct Answer: Equatable, Sendable {
            package var response: Data
            package var callback: URL?
        }

        /// The path the sign-in page sends the user back to.
        package static let path = "/spar-callback"

        /// The answer to a request whose head is `head`, for a listener on `port`: the callback
        /// only for `GET /spar-callback` with `Host: 127.0.0.1:<port>`; anything else is a 404,
        /// so a page in the browser can't use the listener, and a DNS name that points at the
        /// loopback address isn't one.
        package static func answer(head: String, port: UInt16) -> Answer {
            let lines = head.components(separatedBy: "\r\n")
            let request = (lines.first ?? "").split(
                separator: " ", omittingEmptySubsequences: false)
            let hosts = lines.dropFirst().compactMap { line -> String? in
                guard let colon = line.firstIndex(of: ":"),
                    line[..<colon].lowercased() == "host"
                else { return nil }
                return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            guard request.count == 3, request[0] == "GET", request[2].hasPrefix("HTTP/1."),
                hosts.count == 1, hosts[0].lowercased() == "127.0.0.1:\(port)"
            else { return Answer(response: notFound, callback: nil) }
            let target = String(request[1])
            let query = target.firstIndex(of: "?").map {
                String(target[target.index(after: $0)...])
            }
            let route = target.firstIndex(of: "?").map { String(target[..<$0]) } ?? target
            guard route == path, !target.contains("#"),
                let url = URL(
                    string: "http://127.0.0.1:\(port)\(path)" + (query.map { "?\($0)" } ?? ""))
            else { return Answer(response: notFound, callback: nil) }
            let declined =
                (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                .contains { $0.name == "error" }
            return Answer(
                response: page(
                    declined
                        ? "The sign-in wasn't completed. You can close this tab."
                        : "You're signed in. You can close this tab."),
                callback: url)
        }

        private static let notFound = Data(
            ("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n"
                + "Cache-Control: no-store\r\n\r\n").utf8)

        private static func page(_ message: String) -> Data {
            let body = """
                <!doctype html><html lang="en"><head><meta charset="utf-8"><title>Signed in</title>\
                <meta name="viewport" content="width=device-width, initial-scale=1"><style>\
                body{font-family:system-ui,sans-serif;margin:0;min-height:100vh;display:flex;\
                align-items:center;justify-content:center;text-align:center;padding:24px}</style>\
                </head><body><p>\(message)</p></body></html>
                """
            let head =
                "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
                + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n"
                + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n"
                + "X-Content-Type-Options: nosniff\r\n"
                + "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\n\r\n"
            return Data((head + body).utf8)
        }
    }

    /// A listener on `127.0.0.1`, on a port the system chose, that takes one callback.
    ///
    /// It binds only the loopback address, answers only the callback request
    /// (``LoopbackCallback``), and stops after the first callback or when told to. It reads each
    /// connection for at most 2 seconds and 8 KiB, so a browser's idle pre-connection, or
    /// anything else that connects, doesn't hold the callback up.
    package final class LoopbackListener: @unchecked Sendable {
        /// Why it can't listen.
        package struct Failure: Error, CustomStringConvertible {
            package let description = "No loopback port is available to take the sign-in."
        }

        /// The port it listens on.
        package let port: UInt16
        private let handle: LoopbackSocket.Handle
        private let lock = NSLock()
        private var isStopped = false
        private var isClosed = false

        package init() throws {
            guard let (handle, port) = LoopbackSocket.listen() else { throw Failure() }
            self.handle = handle
            self.port = port
        }

        deinit {
            stop()
        }

        /// Starts taking connections on a thread of its own; `onCallback` runs there, once, with
        /// the callback, and the listener has stopped by then.
        package func start(onCallback: @escaping @Sendable (URL) -> Void) {
            let thread = Thread { [self] in
                serve(onCallback)
            }
            thread.name = "Spar sign-in listener"
            thread.start()
        }

        /// Stops listening, and drops the connections it holds.
        package func stop() {
            lock.withLock { isStopped = true }
            // A listener that was never started closes here; a started one closes as its thread ends.
            closeIfIdle()
        }

        private var stopped: Bool { lock.withLock { isStopped } }

        private var isServing = false

        private func closeIfIdle() {
            lock.withLock {
                guard !isServing, !isClosed else { return }
                isClosed = true
                LoopbackSocket.close(handle)
            }
        }

        private struct Connection {
            let handle: LoopbackSocket.Handle
            let deadline: Date
            var bytes: [UInt8] = []
        }

        private func serve(_ onCallback: @Sendable (URL) -> Void) {
            // A listener that was stopped before its thread ran is closed: its handle may be
            // another descriptor's by now.
            let proceeds = lock.withLock { () -> Bool in
                guard !isClosed else { return false }
                isServing = true
                return true
            }
            guard proceeds else { return }
            var connections: [Connection] = []
            var callback: URL?
            defer {
                for connection in connections { LoopbackSocket.close(connection.handle) }
                lock.withLock {
                    isServing = false
                    if !isClosed {
                        isClosed = true
                        LoopbackSocket.close(handle)
                    }
                }
                if let callback { onCallback(callback) }
            }
            while !stopped, callback == nil {
                if connections.count < 16, let accepted = LoopbackSocket.accept(handle) {
                    connections.append(
                        Connection(handle: accepted, deadline: Date().addingTimeInterval(2)))
                }
                var index = 0
                while index < connections.count, callback == nil {
                    var connection = connections[index]
                    var done = false
                    switch LoopbackSocket.receive(connection.handle) {
                    case .data(let bytes):
                        connection.bytes += bytes
                        if let end = Self.headEnd(in: connection.bytes) {
                            let head = String(decoding: connection.bytes[..<end], as: UTF8.self)
                            let answer = LoopbackCallback.answer(head: head, port: port)
                            LoopbackSocket.send(connection.handle, Array(answer.response))
                            callback = answer.callback
                            done = true
                        } else if connection.bytes.count > 8192 {
                            done = true
                        }
                    case .closed:
                        done = true
                    case .idle:
                        done = Date() > connection.deadline
                    }
                    if done {
                        LoopbackSocket.close(connection.handle)
                        connections.remove(at: index)
                    } else {
                        connections[index] = connection
                        index += 1
                    }
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        /// Where a request's head ends: before its blank line.
        private static func headEnd(in bytes: [UInt8]) -> Int? {
            guard bytes.count >= 4 else { return nil }
            for index in 0...(bytes.count - 4)
            where bytes[index] == 13 && bytes[index + 1] == 10 && bytes[index + 2] == 13
                && bytes[index + 3] == 10
            {
                return index
            }
            return nil
        }
    }

    /// The system's sockets, as far as a loopback listener needs them: non-blocking, on `127.0.0.1`.
    enum LoopbackSocket {
        #if os(Windows)
            typealias Handle = SOCKET
            static let invalid = INVALID_SOCKET
        #else
            typealias Handle = Int32
            static let invalid: Int32 = -1
        #endif

        enum Received {
            case data([UInt8])
            case idle
            case closed
        }

        #if os(Windows)
            private static let started: Bool = {
                var data = WSADATA()
                return WSAStartup(0x0202, &data) == 0
            }()

            /// A non-blocking listener on `127.0.0.1`, on a port the system chose.
            static func listen() -> (Handle, UInt16)? {
                guard started else { return nil }
                let handle = socket(2, 1, 6)
                guard handle != invalid else { return nil }
                var address = sockaddr_in()
                address.sin_family = ADDRESS_FAMILY(2)
                address.sin_port = 0
                address.sin_addr.S_un.S_addr = 0x0100_007F
                let size = Int32(MemoryLayout<sockaddr_in>.size)
                let bound = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(handle, $0, size) }
                }
                var mode: u_long = 1
                guard bound == 0, WinSDK.listen(handle, 8) == 0,
                    ioctlsocket(handle, Int32(bitPattern: 0x8004_667E), &mode) == 0
                else {
                    closesocket(handle)
                    return nil
                }
                var named = sockaddr_in()
                var length = size
                let result = withUnsafeMutablePointer(to: &named) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getsockname(handle, $0, &length)
                    }
                }
                guard result == 0 else {
                    closesocket(handle)
                    return nil
                }
                return (handle, UInt16(bigEndian: named.sin_port))
            }

            static func accept(_ listener: Handle) -> Handle? {
                let handle = WinSDK.accept(listener, nil, nil)
                guard handle != invalid else { return nil }
                var mode: u_long = 1
                guard ioctlsocket(handle, Int32(bitPattern: 0x8004_667E), &mode) == 0 else {
                    closesocket(handle)
                    return nil
                }
                return handle
            }

            static func receive(_ handle: Handle) -> Received {
                var buffer = [CChar](repeating: 0, count: 2048)
                let count = recv(handle, &buffer, Int32(buffer.count), 0)
                if count > 0 { return .data(buffer[..<Int(count)].map { UInt8(bitPattern: $0) }) }
                if count == 0 { return .closed }
                return WSAGetLastError() == 10035 ? .idle : .closed
            }

            static func send(_ handle: Handle, _ bytes: [UInt8]) {
                var sent = 0
                var attempts = 0
                while sent < bytes.count, attempts < 500 {
                    let chunk = bytes[sent...].map { CChar(bitPattern: $0) }
                    let count = WinSDK.send(handle, chunk, Int32(chunk.count), 0)
                    if count > 0 {
                        sent += Int(count)
                    } else if count < 0, WSAGetLastError() == 10035 {
                        attempts += 1
                        Thread.sleep(forTimeInterval: 0.002)
                    } else {
                        return
                    }
                }
            }

            static func close(_ handle: Handle) {
                closesocket(handle)
            }
        #else
            /// A non-blocking listener on `127.0.0.1`, on a port the system chose.
            static func listen() -> (Handle, UInt16)? {
                #if canImport(Glibc) || canImport(Musl)
                    let type = Int32(SOCK_STREAM.rawValue)
                #else
                    let type = SOCK_STREAM
                #endif
                let handle = socket(AF_INET, type, 0)
                guard handle != invalid else { return nil }
                var address = sockaddr_in()
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = 0
                address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
                #if canImport(Darwin)
                    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                #endif
                let size = socklen_t(MemoryLayout<sockaddr_in>.size)
                let bound = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(handle, $0, size) }
                }
                guard bound == 0, Self.listenOn(handle), makeNonBlocking(handle) else {
                    close(handle)
                    return nil
                }
                var named = sockaddr_in()
                var length = size
                let result = withUnsafeMutablePointer(to: &named) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getsockname(handle, $0, &length)
                    }
                }
                guard result == 0 else {
                    close(handle)
                    return nil
                }
                return (handle, UInt16(bigEndian: named.sin_port))
            }

            private static func listenOn(_ handle: Handle) -> Bool {
                #if canImport(Darwin)
                    Darwin.listen(handle, 8) == 0
                #elseif canImport(Glibc)
                    Glibc.listen(handle, 8) == 0
                #else
                    Musl.listen(handle, 8) == 0
                #endif
            }

            private static func makeNonBlocking(_ handle: Handle) -> Bool {
                let flags = fcntl(handle, F_GETFL)
                return flags >= 0 && fcntl(handle, F_SETFL, flags | O_NONBLOCK) == 0
            }

            static func accept(_ listener: Handle) -> Handle? {
                let handle = Self.acceptOn(listener)
                guard handle != invalid else { return nil }
                #if canImport(Darwin)
                    var one: Int32 = 1
                    setsockopt(
                        handle, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                #endif
                guard makeNonBlocking(handle) else {
                    close(handle)
                    return nil
                }
                return handle
            }

            private static func acceptOn(_ listener: Handle) -> Handle {
                #if canImport(Darwin)
                    Darwin.accept(listener, nil, nil)
                #elseif canImport(Glibc)
                    Glibc.accept(listener, nil, nil)
                #else
                    Musl.accept(listener, nil, nil)
                #endif
            }

            static func receive(_ handle: Handle) -> Received {
                var buffer = [UInt8](repeating: 0, count: 2048)
                let count = recv(handle, &buffer, buffer.count, 0)
                if count > 0 { return .data(Array(buffer[..<count])) }
                if count == 0 { return .closed }
                return errno == EWOULDBLOCK || errno == EAGAIN || errno == EINTR ? .idle : .closed
            }

            static func send(_ handle: Handle, _ bytes: [UInt8]) {
                #if canImport(Darwin)
                    let flags: Int32 = 0
                #else
                    let flags = Int32(MSG_NOSIGNAL)
                #endif
                var sent = 0
                var attempts = 0
                while sent < bytes.count, attempts < 500 {
                    let count = bytes[sent...].withUnsafeBytes {
                        Self.sendOn(handle, $0.baseAddress, $0.count, flags)
                    }
                    if count > 0 {
                        sent += count
                    } else if count < 0, errno == EWOULDBLOCK || errno == EAGAIN || errno == EINTR {
                        attempts += 1
                        Thread.sleep(forTimeInterval: 0.002)
                    } else {
                        return
                    }
                }
            }

            private static func sendOn(
                _ handle: Handle, _ bytes: UnsafeRawPointer?, _ count: Int, _ flags: Int32
            ) -> Int {
                #if canImport(Darwin)
                    Darwin.send(handle, bytes, count, flags)
                #elseif canImport(Glibc)
                    Glibc.send(handle, bytes, count, flags)
                #else
                    Musl.send(handle, bytes, count, flags)
                #endif
            }

            static func close(_ handle: Handle) {
                #if canImport(Darwin)
                    _ = Darwin.close(handle)
                #elseif canImport(Glibc)
                    _ = Glibc.close(handle)
                #else
                    _ = Musl.close(handle)
                #endif
            }
        #endif
    }

    /// The default browser signing a window in, with a loopback listener for the callback: how the
    /// Linux and Windows hosts do it.
    @MainActor
    package final class LoopbackSignInSession: RemoteSignInSession {
        package let redirectURI: String
        private let listener: LoopbackListener
        private let open: @MainActor (URL) async -> Bool
        private var startURL: URL?
        private var continuation: CheckedContinuation<RemoteSignInResult, Never>?
        private var result: RemoteSignInResult?

        /// - Parameter open: Hands an address to the user's default browser, and says whether it
        ///   took it: the host's `openURL`, which tests replace to answer the callback.
        package init(open: @escaping @MainActor (URL) async -> Bool) throws {
            listener = try LoopbackListener()
            redirectURI = "http://127.0.0.1:\(listener.port)\(LoopbackCallback.path)"
            self.open = open
        }

        deinit {
            listener.stop()
        }

        package func run(_ url: URL) async -> RemoteSignInResult {
            startURL = url
            listener.start { [weak self] callback in
                Task { @MainActor in self?.finish(.callback(callback)) }
            }
            if !(await open(url)) {
                finish(.failed("The default browser couldn't be opened."))
            }
            if let result { return result }
            return await withCheckedContinuation { continuation = $0 }
        }

        package func cancel() {
            finish(.cancelled)
        }

        package func bringForward() {
            guard result == nil, let startURL else { return }
            let open = self.open
            Task { _ = await open(startURL) }
        }

        private func finish(_ result: RemoteSignInResult) {
            guard self.result == nil else { return }
            self.result = result
            listener.stop()
            continuation?.resume(returning: result)
            continuation = nil
        }
    }
#endif
