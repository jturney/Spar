import SparCore
import SparHeadless
import Testing

@MainActor
@Suite struct FocusTests {
    enum Field: Hashable { case name, budget }

    struct Form: View {
        let focusOnAppear: Bool
        @FocusState private var focused: Field?
        @State private var name = ""
        @State private var budget = ""

        var body: some View {
            VStack {
                TextField("Name", text: $name).focused($focused, equals: .name)
                TextField("Budget", text: $budget).focused($focused, equals: .budget)
                Text("focused: \(focused.map { "\($0)" } ?? "none")")
                Button("To budget") { focused = .budget }
                Button("Done") { focused = nil }
            }
            .onAppear {
                if focusOnAppear {
                    focused = .name
                }
            }
        }
    }

    private func field(_ host: HeadlessHost, _ label: String) -> HeadlessNode? {
        host.findAll { $0.attributes["aria-label"] == .string(label) }.first
    }

    @Test func settingTheStateMovesFocusInThePage() throws {
        let host = HeadlessHost()
        try host.mount(Form(focusOnAppear: false))
        #expect(host.tree.focused == nil)
        let budget = try #require(field(host, "Budget"))
        try host.click(host.find(text: "To budget"))
        #expect(
            host.frames.flatMap { host.tree.describe($0) }.contains(
                "call \(budget.id.rawValue) \"focus\""))
        #expect(host.tree.focused == budget.id)
        #expect(host.find(text: "focused: budget") != nil)

        try host.click(host.find(text: "Done"))
        #expect(host.lastOps.contains("call \(budget.id.rawValue) \"blur\""))
        #expect(host.tree.focused == nil)
        #expect(host.find(text: "focused: none") != nil)
    }

    @Test func theUserMovingFocusSetsTheStateWithOnePassAndNoEcho() throws {
        let host = HeadlessHost()
        try host.mount(Form(focusOnAppear: false))
        let passes = host.passCount
        try host.focus(field(host, "Name"))
        #expect(host.find(text: "focused: name") != nil)
        #expect(!host.lastOps.contains { $0.hasPrefix("call") }, "no echo of the user's own move")

        try host.focus(field(host, "Budget"))
        #expect(host.find(text: "focused: budget") != nil)
        #expect(host.passCount - passes == 2, "one pass per move: blur and focus together")
    }

    @Test func focusCanBeSetAsTheViewAppears() throws {
        let host = HeadlessHost()
        try host.mount(Form(focusOnAppear: true))
        try host.flushUpdates()
        #expect(host.tree.focused == field(host, "Name")?.id)
        #expect(host.find(text: "focused: name") != nil)
    }

    struct Search: View {
        @FocusState private var isFocused: Bool

        var body: some View {
            VStack {
                TextField("Search", text: .constant("")).focused($isFocused)
                Text(isFocused ? "searching" : "idle")
                Button("Search") { isFocused = true }
            }
        }
    }

    @Test func aBoolFocusStateTracksOneControl() throws {
        let host = HeadlessHost()
        try host.mount(Search())
        try host.click(host.find(text: "Search"))
        #expect(host.find(text: "searching") != nil)
        #expect(host.tree.focused == host.find(kind: "input")?.id)
        try host.focus(host.findAll { $0.kind == "button" }.first)
        #expect(host.find(text: "idle") != nil, "focus leaving the field clears it")
    }
}

@MainActor
@Suite struct ShortcutTests {
    struct Editor: View {
        @State private var saves = 0
        @State private var sends = 0
        @State private var selects = 0
        @State private var shows = true
        @State private var locked = false

        var body: some View {
            VStack {
                Text("saves \(saves), sends \(sends), selects \(selects)")
                TextField("Note", text: .constant(""))
                if shows {
                    Button("Save") { saves += 1 }.keyboardShortcut("s").disabled(locked)
                }
                Button("Send") { sends += 1 }.keyboardShortcut(.return, modifiers: [])
                Button("Select") { selects += 1 }.keyboardShortcut("a")
                Button("Also save") { saves += 100 }.keyboardShortcut("s")
                Button("Lock") { locked.toggle() }
                Button("Hide") { shows = false }
            }
        }
    }

    private func listed(_ host: HeadlessHost) -> String? {
        if case .string(let names)? = host.tree.root.attributes["data-spar-shortcuts"] {
            return names
        }
        return nil
    }

    @Test func activeShortcutsAreListedOnTheRoot() throws {
        let host = HeadlessHost()
        try host.mount(Editor())
        #expect(listed(host) == "meta+s enter meta+a", "a duplicate isn't listed twice")
        #expect(host.tree.root.listeners["keydown"] != nil)
    }

    @Test func aShortcutClicksItsButtonAndTheFirstButtonWins() throws {
        let host = HeadlessHost()
        try host.mount(Editor())
        #expect(try host.press("s", modifiers: ["meta"]))
        #expect(host.find(text: "saves 1, sends 0, selects 0") != nil)
        #expect(try host.press("s") == false, "Command is part of the shortcut")
    }

    @Test func disabledAndRemovedButtonsGiveUpTheirShortcuts() throws {
        let host = HeadlessHost()
        try host.mount(Editor())
        try host.click(host.find(text: "Lock"))
        #expect(
            listed(host) == "meta+s enter meta+a",
            "a disabled button's shortcut stays listed, so the page forwards the key and Swift decides"
        )
        try host.press("s", modifiers: ["meta"])
        #expect(host.find(text: "saves 100, sends 0, selects 0") != nil)
        try host.click(host.find(text: "Hide"))
        try host.click(host.find(text: "Lock"))
        try host.press("s", modifiers: ["meta"])
        #expect(host.find(text: "saves 200, sends 0, selects 0") != nil)
    }

    @Test func aShortcutRightAfterAChangeSeesTheChange() throws {
        // Lock and Command-S arrive together, as a server's session can get them: the key must
        // go to the Save the lock left on, not the one it turned off.
        let host = HeadlessHost()
        try host.mount(Editor())
        try host.deliverTogether {
            try host.click(host.find(text: "Lock"))
            _ = try host.press("s", modifiers: ["meta"])
        }
        #expect(host.find(text: "saves 100, sends 0, selects 0") != nil)
    }

    struct Adder: View {
        @State private var text = ""
        @State private var added: [String] = []

        var body: some View {
            VStack {
                HStack {
                    TextField("Item", text: $text)
                    Button("Add") { added.append(text) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(text.isEmpty)
                }
                Text("added \(added.joined(separator: ","))")
            }
        }
    }

    @Test func aShortcutRightAfterTypingSeesTheTextThatEnablesIt() throws {
        // The text and Command-Return arrive together: the button is enabled by the text, which
        // the last pass has not yet rendered.
        let host = HeadlessHost()
        try host.mount(Adder())
        try host.focus(host.find(kind: "input"))
        try host.deliverTogether {
            try host.type("milk", into: host.find(kind: "input"))
            _ = try host.press("Enter", modifiers: ["meta"])
        }
        #expect(host.find(text: "added milk") != nil)
    }

    @Test func aShortcutOfAButtonThatStaysDisabledDoesNothing() throws {
        let host = HeadlessHost()
        try host.mount(Adder())
        try host.focus(host.find(kind: "input"))
        try host.press("Enter", modifiers: ["meta"])
        #expect(host.find(text: "added ") != nil, "an empty field leaves the button off")
        try host.type("milk", into: host.find(kind: "input"))
        try host.type("", into: host.find(kind: "input"))
        try host.press("Enter", modifiers: ["meta"])
        #expect(host.find(text: "added ") != nil)
    }

    @Test func aFocusedTextFieldKeepsTheKeysItNeeds() throws {
        let host = HeadlessHost()
        try host.mount(Editor())
        try host.focus(host.find(kind: "input"))
        #expect(try host.press("Enter") == false, "Return belongs to the field")
        #expect(try host.press("a", modifiers: ["meta"]) == false, "so does select all")
        #expect(try host.press("s", modifiers: ["meta"]), "Command-S doesn't")
        try host.focus(host.find(text: "Lock"))
        #expect(try host.press("Enter"))
        #expect(host.find(text: "saves 1, sends 1, selects 0") != nil)
    }

    struct Optional: View {
        @State private var shows = true

        var body: some View {
            VStack {
                if shows {
                    Button("Go") {}.keyboardShortcut("g")
                }
                Button("Remove") { shows = false }
            }
        }
    }

    @Test func theRootStopsListeningWhenNoShortcutsAreLeft() throws {
        let host = HeadlessHost()
        try host.mount(Optional())
        #expect(listed(host) == "meta+g")
        try host.click(host.find(text: "Remove"))
        #expect(listed(host) == nil)
        #expect(host.tree.root.listeners["keydown"] == nil)
    }
}

@MainActor
@Suite struct PlatformShortcutTests {
    struct Editor: View {
        var body: some View {
            VStack {
                Button("Save") {}.keyboardShortcut("s")
                Button("Export") {}.keyboardShortcut("e", modifiers: [.command, .shift])
                Button("Reload") {}.keyboardShortcut("r", modifiers: [.command, .control])
                Button("Find") {}.keyboardShortcut("f", modifiers: .control)
            }
        }
    }

    private func shortcuts(_ host: HeadlessHost) -> [String] {
        guard case .string(let names)? = host.tree.root.attributes["data-spar-shortcuts"] else {
            return []
        }
        return names.split(separator: " ").map(String.init)
    }

    @Test func commandIsCommandOnApplesPlatforms() throws {
        let host = HeadlessHost(
            diagnostics: .off, focusedValues: nil, overlayShortcut: false, platform: .apple)
        try host.mount(Editor())
        #expect(shortcuts(host) == ["meta+s", "meta+shift+e", "ctrl+meta+r", "ctrl+f"])
    }

    @Test func commandIsControlElsewhereAndStaysApartFromControlAlone() throws {
        let host = HeadlessHost(
            diagnostics: .off, focusedValues: nil, overlayShortcut: false, platform: .other)
        try host.mount(Editor())
        #expect(shortcuts(host) == ["ctrl+s", "ctrl+shift+e", "ctrl+shift+r", "ctrl+f"])
        #expect(try host.press("s", modifiers: ["ctrl"]))
    }

    @Test func theOverlaysShortcutIsControlAltShiftLElsewhere() throws {
        let host = HeadlessHost(
            diagnostics: .development, focusedValues: nil, overlayShortcut: true,
            platform: .other)
        try host.mount(Editor())
        #expect(shortcuts(host).contains("alt+ctrl+shift+l"))
        #expect(!shortcuts(host).contains { $0.contains("meta") })
    }
}
