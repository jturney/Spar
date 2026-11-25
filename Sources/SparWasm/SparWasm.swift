// SparWasm: the WebAssembly entry point. It exchanges patch frames and event messages with the
// TypeScript renderer through memory shared with the page.

#if os(WASI)
    import JavaScriptEventLoop
    import JavaScriptKit
    import SparCore
    import SparProtocol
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
        private static var connection: Connection?

        /// Starts the app whose root view `makeRoot` returns.
        public static func run<Root: View>(_ makeRoot: @escaping @MainActor () -> Root) {
            JavaScriptEventLoop.installGlobalExecutor()
            guard let host = JSObject.global.__sparHost.object else {
                report("error", "no Spar host on the page; load the app with startSpar()")
                return
            }
            connection = Connection(host: host, mount: { runtime in runtime.mount(makeRoot()) })
        }

        static func report(_ level: String, _ message: String) {
            _ = JSObject.global.console.object?[dynamicMember: level].function?(
                "[Spar] \(message)")
        }
    }

    @MainActor
    private final class Connection {
        private let host: JSObject
        private let mount: @MainActor (Runtime) -> Void
        private var runtime: Runtime?
        private var onMessage: JSClosure?

        init(host: JSObject, mount: @escaping @MainActor (Runtime) -> Void) {
            self.host = host
            self.mount = mount
            let onMessage = JSClosure { [weak self] arguments in
                MainActor.assumeIsolated {
                    if let text = arguments.first?.string {
                        self?.receive(text)
                    }
                }
                return .undefined
            }
            self.onMessage = onMessage
            _ = host.connect.function?(this: host, onMessage)
        }

        private func receive(_ text: String) {
            let message: RendererMessage
            do {
                message = try RendererMessage(json: text)
            } catch {
                WasmHost.report("warn", "ignoring a message that isn't valid: \(error)")
                return
            }
            switch message {
            case .hello(let versions, _):
                guard versions.contains(Int(FrameHeader.protocolVersion)) else {
                    WasmHost.report(
                        "error",
                        "the renderer speaks protocol \(versions), not \(FrameHeader.protocolVersion)"
                    )
                    return
                }
                guard runtime == nil else { return }
                var onRender: (@MainActor (RenderRecord) -> Void)?
                if host.logRenders.boolean == true {
                    onRender = { record in WasmHost.report("debug", "render: \(record)") }
                }
                let runtime = Runtime(
                    sink: { [weak self] frame in self?.send(frame) },
                    onRender: onRender,
                    onWarning: { WasmHost.report("warn", $0) })
                self.runtime = runtime
                mount(runtime)
            case .event(let event):
                runtime?.dispatch(
                    handler: event.handler,
                    event: EventPayload(
                        kind: event.kind, value: event.value, seq: event.seq, key: event.key,
                        mods: event.mods))
            case .error(let code, let offset, let detail):
                WasmHost.report(
                    "error", "the renderer rejected a frame: \(code) at \(offset): \(detail)")
            }
        }

        private func send(_ frame: PatchFrame) {
            let bytes: [UInt8]
            do {
                bytes = try frame.encoded()
            } catch {
                WasmHost.report("error", "a frame could not be encoded: \(error)")
                return
            }
            bytes.withUnsafeBufferPointer { buffer in
                let address = UInt(bitPattern: buffer.baseAddress)
                _ = host.receive.function?(
                    this: host, Double(address), Double(buffer.count))
            }
        }
    }
#endif
