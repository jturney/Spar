// One request to a route, from its head to its answer: the checks that refuse it before its body
// is read, the body's limit, the handler's task and deadline, and the response, or the file
// streamed from disk.

#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOConcurrencyHelpers
    import NIOCore
    import NIOHTTP1
    import NIOPosix
    import SparNative

    #if canImport(Darwin)
        import Darwin
    #elseif canImport(Glibc)
        import Glibc
    #elseif canImport(Musl)
        import Musl
    #endif

    /// What every connection's routes share: the table, the checks' inputs, the cap on handlers
    /// running at once, and the file reads.
    final class RouteRuntime: Sendable {
        let table: RouteTable
        let fileIO = NonBlockingFileIO(threadPool: NIOSingletons.posixBlockingThreadPool)
        private let registry: SessionRegistry
        private let secret: String?
        private let allowedOrigins: [String]
        private let limit: Int
        private let running = NIOLockedValueBox(0)

        init(
            table: RouteTable, registry: SessionRegistry,
            configuration: SparServer.Configuration
        ) {
            self.table = table
            self.registry = registry
            secret = configuration.desktopSecret
            allowedOrigins = configuration.allowedOrigins
            limit = configuration.limits.routeRequests
        }

        /// Takes one of the handlers' places, or `false` when they are all taken.
        func reserve() -> Bool {
            running.withLockedValue { count in
                guard count < limit else { return false }
                count += 1
                return true
            }
        }

        func release() {
            running.withLockedValue { $0 -= 1 }
        }

        /// Whether a request meets the route's desktop secret rule.
        func satisfiesSecret(_ route: ServerRoute, headers: HTTPHeaders) -> Bool {
            guard route.requiresDesktopSecret, let secret else { return true }
            let request = ServerRequest(
                uri: "/", headers: headers.map { (name: $0.name, value: $0.value) },
                remoteAddress: nil)
            guard let presented = request.cookies[DesktopCookie.name] else { return false }
            return SessionRegistry.isSecret(presented, secret)
        }

        /// Whether a request's origin passes the route's origin rule.
        func satisfiesOrigin(
            _ route: ServerRoute, method: ServerRoute.Method?, headers: HTTPHeaders
        ) -> Bool {
            guard route.originCheck == .unsafeMethods,
                let method, [.post, .put, .patch, .delete].contains(method),
                let origin = headers.first(name: "Origin")
            else { return true }
            return SessionRegistry.permits(
                origin: origin, host: headers.first(name: "Host"), allowed: allowedOrigins)
        }

        func resolveAddress(
            peer: String?, headers: [(name: String, value: String)]
        ) -> ClientAddress.Resolution {
            registry.resolveAddress(peer: peer, headers: headers)
        }
    }

    extension ServerRoute.Method {
        init?(_ method: HTTPMethod) {
            switch method {
            case .GET: self = .get
            case .HEAD: self = .head
            case .POST: self = .post
            case .PUT: self = .put
            case .PATCH: self = .patch
            case .DELETE: self = .delete
            case .OPTIONS: self = .options
            default: return nil
            }
        }
    }

    /// A route's answer, checked and with the server's headers.
    struct ResolvedResponse {
        var status: HTTPResponseStatus
        var headers: HTTPHeaders
        var body: ByteBuffer?
    }

    extension ResolvedResponse {
        /// The headers every answer from the server has, unless it set its own.
        static func addDefaults(to headers: inout HTTPHeaders) {
            if !headers.contains(name: "X-Content-Type-Options") {
                headers.add(name: "X-Content-Type-Options", value: "nosniff")
            }
            if !headers.contains(name: "Referrer-Policy") {
                headers.add(name: "Referrer-Policy", value: "no-referrer")
            }
            if !headers.contains(name: "Cache-Control") {
                headers.add(name: "Cache-Control", value: "no-store")
            }
            if !headers.contains(name: "Content-Security-Policy") {
                headers.add(
                    name: "Content-Security-Policy",
                    value: "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; "
                        + "form-action 'none'")
            }
        }

        /// An answer the server makes itself, with an empty body.
        static func plain(
            _ status: HTTPResponseStatus, extra: [(String, String)] = []
        ) -> ResolvedResponse {
            var headers = HTTPHeaders()
            for (name, value) in extra { headers.add(name: name, value: value) }
            addDefaults(to: &headers)
            return ResolvedResponse(status: status, headers: headers, body: nil)
        }

        /// The answer a handler's response makes, or `nil` if it breaks a rule.
        init?(_ response: RouteResponse) {
            guard (200...599).contains(response.status) else { return nil }
            var headers = HTTPHeaders()
            for (name, value) in response.headers {
                guard RouteHeaders.isName(name), RouteHeaders.isValue(value) else { return nil }
                if RouteHeaders.reserved.contains(name.lowercased()) { continue }
                headers.add(name: name, value: value)
            }
            for cookie in response.cookies {
                headers.add(name: "Set-Cookie", value: cookie.headerValue)
            }
            let hasBody = !response.body.isEmpty && ![204, 304].contains(response.status)
            if hasBody && !headers.contains(name: "Content-Type") {
                headers.add(name: "Content-Type", value: "application/octet-stream")
            }
            Self.addDefaults(to: &headers)
            self.init(
                status: HTTPResponseStatus(statusCode: response.status), headers: headers,
                body: hasBody ? ByteBuffer(bytes: response.body) : nil)
        }
    }

    /// One request to a route. It lives on its connection's event loop, and reaches the handler's
    /// task and back only through loop-bound references.
    final class RouteExchange {
        private enum Phase { case reading, running, streaming, done }

        /// What a handler's task came to.
        private enum Outcome: Sendable {
            case answered(RouteResponse)
            /// The type of the error it threw.
            case failed(String)
        }

        /// An answer decided from the head, to give before the body or after it.
        private struct Refusal {
            var response: ResolvedResponse
            /// Whether the connection must close, since the body will not be read.
            var closes: Bool
        }

        private let head: HTTPRequestHead
        private let uri: String
        private let hit: RouteTable.Hit?
        private let hits: [RouteTable.Hit]
        private let method: ServerRoute.Method?
        private let runtime: RouteRuntime
        private let context: ChannelHandlerContext
        private let hasBody: Bool
        private var phase = Phase.reading
        private var refusal: Refusal?
        private var body = ByteBuffer()
        private var bodyBytes = 0
        private var holdsPlace = false
        private var timer: Scheduled<Void>?
        private var task: Task<Void, Never>?
        private var streamed = 0

        /// A request to a route's path, or `nil` if its path is none of the routes'.
        init?(head: HTTPRequestHead, context: ChannelHandlerContext, runtime: RouteRuntime) {
            guard let path = RequestPath(uri: head.uri) else { return nil }
            let hits = runtime.table.candidates(for: path)
            guard !hits.isEmpty else { return nil }
            self.head = head
            uri = head.uri
            self.hits = hits
            method = ServerRoute.Method(head.method)
            hit = RouteTable.answering(method, among: hits)
            self.runtime = runtime
            self.context = context
            let declared = head.headers.first(name: "Content-Length").flatMap { Int($0) } ?? 0
            hasBody = declared > 0 || head.headers.contains(name: "Transfer-Encoding")
            decide()
        }

        var isDone: Bool { phase == .done }

        // MARK: Deciding from the head

        private func decide() {
            guard let hit else {
                refuse(
                    .plain(.methodNotAllowed, extra: [("Allow", RouteTable.allow(for: hits))]))
                return
            }
            let route = hit.entry.route
            guard runtime.satisfiesSecret(route, headers: head.headers),
                runtime.satisfiesOrigin(route, method: method, headers: head.headers)
            else {
                refuse(.plain(.forbidden))
                return
            }
            let declared = head.headers.first(name: "Content-Length").flatMap { Int($0) } ?? 0
            if declared > route.maxBodySize {
                refuse(.plain(.payloadTooLarge), closes: true)
                return
            }
            guard case .handler = route.kind else { return }
            guard runtime.reserve() else {
                refuse(.plain(.serviceUnavailable))
                return
            }
            holdsPlace = true
            let loop = context.eventLoop
            let bound = NIOLoopBound(self, eventLoop: loop)
            timer = loop.scheduleTask(in: TimeAmount(route.timeout)) {
                bound.value.timedOut()
            }
        }

        /// Answers before the body when there is one, since it won't be read; otherwise at the
        /// request's end.
        private func refuse(_ response: ResolvedResponse, closes: Bool = false) {
            if hasBody || closes {
                write(response, closes: true)
                phase = .done
            } else {
                refusal = Refusal(response: response, closes: false)
            }
        }

        // MARK: The request's parts

        func receive(_ buffer: ByteBuffer) {
            guard phase == .reading, refusal == nil, let hit else { return }
            var buffer = buffer
            bodyBytes += buffer.readableBytes
            if bodyBytes > hit.entry.route.maxBodySize {
                finishReading(with: .plain(.payloadTooLarge), closes: true)
                return
            }
            // A body sent with `GET` or `HEAD` is read, to be counted, and dropped.
            if case .handler = hit.entry.route.kind, method != .get, method != .head {
                body.writeBuffer(&buffer)
            }
        }

        func end() {
            guard phase == .reading else { return }
            if let refusal {
                finishReading(with: refusal.response, closes: refusal.closes)
                return
            }
            guard let hit else { return }
            switch hit.entry.route.kind {
            case .handler(let handler):
                run(handler, hit: hit)
            case .folder:
                serveFile(hit)
            }
        }

        /// The connection ended under the request.
        func abandon() {
            guard phase != .done else { return }
            phase = .done
            timer?.cancel()
            task?.cancel()
            releasePlace()
        }

        private func releasePlace() {
            if holdsPlace {
                holdsPlace = false
                runtime.release()
            }
        }

        private func finishReading(with response: ResolvedResponse, closes: Bool) {
            timer?.cancel()
            releasePlace()
            phase = .done
            write(response, closes: closes)
        }

        // MARK: The handler

        private func run(_ handler: @escaping ServerRoute.Handler, hit: RouteTable.Hit) {
            phase = .running
            let headers = head.headers.map { (name: $0.name, value: $0.value) }
            let resolution = runtime.resolveAddress(
                peer: context.channel.remoteAddress?.ipAddress, headers: headers)
            let request = RouteRequest(
                method: method ?? .get, uri: uri, path: hit.path, pathComponents: hit.components,
                headers: headers, body: Data(body.readableBytesView),
                remoteAddress: resolution.address,
                peerAddress: resolution.peer)
            let loop = context.eventLoop
            let bound = NIOLoopBound(self, eventLoop: loop)
            task = Task {
                let outcome: Outcome
                do {
                    outcome = .answered(try await handler(request))
                } catch {
                    outcome = .failed(String(describing: type(of: error)))
                }
                loop.execute { bound.value.finish(outcome) }
            }
        }

        private func finish(_ outcome: Outcome) {
            guard phase == .running, let hit else { return }
            timer?.cancel()
            releasePlace()
            phase = .done
            let path = hit.entry.route.path
            switch outcome {
            case .answered(let response):
                if let resolved = ResolvedResponse(response) {
                    write(resolved, closes: false)
                } else {
                    StandardError.write("[Spar] route \(path) returned an answer it may not send\n")
                    write(Self.failure(.internalServerError), closes: false)
                }
            case .failed(let type):
                StandardError.write("[Spar] route \(path) failed (\(type))\n")
                write(Self.failure(.internalServerError), closes: false)
            }
        }

        private func timedOut() {
            guard phase == .reading || phase == .running, let hit else { return }
            let unfinished = phase == .reading
            task?.cancel()
            releasePlace()
            phase = .done
            StandardError.write("[Spar] route \(hit.entry.route.path) timed out\n")
            write(Self.failure(.serviceUnavailable), closes: unfinished)
        }

        /// An answer for a handler that didn't give one: a fixed body, and no detail.
        private static func failure(_ status: HTTPResponseStatus) -> ResolvedResponse {
            var response = ResolvedResponse.plain(
                status, extra: [("Content-Type", "text/plain; charset=utf-8")])
            response.body = ByteBuffer(string: status.reasonPhrase)
            return response
        }

        // MARK: Writing

        private func write(_ response: ResolvedResponse, closes: Bool, length: Int? = nil) {
            guard context.channel.isActive else { return }
            var headers = response.headers
            let bodyless = [204, 304].contains(Int(response.status.code))
            if !bodyless {
                headers.replaceOrAdd(
                    name: "Content-Length", value: "\(length ?? response.body?.readableBytes ?? 0)")
            }
            let keepAlive = head.isKeepAlive && !closes
            if !keepAlive {
                headers.replaceOrAdd(name: "Connection", value: "close")
            }
            context.write(
                NIOAny(
                    HTTPServerResponsePart.head(
                        HTTPResponseHead(
                            version: head.version, status: response.status, headers: headers))),
                promise: nil)
            if let body = response.body, head.method != .HEAD, !bodyless {
                context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(body))), promise: nil)
            }
            let written = context.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil)))
            if !keepAlive {
                let channel = context.channel
                written.whenComplete { _ in channel.close(promise: nil) }
            }
        }

        // MARK: Static files

        private func serveFile(_ hit: RouteTable.Hit) {
            guard let folder = hit.entry.folder,
                let file = folder.file(for: hit.components, isIndex: hit.isIndex)
            else {
                finishReading(with: .plain(.notFound), closes: false)
                return
            }
            phase = .streaming
            let loop = context.eventLoop
            let bound = NIOLoopBound(self, eventLoop: loop)
            let path = file.path
            NIOSingletons.posixBlockingThreadPool.runIfActive(eventLoop: loop) {
                try OpenedFile(path: path)
            }.whenComplete { result in
                bound.value.opened(result, file: file, policy: folder.policy)
            }
        }

        private func opened(
            _ result: Result<OpenedFile, any Error>, file: StaticFolder.File, policy: String
        ) {
            guard phase == .streaming else {
                if case .success(let opened) = result { try? opened.handle.close() }
                return
            }
            guard case .success(let opened) = result else {
                phase = .done
                write(.plain(.notFound), closes: false)
                return
            }
            var headers = HTTPHeaders()
            headers.add(name: "Content-Type", value: file.contentType)
            headers.add(name: "ETag", value: opened.etag)
            headers.add(name: "Cache-Control", value: "no-cache")
            headers.add(name: "X-Content-Type-Options", value: "nosniff")
            headers.add(name: "Referrer-Policy", value: "no-referrer")
            headers.add(name: "Content-Security-Policy", value: policy)
            let unchanged = Self.matches(head.headers.first(name: "If-None-Match"), opened.etag)
            if unchanged || head.method == .HEAD {
                try? opened.handle.close()
                phase = .done
                write(
                    ResolvedResponse(
                        status: unchanged ? .notModified : .ok, headers: headers, body: nil),
                    closes: false, length: opened.size)
                return
            }
            headers.add(name: "Content-Length", value: "\(opened.size)")
            if !head.isKeepAlive { headers.add(name: "Connection", value: "close") }
            context.writeAndFlush(
                NIOAny(
                    HTTPServerResponsePart.head(
                        HTTPResponseHead(version: head.version, status: .ok, headers: headers))),
                promise: nil)
            let loop = context.eventLoop
            let bound = NIOLoopBound(self, eventLoop: loop)
            // The next chunk is read once the last has been written to the socket, so a slow
            // client holds one chunk of the file in memory, not the file.
            runtime.fileIO.readChunked(
                fileHandle: opened.handle, byteCount: opened.size, chunkSize: 64 << 10,
                allocator: context.channel.allocator, eventLoop: loop
            ) { chunk in
                let exchange = bound.value
                guard chunk.readableBytes > 0 else { return loop.makeSucceededVoidFuture() }
                exchange.streamed += chunk.readableBytes
                return exchange.context.writeAndFlush(
                    NIOAny(HTTPServerResponsePart.body(.byteBuffer(chunk))))
            }.whenComplete { result in
                try? opened.handle.close()
                bound.value.streamEnded(result, size: opened.size)
            }
        }

        private func streamEnded(_ result: Result<Void, any Error>, size: Int) {
            guard phase == .streaming else { return }
            phase = .done
            // A file that changed under the read, or a client that left, leaves a body shorter
            // than the length the head promised: the connection can only close.
            guard case .success = result, streamed == size else {
                context.close(promise: nil)
                return
            }
            let written = context.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil)))
            if !head.isKeepAlive {
                let channel = context.channel
                written.whenComplete { _ in channel.close(promise: nil) }
            }
        }

        /// Whether an `If-None-Match` header lists the tag, by weak comparison, or is `*`.
        static func matches(_ header: String?, _ etag: String) -> Bool {
            guard let header else { return false }
            func opaque(_ tag: Substring) -> Substring {
                let tag = tag.trimmingCharacters(in: .whitespaces)
                return Substring(tag.hasPrefix("W/") ? String(tag.dropFirst(2)) : tag)
            }
            let ours = opaque(Substring(etag))
            return header.split(separator: ",").contains {
                let tag = $0.trimmingCharacters(in: .whitespaces)
                return tag == "*" || opaque(Substring(tag)) == ours
            }
        }
    }

    /// A file opened for serving: its descriptor, and what `fstat` on that descriptor says, so the
    /// tag matches the bytes sent.
    struct OpenedFile: @unchecked Sendable {
        let handle: NIOFileHandle
        let size: Int
        let etag: String

        /// Opens a resolved path without following a link at its end, and checks it is a regular
        /// file. Blocking: it runs on a thread pool.
        init(path: String) throws {
            let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { throw RouteError("the file can't be opened") }
            var info = stat()
            guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                close(descriptor)
                throw RouteError("the file isn't a regular file")
            }
            #if canImport(Darwin)
                let seconds = Int64(info.st_mtimespec.tv_sec)
                let nanoseconds = Int64(info.st_mtimespec.tv_nsec)
            #else
                let seconds = Int64(info.st_mtim.tv_sec)
                let nanoseconds = Int64(info.st_mtim.tv_nsec)
            #endif
            func hex<Value: BinaryInteger>(_ value: Value) -> String { String(value, radix: 16) }
            size = Int(info.st_size)
            etag =
                "W/\"\(hex(info.st_size))-\(hex(seconds))-\(hex(nanoseconds))-\(hex(info.st_ino))\""
            handle = NIOFileHandle(_deprecatedTakingOwnershipOfDescriptor: descriptor)
        }
    }
#endif
