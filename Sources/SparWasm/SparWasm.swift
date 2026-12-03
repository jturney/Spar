// SparWasm: the WebAssembly entry point. It exchanges patch frames and event messages with the
// TypeScript renderer through memory shared with the page.

#if os(WASI)
    import FoundationEssentials
    import JavaScriptEventLoop
    import JavaScriptKit
    import SparCore
    import SparRuntime

    #if DEBUG
        import SparDevTools
    #endif

    /// Runs a Spar app in the page that loaded this Wasm module.
    ///
    /// The page's `startSpar` (in the renderer bundle) puts a host object at
    /// `globalThis.__sparHost` before it loads the module. ``run(_:)`` registers a message
    /// handler with it and returns; the app is mounted when the renderer's `hello` arrives.
    /// Each frame is handed over as a pointer and a length into Wasm memory, which the renderer
    /// reads in place before the call returns.
    @MainActor
    public enum WasmHost {
        private static var connection: RendererConnection?
        private static var onMessage: JSClosure?

        /// Starts the app whose root view `makeRoot` returns, with the plugin modules it uses.
        public static func run(
            plugins: [any FrameworkPlugin.Type] = [],
            _ makeRoot: @escaping @MainActor () -> any View
        ) {
            run(plugins: plugins) { _ in makeRoot() }
        }

        /// Starts the app whose root view `makeRoot` returns for the page's runtime, which a root
        /// that reads the page's focused values or history needs.
        ///
        /// `appName` names the app's settings in the page's `localStorage`, which several Spar
        /// apps on one origin share (`spar:<app name>:<key>`).
        package static func run(
            plugins: [any FrameworkPlugin.Type] = [],
            appName: String = "app",
            withRuntime makeRoot: @escaping @MainActor (Runtime) -> any View
        ) {
            SettingsBackend.current = LocalStorageSettings(appName: appName)
            JavaScriptEventLoop.installGlobalExecutor()
            #if DEBUG
                DevTools.enable()
            #endif
            guard let host = JSObject.global.__sparHost.object else {
                report(.error, "no Spar host on the page; load the app with startSpar()")
                return
            }
            if let sizes = host.assets.string {
                installAssets(sizes)
            }
            let connection = RendererConnection(
                logRenders: host.logRenders.boolean == true,
                plugins: plugins,
                send: { bytes in
                    bytes.withUnsafeBufferPointer { buffer in
                        let address = UInt(bitPattern: buffer.baseAddress)
                        _ = host.receive.function?(
                            this: host, Double(address), Double(buffer.count))
                    }
                },
                report: report,
                mount: { runtime in mountRoot(makeRoot(runtime), in: runtime) })
            let onMessage = JSClosure { arguments in
                MainActor.assumeIsolated {
                    if let text = arguments.first?.string {
                        connection.receive(text)
                    }
                }
                return .undefined
            }
            self.connection = connection
            self.onMessage = onMessage
            _ = host.connect.function?(this: host, onMessage)
        }

        /// Tells the runtime the sizes of the app's images, which `spar-web` read from their
        /// headers: `{ "<name>": { "width": 96, "height": 96 } }`, with no size for a picture
        /// whose header it could not read.
        private static func installAssets(_ json: String) {
            struct Size: Decodable {
                var width: Int?
                var height: Int?
            }
            guard let sizes = try? JSONDecoder().decode([String: Size].self, from: Data(json.utf8))
            else {
                report(.error, "the page's list of images can't be read")
                return
            }
            ImageAssetCatalog.lookup = { name in
                guard let entry = sizes[name] else { return nil }
                guard let width = entry.width, let height = entry.height else {
                    return ImageAssetCatalog.Info(size: nil)
                }
                return ImageAssetCatalog.Info(size: ImageHeaderSize(width: width, height: height))
            }
        }

        /// Mounts a root of any type.
        private static func mountRoot(_ root: any View, in runtime: Runtime) {
            func mount<Root: View>(_ root: Root) {
                runtime.mount(root)
            }
            mount(root)
        }

        fileprivate static func report(_ level: RendererConnection.Level, _ message: String) {
            let method =
                switch level {
                case .debug: "debug"
                case .warning: "warn"
                case .error: "error"
                }
            _ = JSObject.global.console.object?[dynamicMember: method].function?(
                "[Spar] \(message)")
        }
    }

    /// Runs an extension in the page that loaded this Wasm module, for every instance of its
    /// elements the page opens.
    ///
    /// The page's extension loader puts a host object at `globalThis.__sparHost` before it
    /// instantiates the module. ``run(_:)`` tells it what the extension is, as the JSON of
    /// ``ExtensionSessions/Info``, and registers a handler for each instance's messages. Each
    /// frame is handed over with its instance's id, as a pointer and a length into Wasm memory.
    @MainActor
    public enum WasmExtensionHost {
        private static var sessions: ExtensionSessions?
        private static var onMessage: JSClosure?

        /// Starts an extension.
        public static func run(_ extension: any Extension.Type) {
            JavaScriptEventLoop.installGlobalExecutor()
            guard let host = JSObject.global.__sparHost.object,
                host.connectExtension.function != nil
            else {
                WasmHost.report(
                    .error, "no Spar extension host on the page; an extension is loaded by its app")
                return
            }
            let sessions = ExtensionSessions(
                `extension`,
                send: { instance, bytes in
                    bytes.withUnsafeBufferPointer { buffer in
                        let address = UInt(bitPattern: buffer.baseAddress)
                        _ = host.receive.function?(
                            this: host, instance, Double(address), Double(buffer.count))
                    }
                },
                report: WasmHost.report)
            let onMessage = JSClosure { arguments in
                MainActor.assumeIsolated {
                    if arguments.count == 2, let instance = arguments[0].string,
                        let text = arguments[1].string
                    {
                        sessions.receive(text, instance: instance)
                    }
                }
                return .undefined
            }
            self.sessions = sessions
            self.onMessage = onMessage
            _ = host.connectExtension.function?(this: host, sessions.info.json, onMessage)
        }
    }
#endif
