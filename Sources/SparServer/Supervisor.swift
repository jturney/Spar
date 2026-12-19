// The server's own process: it serves the page and the renderer, and relays each client's
// WebSocket to a session process of its own.

#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOCore
    import NIOHTTP1
    import NIOPosix
    import NIOWebSocket
    import SparApp
    import SparNative

    /// The supervisor: an HTTP server for the page, with a WebSocket at `/session` per client.
    enum Supervisor {
        /// How many bytes of its latest frames a session keeps for a client that reconnects.
        static let replayLimit = 8 << 20

        /// The server's sessions, once it's running, for ``SparServer/endSessions(of:)``.
        nonisolated(unsafe) static var registry: SessionRegistry?

        static func run(_ configuration: SparServer.Configuration) -> Never {
            // A write to a pipe nobody reads, such as standard error after the app that started
            // the server has ended, must fail rather than end the server before onParentExit.
            #if !os(Windows)
                signal(SIGPIPE, SIG_IGN)
            #endif
            do {
                _ = try TrustedProxies(configuration.trustedProxies)
            } catch {
                fail("\(error)")
            }
            if configuration.desktopSecret?.isEmpty == true {
                fail("the desktop secret is empty")
            }
            if configuration.onParentExit != nil && !configuration.exitWithParent {
                fail("onParentExit needs exitWithParent")
            }
            if configuration.exitWithParent {
                exitWhenStandardInputCloses(running: configuration.onParentExit)
            }
            let assets: PageAssets
            do {
                assets = try PageAssets()
            } catch {
                fail("the page's assets can't be read: \(error)")
            }
            let routeTable: RouteTable
            do {
                routeTable = try RouteTable(
                    configuration.routes, assets: assets,
                    serverRoutes: configuration.signIn.map {
                        [SignInCompletion.route($0, ledger: SignInLedger())]
                    } ?? [])
            } catch {
                fail("\(error)")
            }
            if let signIn = configuration.signIn, !signIn.hasValidPath(in: routeTable) {
                fail("the sign-in page \"\(signIn.path)\" is not a valid path")
            }
            let hasRoutes = !configuration.routes.isEmpty || configuration.signIn != nil
            if hasRoutes && configuration.limits.routeRequests < 1 {
                fail("the limit on route requests must be at least 1")
            }
            guard let executable = Bundle.main.executableURL else {
                fail("the server can't find its own executable to start sessions with")
            }
            let registry = SessionRegistry(
                launcher: SessionLauncher(
                    executable: executable, arguments: Array(CommandLine.arguments.dropFirst())),
                configuration: configuration, replayLimit: replayLimit)
            self.registry = registry
            let routes =
                !hasRoutes
                ? nil
                : RouteRuntime(table: routeTable, registry: registry, configuration: configuration)
            let largestMessage = configuration.limits.messageSize

            let upgrader = NIOWebSocketServerUpgrader(
                maxFrameSize: largestMessage,
                automaticErrorHandling: true,
                shouldUpgrade: { channel, head in
                    let path = URLComponents(string: head.uri)?.path
                    return channel.eventLoop.makeSucceededFuture(
                        path == "/session" ? HTTPHeaders() : nil)
                },
                upgradePipelineHandler: { channel, head in
                    channel.eventLoop.makeCompletedFuture {
                        let pipeline = channel.pipeline.syncOperations
                        try pipeline.addHandler(
                            NIOWebSocketFrameAggregator(
                                minNonFinalFragmentSize: 1,
                                maxAccumulatedFrameCount: 256,
                                maxAccumulatedFrameSize: largestMessage))
                        try pipeline.addHandler(SessionHandler(registry: registry, head: head))
                    }
                })

            let bootstrap = ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                .serverChannelOption(.backlog, value: 256)
                .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
                .childChannelInitializer { channel in
                    channel.eventLoop.makeCompletedFuture {
                        let pipeline = channel.pipeline.syncOperations
                        // Once a request upgrades to the session's WebSocket, the page's
                        // handler has nothing left to answer.
                        try pipeline.configureHTTPServerPipeline(
                            withServerUpgrade: (
                                upgraders: [upgrader],
                                completionHandler: { context in
                                    context.pipeline.syncOperations.removeHandler(
                                        name: PageHandler.name, promise: nil)
                                }
                            ))
                        try pipeline.addHandler(
                            PageHandler(
                                assets: assets, routes: routes,
                                access: configuration.signIn.map {
                                    PageAccess(registry: registry, signInPath: $0.path)
                                }),
                            name: PageHandler.name)
                    }
                }
            registry.watch(on: MultiThreadedEventLoopGroup.singleton.next())
            do {
                let channel = try bootstrap.bind(
                    host: configuration.host, port: configuration.port
                ).wait()
                let address = channel.localAddress.map { "\($0)" } ?? "?"
                StandardError.write("[Spar] serving on \(address)\n")
                try channel.closeFuture.wait()
            } catch {
                fail(
                    "the server can't listen on \(configuration.host):\(configuration.port): \(error)"
                )
            }
            exit(0)
        }

        /// How long `onParentExit` gets before the server exits without it.
        static let parentExitLimit = 5

        /// Exits once standard input reaches its end: the app that started the server closed
        /// its end of the pipe, or ended. What it sends is read and dropped. The handler is
        /// removed before `hook` runs, so it can't run twice, and the wait happens on the
        /// handler's own queue, so it needs neither the main thread nor the session tasks.
        private static func exitWhenStandardInputCloses(
            running hook: (@Sendable () async -> Void)?
        ) {
            FileHandle.standardInput.readabilityHandler = { handle in
                guard handle.availableData.isEmpty else { return }
                handle.readabilityHandler = nil
                if let hook {
                    let done = DispatchSemaphore(value: 0)
                    Task.detached {
                        await hook()
                        done.signal()
                    }
                    if done.wait(timeout: .now() + .seconds(parentExitLimit)) == .timedOut {
                        StandardError.write("[Spar] warning: onParentExit overran its 5 seconds\n")
                    }
                }
                exit(0)
            }
        }

        static func fail(_ message: String) -> Never {
            StandardError.write("[Spar] error: \(message)\n")
            exit(1)
        }
    }

    /// What the page's own request is checked with, when the server has a sign-in.
    struct PageAccess: Sendable {
        let registry: SessionRegistry
        let signInPath: String

        /// Whether a request is one for the page itself.
        func guards(_ head: HTTPRequestHead) -> Bool {
            (head.method == .GET || head.method == .HEAD)
                && URLComponents(string: head.uri)?.path == "/"
        }

        /// Where a client the hook refuses goes: the sign-in page, told what it asked for.
        func redirect(for uri: String) -> String {
            "\(signInPath)?return=\(Sign.encode(uri))"
        }
    }

    /// Answers the page's requests for itself and its assets, read once at startup.
    final class PageHandler: ChannelInboundHandler, RemovableChannelHandler {
        typealias InboundIn = HTTPServerRequestPart
        typealias OutboundOut = HTTPServerResponsePart

        /// Its name in the pipeline.
        static let name = "spar.page"

        private let assets: PageAssets
        private let routes: RouteRuntime?
        /// Who may be served the page, when the server has a sign-in.
        private let access: PageAccess?
        private var request: HTTPRequestHead?
        /// The request to one of the app's routes being answered, if it is one.
        private var exchange: RouteExchange?

        init(assets: PageAssets, routes: RouteRuntime? = nil, access: PageAccess? = nil) {
            self.assets = assets
            self.routes = routes
            self.access = access
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case .head(let head):
                exchange?.abandon()
                exchange = routes.flatMap {
                    RouteExchange(head: head, context: context, runtime: $0)
                }
                request = exchange == nil ? head : nil
            case .body(let buffer):
                exchange?.receive(buffer)
            case .end:
                if let exchange {
                    exchange.end()
                    return
                }
                guard let head = request else { return }
                request = nil
                if let access, access.guards(head) {
                    admit(head, access: access, context: context)
                } else {
                    respond(to: head, context: context)
                }
            }
        }

        /// Runs the authentication hook for the page's own request: the page, or a redirect to
        /// the sign-in page for a client it refuses.
        private func admit(
            _ head: HTTPRequestHead, access: PageAccess, context: ChannelHandlerContext
        ) {
            let headers = head.headers.map { (name: $0.name, value: $0.value) }
            let resolution = access.registry.resolveAddress(
                peer: context.channel.remoteAddress?.ipAddress, headers: headers)
            let request = ServerRequest(
                uri: head.uri, headers: headers, remoteAddress: resolution.address,
                peerAddress: resolution.peer, purpose: .page)
            let registry = access.registry
            let promise = context.eventLoop.makePromise(of: Admission?.self)
            // The suspend hook is asked too, as everywhere the authentication hook is; the page
            // is served as usual, and its session starts suspended when it connects.
            promise.completeWithTask { await registry.admit(request) }
            let handler = NIOLoopBound(self, eventLoop: context.eventLoop)
            let bound = NIOLoopBound(context, eventLoop: context.eventLoop)
            promise.futureResult.whenSuccess { admission in
                let context = bound.value
                guard context.channel.isActive else { return }
                handler.value.respond(
                    to: head, context: context,
                    redirect: admission == nil ? access.redirect(for: head.uri) : nil)
            }
        }

        func channelInactive(context: ChannelHandlerContext) {
            exchange?.abandon()
            exchange = nil
            context.fireChannelInactive()
        }

        func handlerRemoved(context: ChannelHandlerContext) {
            exchange?.abandon()
            exchange = nil
        }

        private func respond(
            to request: HTTPRequestHead, context: ChannelHandlerContext, redirect: String? = nil
        ) {
            let path = URLComponents(string: request.uri)?.path ?? ""
            var headers = HTTPHeaders()
            let status: HTTPResponseStatus
            var body: ByteBuffer?
            if let redirect {
                status = .seeOther
                headers.add(name: "Location", value: redirect)
            } else if request.method != .GET && request.method != .HEAD {
                status = .methodNotAllowed
                headers.add(name: "Allow", value: "GET, HEAD")
            } else if let asset = assets.asset(at: path) {
                status = .ok
                headers.add(name: "Content-Type", value: asset.type)
                body = asset.contents
            } else {
                status = .notFound
            }
            headers.add(name: "Content-Length", value: "\(body?.readableBytes ?? 0)")
            headers.add(name: "Cache-Control", value: "no-cache")
            headers.add(name: "X-Content-Type-Options", value: "nosniff")
            headers.add(name: "Referrer-Policy", value: "no-referrer")
            headers.add(
                name: "Content-Security-Policy",
                value: assets.asset(at: path)?.policy
                    ?? PageAssets.contentSecurityPolicy(host: request.headers.first(name: "Host")))
            let keepAlive = request.isKeepAlive
            if !keepAlive {
                headers.add(name: "Connection", value: "close")
            }
            context.write(
                wrapOutboundOut(
                    .head(
                        HTTPResponseHead(version: request.version, status: status, headers: headers)
                    )),
                promise: nil)
            if let body, request.method == .GET {
                context.write(wrapOutboundOut(.body(.byteBuffer(body))), promise: nil)
            }
            let written = context.writeAndFlush(wrapOutboundOut(.end(nil)))
            if !keepAlive {
                let channel = context.channel
                written.whenComplete { _ in channel.close(promise: nil) }
            }
        }
    }

    /// The page and its assets, by the path the page asks for them at.
    struct PageAssets: Sendable {
        struct Asset: Sendable {
            let type: String
            let contents: ByteBuffer
            /// The policy to serve it with, when it isn't the page's.
            var policy: String? = nil
        }

        private let assets: [String: Asset]

        /// The policy the app's images are served with. They are never navigated to, but one
        /// opened as a document, as an SVG can be, is sandboxed and allowed nothing.
        static let imagePolicy = PageServer.assetContentSecurityPolicy

        /// Reads the page, the server's renderer script, the stylesheets, the font and the plugin
        /// renderers from SparNative's `Web` folder, with a list of the plugins, and the app's
        /// images from its `Assets` folder, at `/assets/<name>`.
        init(appAssets: AppAssets? = AppAssets.discover()) throws {
            guard let folder = WebAssets.folder else {
                throw CocoaError(.fileNoSuchFile)
            }
            var assets: [String: Asset] = [:]
            func add(_ path: String, _ file: URL) throws {
                assets[path] = Asset(
                    type: PageServer.contentType(of: file.lastPathComponent),
                    contents: ByteBuffer(bytes: try Data(contentsOf: file)))
            }
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            // The desktop hosts' page and script aren't the server's.
            for file in files
            where PageServer.isPlainName(file)
                && !["index.html", "server.html", "spar-desktop.js"].contains(file)
            {
                let url = folder.appendingPathComponent(file)
                var isFolder: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder),
                    !isFolder.boolValue
                {
                    try add("/\(file)", url)
                }
            }
            try add("/", folder.appendingPathComponent("server.html"))
            let plugins = folder.appendingPathComponent("plugins")
            var modules: [String: String] = [:]
            for path in PageServer.pluginFiles(in: plugins) {
                #if !DEBUG
                    // The graph inspector's renderer is for debug builds only.
                    if path == "devtools.js" { continue }
                #endif
                try add("/plugins/\(path)", plugins.appendingPathComponent(path))
                // Only a plugin's script is a plugin; its stylesheet, chunks and fonts go with it.
                if path.hasSuffix(".js") && !path.contains("/") {
                    modules[String(path.dropLast(3))] = "/plugins/\(path)"
                }
            }
            // Only plain image names whose files stay inside the folder, once links are followed,
            // are listed, so a request can't be for anything else: the table is the whole set.
            for name in appAssets?.names ?? [] {
                guard let type = AppAssets.mediaType(of: name),
                    let contents = appAssets?.contents(of: name)
                else { continue }
                assets["/assets/\(name)"] = Asset(
                    type: type, contents: ByteBuffer(bytes: contents), policy: Self.imagePolicy)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            assets["/plugins.json"] = Asset(
                type: "application/json", contents: ByteBuffer(bytes: try encoder.encode(modules)))
            self.assets = assets
        }

        func asset(at path: String) -> Asset? {
            assets[path]
        }

        /// The paths the table holds.
        var paths: [String] {
            Array(assets.keys)
        }

        /// The policy the page and its assets are served with: everything from the server
        /// itself, the session's WebSocket included, and nothing else. The host is the one the
        /// request named, when it's a plain host name or address and port.
        static func contentSecurityPolicy(host: String?) -> String {
            var connect = "'self'"
            if let host, !host.isEmpty,
                host.unicodeScalars.allSatisfy({
                    CharacterSet.alphanumerics.contains($0) || ".-:[]".unicodeScalars.contains($0)
                })
            {
                connect += " ws://\(host) wss://\(host)"
            }
            return "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; "
                + "img-src 'self' data:; connect-src \(connect); frame-src 'self' blob:; frame-ancestors 'none'; "
                + "base-uri 'none'; form-action 'none'"
        }
    }
#endif
