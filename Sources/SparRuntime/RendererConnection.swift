import SparCore
import SparProtocol

// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// The Swift end of a connection to a renderer, whatever carries the bytes.
///
/// A backend gives it a way to send encoded frames and hands it each message the renderer
/// sends. The connection waits for `hello`, checks the protocol version, creates the runtime and
/// mounts the app, then turns `event` messages into handler calls and reports `error` messages.
/// The Wasm bridge and the desktop host both use it, so the handshake can't differ between them.
@MainActor
public final class RendererConnection {
    /// How serious a report is.
    public enum Level: Sendable {
        /// Detail for development, such as render records.
        case debug
        /// Something wrong that the app recovered from.
        case warning
        /// Something the renderer or the runtime couldn't do.
        case error
    }

    /// The runtime, once `hello` has arrived.
    public private(set) var runtime: Runtime?

    private let mount: @MainActor (Runtime) -> Void
    private let send: @MainActor ([UInt8]) -> Void
    private let report: @MainActor (Level, String) -> Void
    private let scheduler: any FrameScheduler
    private let diagnostics: RuntimeDiagnostics
    private let logRenders: Bool
    private let focusedValues: FocusedValueStore?
    private let mirrorsHistory: Bool
    /// The plugin modules the app registered.
    private let plugins: PluginRegistry

    /// The navigation history of this connection's window or page. It exists from the start,
    /// so a host can show it before the renderer says `hello`.
    public let history = NavigationHistory()
    /// Whether this connection's window or page shows the layout overlay.
    package let layoutOverlay = LayoutOverlay()
    /// Told the page's time zone each time it reports one, in its `hello` and when it changes:
    /// a host that keeps the latest zone of its pages, as a server's session does.
    package var onTimeZone: (@MainActor (TimeZone) -> Void)?

    /// Creates a connection.
    ///
    /// - Parameters:
    ///   - scheduler: Decides when update passes run.
    ///   - diagnostics: Which development checks the runtime runs.
    ///   - logRenders: Whether to report each view that re-renders, and why, at
    ///     ``Level/debug``.
    ///   - plugins: The plugin modules the app uses; each that can't be registered is reported
    ///     as an error, and its elements render nothing.
    ///   - send: Delivers one encoded frame to the renderer, in order.
    ///   - report: Receives warnings and errors, and render records when `logRenders` is on.
    ///   - mount: Mounts the app's root view on the new runtime.
    public convenience init(
        scheduler: any FrameScheduler = TaskFrameScheduler(),
        diagnostics: RuntimeDiagnostics = .forThisBuild,
        logRenders: Bool = false,
        plugins: [any FrameworkPlugin.Type] = [],
        send: @escaping @MainActor ([UInt8]) -> Void,
        report: @escaping @MainActor (Level, String) -> Void,
        mount: @escaping @MainActor (Runtime) -> Void
    ) {
        self.init(
            scheduler: scheduler, diagnostics: diagnostics, logRenders: logRenders,
            focusedValues: nil, mirrorsHistory: true, plugins: plugins, send: send,
            report: report, mount: mount)
    }

    /// Creates a connection whose runtime publishes `.focusedSceneValue`s to a host's store.
    package init(
        scheduler: any FrameScheduler, diagnostics: RuntimeDiagnostics, logRenders: Bool,
        focusedValues: FocusedValueStore?, mirrorsHistory: Bool,
        plugins: [any FrameworkPlugin.Type] = [],
        send: @escaping @MainActor ([UInt8]) -> Void,
        report: @escaping @MainActor (Level, String) -> Void,
        mount: @escaping @MainActor (Runtime) -> Void
    ) {
        var registry = PluginRegistry()
        for plugin in plugins {
            do {
                try registry.register(plugin)
            } catch {
                report(.error, error.description)
            }
        }
        self.plugins = registry
        self.focusedValues = focusedValues
        self.mirrorsHistory = mirrorsHistory
        self.scheduler = scheduler
        self.diagnostics = diagnostics
        self.logRenders = logRenders
        self.send = send
        self.report = report
        self.mount = mount
    }

    /// Handles one message from the renderer: its UTF-8 JSON text.
    public func receive(_ text: String) {
        let message: RendererMessage
        do {
            message = try RendererMessage(json: text)
        } catch {
            report(
                .warning,
                "ignoring a message that isn't valid: "
                    + error.redactedDescription)
            return
        }
        receive(message)
    }

    /// Handles one decoded message from the renderer.
    package func receive(_ message: RendererMessage) {
        switch message {
        case .hello(let hello):
            let versions = hello.versions
            history.initialFragment = hello.location
            for namespace in plugins.kinds.keys.sorted() where !hello.plugins.contains(namespace) {
                report(
                    .error,
                    "the page has no renderer for plugin \"\(namespace)\", which the app registers; "
                        + "its elements won't show")
            }
            guard versions.contains(Int(FrameHeader.protocolVersion)) else {
                report(
                    .error,
                    "the renderer speaks protocol \(versions), not \(FrameHeader.protocolVersion)")
                return
            }
            // The zone is the page's own report, checked here; a page that comes back after a
            // dropped connection says it again.
            let zone = ViewerTimeZone.resolve(hello.timeZone)
            guard runtime == nil else {
                learn(zone)
                return
            }
            let report = self.report
            var onRender: (@MainActor (RenderRecord) -> Void)?
            if logRenders {
                onRender = { record in report(.debug, "render: \(record)") }
            }
            let runtime = Runtime(
                scheduler: scheduler,
                sink: { [weak self] frame in self?.deliver(frame) },
                diagnostics: diagnostics,
                focusedValues: focusedValues,
                history: history,
                mirrorsHistory: mirrorsHistory,
                layoutOverlay: layoutOverlay,
                // A browser page has no menus, so the page's own shortcut toggles the overlay.
                overlayShortcut: mirrorsHistory,
                platform: hello.platform,
                plugins: plugins,
                onRender: onRender,
                onWarning: { report(.warning, $0) })
            self.runtime = runtime
            learn(zone)
            mount(runtime)
        case .event(let event):
            runtime?.dispatch(
                handler: event.handler,
                event: EventPayload(
                    kind: event.kind, value: event.value, seq: event.seq, key: event.key,
                    mods: event.mods, x: event.x, y: event.y))
        case .sizes(let reports):
            // Every size that changed in one renderer frame, applied in one update pass.
            for report in reports {
                runtime?.dispatch(
                    handler: report.handler,
                    event: EventPayload(
                        kind: "resize", size: Size(width: report.width, height: report.height)))
            }
        case .left(let nodes):
            runtime?.finishLeaving(nodes)
        case .error(let code, let offset, let detail):
            report(.error, "the renderer rejected a frame: \(code) at \(offset): \(detail)")
        case .timeZone(let name):
            if runtime != nil {
                learn(ViewerTimeZone.resolve(name))
            }
        case .input, .end:
            // Only an extension instance's session sends these.
            report(.warning, "ignoring an extension instance's message: this is an app's session")
        }
    }

    /// Takes the zone the page reported: the views that read it are updated, and the host is told.
    private func learn(_ zone: TimeZone) {
        runtime?.setViewerTimeZone(zone)
        onTimeZone?(zone)
    }

    private func deliver(_ frame: PatchFrame) {
        do {
            send(try frame.encoded())
        } catch {
            report(.error, "a frame could not be encoded: \(error)")
        }
    }
}
