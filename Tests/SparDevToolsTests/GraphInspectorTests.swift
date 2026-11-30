#if DEBUG
    import SparCore
    import SparDevTools
    import SparHeadless
    import SparProtocol
    import SparRuntime
    import Testing

    @MainActor
    @Suite struct GraphInspectorTests {
        struct Counter: View {
            @State private var count = 0

            var body: some View {
                VStack {
                    Button("count \(count)") { count += 1 }
                    Label(text: "static")
                }
            }
        }

        struct Label: View, Equatable {
            let text: String
            var body: some View { Text(text) }
        }

        /// A page with the tools installed and the page's own shortcuts, as in a browser.
        func page() throws -> HeadlessHost {
            DevTools.enable()
            let host = HeadlessHost(
                diagnostics: .development, focusedValues: nil, overlayShortcut: true)
            try host.mount(Counter())
            return host
        }

        func open(_ host: HeadlessHost) throws -> HeadlessNode {
            #expect(try host.press("i", modifiers: ["alt", "ctrl", "meta"]))
            return try #require(host.find(kind: "devtools/inspector"))
        }

        /// The panel's latest snapshot.
        func snapshot(_ host: HeadlessHost) throws -> [String: JSONValue] {
            let panel = try #require(host.find(kind: "devtools/inspector"))
            guard case .string(let text)? = panel.attributes[".snapshot"],
                case .object(let fields) = try JSONValue(parsing: text)
            else {
                Issue.record("the panel has no snapshot")
                return [:]
            }
            return fields
        }

        func tree(_ fields: [String: JSONValue]) -> [[String: JSONValue]] {
            guard case .array(let nodes)? = fields["tree"] else { return [] }
            var flat: [[String: JSONValue]] = []
            func walk(_ value: JSONValue) {
                guard case .object(let node) = value else { return }
                flat.append(node)
                if case .array(let children)? = node["children"] {
                    children.forEach(walk)
                }
            }
            nodes.forEach(walk)
            return flat
        }

        func named(_ name: String, in fields: [String: JSONValue]) -> [String: JSONValue]? {
            tree(fields).first { $0["name"] == .string(name) }
        }

        @Test func theToolsAreInstalledOnlyWithDevelopmentDiagnostics() throws {
            DevTools.enable()
            let development = HeadlessHost(diagnostics: .development)
            let off = HeadlessHost(diagnostics: .off)
            #expect(development.runtime.flatMap(GraphInspector.of) != nil)
            #expect(off.runtime.flatMap(GraphInspector.of) == nil)
        }

        @Test func theShortcutOpensAndClosesThePanel() throws {
            let host = try page()
            let panel = try open(host)
            #expect(panel.parent == .root)
            #expect(host.lastOps.first == "create \(panel.id.rawValue) \"devtools/inspector\"")
            #expect(try host.press("i", modifiers: ["alt", "ctrl", "meta"]))
            #expect(host.find(kind: "devtools/inspector") == nil)
        }

        @Test func thePanelShowsTheTreeWithEachViewsCountReasonsAndDependencies() throws {
            let host = try page()
            _ = try open(host)
            for count in 0..<3 {
                try host.click(
                    host.findAll { $0.kind == "button" && host.text(of: $0) == "count \(count)" }
                        .first)
            }
            let fields = try snapshot(host)
            let counter = try #require(named("Counter", in: fields))
            #expect(counter["kind"] == .string("view"))
            #expect(counter["renders"] == .number(3))
            #expect(counter["reasons"] == .array([.string("@State count changed")]))
            #expect(counter["states"] == .array([.string("Counter.count")]))
            // Structural nodes fold away: the VStack's element is Counter's child.
            guard case .array(let children)? = counter["children"],
                case .object(let stack)? = children.first
            else {
                Issue.record("Counter has no children")
                return
            }
            #expect(stack["name"] == .string("VStack"))
            #expect(stack["kind"] == .string("element"))
            #expect(
                named("Label", in: fields)?["renders"] == .number(0),
                "an unchanged Label is skipped")

            guard case .array(let types)? = fields["types"], case .object(let top)? = types.first,
                case .array(let log)? = fields["log"], case .object(let newest)? = log.first,
                case .object(let oldest)? = log.last
            else {
                Issue.record("no counts or log")
                return
            }
            #expect(top["name"] == .string("Counter"))
            #expect(top["renders"] == .number(3))
            #expect(log.count >= 3)
            #expect(newest["view"] == .string("Counter"), "the latest render is first")
            guard case .number(let newer)? = newest["pass"],
                case .number(let older)? = oldest["pass"]
            else {
                Issue.record("no passes")
                return
            }
            #expect(newer > older)
        }

        @Test func thePanelsOwnUpdatesAreNotRenders() throws {
            let host = try page()
            let before = host.renders.count
            let panel = try open(host)
            try host.send(EventPayload(kind: "spar-reset"), to: panel)
            #expect(host.renders.count == before)
            // With nothing rendered since, there's no new snapshot and so no frame.
            let frames = host.frames.count
            try host.flushUpdates()
            #expect(host.frames.count == frames)
        }

        @Test func resetStartsTheCountsOverAndCloseRemovesThePanel() throws {
            let host = try page()
            let panel = try open(host)
            try host.click(host.findAll { $0.kind == "button" }.first)
            #expect(named("Counter", in: try snapshot(host))?["renders"] == .number(1))
            try host.send(EventPayload(kind: "spar-reset"), to: panel)
            let fields = try snapshot(host)
            #expect(named("Counter", in: fields)?["renders"] == .number(0))
            #expect(fields["types"] == .array([]))
            try host.send(EventPayload(kind: "spar-close"), to: panel)
            #expect(host.find(kind: "devtools/inspector") == nil)
        }

        struct SignIn: View {
            @State private var password = ""

            var body: some View {
                VStack {
                    SecureField("Password", text: $password)
                    Text(password.isEmpty ? "empty" : "typed")
                }
            }
        }

        @Test func aSecureFieldsTextIsNotInTheSnapshotOrAnyFrame() throws {
            let secret = "inspector-CANARY-5521"
            DevTools.enable()
            let host = HeadlessHost(
                diagnostics: .development, focusedValues: nil, overlayShortcut: true)
            try host.mount(SignIn())
            _ = try open(host)
            try host.type(secret, into: host.find(kind: "input"))
            let panel = try #require(host.find(kind: "devtools/inspector"))
            guard case .string(let snapshot)? = panel.attributes[".snapshot"] else {
                Issue.record("the panel has no snapshot")
                return
            }
            #expect(!snapshot.contains(secret))
            #expect(snapshot.contains("SignIn"), "the panel did show the tree")
            let bytes = try host.frames.flatMap { try $0.encoded() }
            #expect(!String(decoding: bytes, as: UTF8.self).contains(secret))
            #expect(host.warnings.allSatisfy { !$0.contains(secret) })
        }

        @Test func withoutDevelopmentDiagnosticsThereIsNoShortcut() throws {
            DevTools.enable()
            let host = HeadlessHost(diagnostics: .off, focusedValues: nil, overlayShortcut: true)
            try host.mount(Counter())
            #expect(try !host.press("i", modifiers: ["alt", "ctrl", "meta"]))
        }
    }
#endif
