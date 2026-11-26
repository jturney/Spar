// SparDevTools: development tools for Spar apps, installed by the hosts in debug builds.
//
// The module is empty in a release build: a type in it would be linked even with nothing
// calling it, since its metadata is kept, and a release app must not ship the inspector.

#if DEBUG
    import Observation
    import SparCore
    import SparProtocol
    import SparRuntime

    /// Installs the development tools in every runtime with development diagnostics.
    @MainActor
    package enum DevTools {
        /// Installs the tools in each runtime from now on. The hosts call this in debug builds.
        package static func enable() {
            DevToolsHook.install = { runtime, pageShortcuts in
                runtime.tools.append(GraphInspector(runtime: runtime, pageShortcuts: pageShortcuts))
            }
        }
    }

    /// The graph inspector: a panel showing the view tree, each view's dependencies and render
    /// count, why each one last rendered, and the views that render most.
    ///
    /// The panel is one element the runtime owns outside the view tree, `devtools/inspector`, whose
    /// `snapshot` property is the JSON `docs/devtools.md` describes. Its updates aren't renders, so
    /// inspecting an app never changes its counts.
    @MainActor
    @Observable
    package final class GraphInspector {
        /// The page's shortcut for the panel: Control-Option-Command-I, which is Ctrl+Alt+Shift+I
        /// off Apple's platforms.
        package static let shortcut = KeyboardShortcut(
            "i", modifiers: [.control, .option, .command])
        /// The panel's element kind: the marker a release build must not contain.
        package static let elementKind = "devtools/inspector"
        /// How many render records the panel lists.
        static let logLength = 100

        /// Whether the panel is open.
        package var isShown = false {
            didSet {
                if isShown != oldValue {
                    if isShown {
                        changed = true
                    }
                    runtime?.requestToolFrame()
                }
            }
        }

        @ObservationIgnored private weak var runtime: Runtime?
        @ObservationIgnored private var panel: NodeID?
        /// Renders by view type since the counts started.
        @ObservationIgnored private var typeCounts: [String: Int] = [:]
        /// The latest render records, oldest first.
        @ObservationIgnored private var log: [RenderRecord] = []
        /// Whether anything rendered since the panel last got a snapshot.
        @ObservationIgnored private var changed = false

        /// The inspector of a runtime, if the tools are installed in it.
        package static func of(_ runtime: Runtime) -> GraphInspector? {
            runtime.tools.lazy.compactMap { $0 as? GraphInspector }.first
        }

        init(runtime: Runtime, pageShortcuts: Bool) {
            self.runtime = runtime
            runtime.observeRenders { [weak self] record in
                self?.record(record)
            }
            runtime.beforeEachFrame { [weak self] in
                self?.publish()
            }
            if pageShortcuts {
                runtime.addShortcut(Self.shortcut) { [weak self] in
                    self?.isShown.toggle()
                }
            }
        }

        /// Starts every count over.
        package func resetCounts() {
            typeCounts = [:]
            log = []
            runtime?.resetRenderCounts()
            changed = true
            runtime?.requestToolFrame()
        }

        private func record(_ record: RenderRecord) {
            typeCounts[record.view, default: 0] += 1
            log.append(record)
            if log.count > Self.logLength {
                log.removeFirst(log.count - Self.logLength)
            }
            changed = true
        }

        /// Opens, closes or updates the panel, in the frame about to be sent.
        private func publish() {
            guard let runtime else { return }
            switch (isShown, panel) {
            case (true, nil):
                let host = runtime.createToolElement(kind: Self.elementKind)
                runtime.listenToTool(host, "spar-reset") { [weak self] _ in self?.resetCounts() }
                runtime.listenToTool(host, "spar-close") { [weak self] _ in self?.isShown = false }
                panel = host
                changed = true
            case (false, let host?):
                runtime.removeToolElement(host)
                panel = nil
                return
            case (false, nil):
                return
            case (true, _?):
                break
            }
            guard changed, let panel else { return }
            changed = false
            runtime.setToolProperty(
                panel, key: ".snapshot", value: .string(snapshot(of: runtime).text))
        }

        /// The panel's data: the tree, the counts by type, and the latest renders.
        func snapshot(of runtime: Runtime) -> JSONValue {
            let types = typeCounts.sorted {
                $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key)
            }
            return .object([
                "pass": .number(Double(runtime.currentPass)),
                "tree": .array(runtime.inspectGraph().map(json)),
                "types": .array(
                    types.map {
                        .object(["name": .string($0.key), "renders": .number(Double($0.value))])
                    }),
                "log": .array(
                    log.reversed().map { record in
                        .object([
                            "pass": .number(Double(record.pass)),
                            "view": .string(record.view),
                            "node": record.node.map(JSONValue.string) ?? .null,
                            "reasons": .array(record.reasons.map { .string($0.description) }),
                        ])
                    }),
            ])
        }

        private func json(_ node: InspectedNode) -> JSONValue {
            var fields: [String: JSONValue] = [
                "id": .string(node.id),
                "name": .string(node.name),
                "kind": .string(node.kind.rawValue),
                "renders": .number(Double(node.renders)),
                "lastPass": .number(Double(node.lastPass)),
                "reasons": .array(node.reasons.map { .string($0.description) }),
                "states": .array(node.states.map(JSONValue.string)),
                "environment": .array(node.environment.map(JSONValue.string)),
                "children": .array(node.children.map(json)),
            ]
            if let element = node.element {
                fields["element"] = .number(Double(element))
            }
            return .object(fields)
        }
    }
#endif
