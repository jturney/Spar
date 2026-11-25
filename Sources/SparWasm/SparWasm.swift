// SparWasm: the WebAssembly entry point. It exchanges patch frames and event messages with the
// TypeScript renderer through memory shared with the page.

#if os(WASI)
    import JavaScriptEventLoop
    import JavaScriptKit
    import SparCore
    import SparRuntime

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
            JavaScriptEventLoop.installGlobalExecutor()
            guard let host = JSObject.global.__sparHost.object else {
                report(.error, "no Spar host on the page; load the app with startSpar()")
                return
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
                mount: { runtime in runtime.mount(makeRoot()) })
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

        private static func report(_ level: RendererConnection.Level, _ message: String) {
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
#endif
