import SparCore
import SparHeadless
import SparProtocol
import Testing

@MainActor
private final class Log {
    var entries: [String] = []
}

private struct Counter: View {
    let name: String
    @State private var count = 0

    var body: some View {
        VStack {
            Text("\(name) \(count)")
            Button("Count") { count += 1 }
        }
    }
}

private struct EditForm: View {
    @Binding var locked: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            Counter(name: "sheet")
            Toggle("Locked", isOn: $locked)
            Button("Done") { dismiss() }
            Button("Save") {}.keyboardShortcut("s")
        }
        .interactiveDismissDisabled(locked)
    }
}

private struct SheetHost: View {
    let log: Log
    @State private var isPresented = false
    @State private var locked = false

    var body: some View {
        VStack {
            Button("Open") { isPresented = true }
            Button("New") { log.entries.append("new") }.keyboardShortcut("n")
            Button("Save behind") { log.entries.append("save behind") }.keyboardShortcut("s")
        }
        .sheet(isPresented: $isPresented, onDismiss: { log.entries.append("dismissed") }) {
            EditForm(locked: $locked)
        }
    }
}

private struct Record: Identifiable, Hashable {
    let id: Int
}

private struct ItemHost: View {
    let log: Log
    @State private var record: Record?

    var body: some View {
        VStack {
            Button("Open 1") { record = Record(id: 1) }
            Button("Open 2") { record = Record(id: 2) }
        }
        .sheet(item: $record, onDismiss: { log.entries.append("dismissed") }) { record in
            VStack {
                Counter(name: "record \(record.id)")
                Button("Next") { self.record = Record(id: record.id + 1) }
            }
        }
    }
}

private struct AlertHost: View {
    let log: Log
    var destructiveOnly = false
    @State private var isPresented = false
    @State private var confirming = false
    @State private var plain = false

    var body: some View {
        VStack {
            Button("Ask") { isPresented = true }
            Button("Confirm") { confirming = true }
            Button("Plain") { plain = true }
        }
        .alert("Delete 3 records?", isPresented: $isPresented) {
            Button("Delete", role: .destructive) { log.entries.append("delete") }
            Button("Keep", role: .cancel) { log.entries.append("keep") }
        } message: {
            Text("This can't be undone.")
        }
        .confirmationDialog("Discard changes?", isPresented: $confirming) {
            Button("Discard") { log.entries.append("discard") }
        }
        .alert("Saved", isPresented: $plain) {}
    }
}

@MainActor
@Suite struct PresentationTests {
    private func click(_ host: HeadlessHost, _ label: String) throws {
        try host.click(host.find(text: label))
        try host.flushUpdates()
    }

    private func texts(_ host: HeadlessHost, in node: HeadlessNode?) -> [String] {
        guard let node else { return [] }
        return node.children.compactMap { host.tree.nodes[$0] }.flatMap { child -> [String] in
            child.isText ? [child.text ?? ""] : texts(host, in: child)
        }
    }

    private func focusedText(_ host: HeadlessHost) -> String? {
        host.tree.focused.flatMap { host.tree.nodes[$0] }.map { host.text(of: $0) }
    }

    @Test func aSheetOpensAsAModalDialogAndClosesThroughItsBinding() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(SheetHost(log: log))
        #expect(host.topDialog == nil)
        #expect(host.find(kind: "dialog") == nil, "a closed sheet isn't in the page")

        try click(host, "Open")
        let dialog = try #require(host.topDialog)
        #expect(dialog.kind == "dialog")
        #expect(dialog.classes.contains("spar-sheet"))
        #expect(host.lastOps.contains { $0.hasSuffix(#""showModal""#) })
        #expect(focusedText(host) == "Count", "the focus moves to the sheet's first control")

        try click(host, "Done")
        #expect(host.topDialog == nil)
        #expect(host.find(kind: "dialog") == nil)
        #expect(log.entries == ["dismissed"])
        #expect(focusedText(host) == "Open", "the focus returns to the control that opened it")
        let ops = host.lastOps
        let close = try #require(ops.firstIndex { $0.hasSuffix(#""close""#) })
        let remove = try #require(ops.firstIndex { $0.hasPrefix("remove") })
        #expect(close < remove, "the dialog closes before it's removed")
    }

    @Test func aSheetsStateLastsOnePresentation() throws {
        let host = HeadlessHost()
        try host.mount(SheetHost(log: Log()))
        try click(host, "Open")
        try click(host, "Count")
        #expect(host.find(text: "sheet 1") != nil)
        try host.pressEscape()
        try host.flushUpdates()
        try click(host, "Open")
        #expect(host.find(text: "sheet 0") != nil)
    }

    @Test func escapeClosesASheetUnlessItsContentHoldsItOpen() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(SheetHost(log: log))
        try click(host, "Open")
        try click(host, "Locked")
        for _ in 0..<2 {
            #expect(try host.pressEscape())
            try host.flushUpdates()
            #expect(host.topDialog != nil, "a held sheet stays open, however often Escape comes")
        }
        #expect(log.entries.isEmpty)

        try click(host, "Locked")
        try host.pressEscape()
        try host.flushUpdates()
        #expect(host.topDialog == nil)
        #expect(log.entries == ["dismissed"])
    }

    @Test func escapeRightAfterAChangeSeesTheChange() throws {
        // The change and Escape arrive together, as a server's session can get them: Escape
        // must act on the sheet as the change left it, held open.
        let log = Log()
        let host = HeadlessHost()
        try host.mount(SheetHost(log: log))
        try click(host, "Open")
        try host.deliverTogether {
            try host.click(host.find(text: "Locked"))
            try host.pressEscape()
        }
        #expect(host.topDialog != nil, "Escape closed a sheet its content held open")
        #expect(log.entries.isEmpty)
    }

    @Test func onlyTheTopmostDialogsShortcutsWork() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(SheetHost(log: log))
        #expect(try host.press("n", modifiers: ["meta"]))
        try click(host, "Open")
        #expect(
            try !host.press("n", modifiers: ["meta"]), "a shortcut behind the sheet is out of reach"
        )
        #expect(try host.press("s", modifiers: ["meta"]))
        #expect(log.entries == ["new"], "the sheet's Save, not the one behind it")
    }

    @Test func anItemSheetSwapsItsContentWithoutClosing() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(ItemHost(log: log))
        try click(host, "Open 1")
        let dialog = try #require(host.topDialog)
        try click(host, "Count")
        #expect(host.find(text: "record 1 1") != nil)

        try click(host, "Next")
        #expect(host.topDialog?.id == dialog.id, "the same dialog stays open")
        #expect(host.find(text: "record 2 0") != nil, "the new item's content starts fresh")
        #expect(log.entries.isEmpty)

        try host.pressEscape()
        try host.flushUpdates()
        #expect(host.topDialog == nil)
        #expect(log.entries == ["dismissed"])
    }

    @Test func anAlertPutsCancelFirstAndNeverDefaultsToDestruction() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(AlertHost(log: log))
        try click(host, "Ask")
        let dialog = try #require(host.topDialog)
        #expect(dialog.classes.contains("spar-alert"))
        #expect(dialog.attributes["role"] == .string("alertdialog"))
        #expect(dialog.attributes["aria-label"] == .string("Delete 3 records?"))
        #expect(
            texts(host, in: dialog) == [
                "Delete 3 records?", "This can't be undone.", "Keep", "Delete",
            ])
        #expect(focusedText(host) == "Keep", "Return mustn't destroy anything")
        let delete = try #require(
            host.findAll { $0.kind == "button" && host.text(of: $0) == "Delete" }.first)
        #expect(delete.classes.contains("spar-button-destructive"))

        try click(host, "Delete")
        #expect(host.topDialog == nil, "any button closes the alert")
        #expect(log.entries == ["delete"])
        #expect(focusedText(host) == "Ask")

        try click(host, "Ask")
        try host.pressEscape()
        try host.flushUpdates()
        #expect(host.topDialog == nil)
        #expect(log.entries == ["delete", "keep"], "Escape runs the cancel button")
    }

    @Test func alertsAndConfirmationDialogsFillInTheirButtons() throws {
        let log = Log()
        let host = HeadlessHost()
        try host.mount(AlertHost(log: log))
        try click(host, "Plain")
        #expect(texts(host, in: host.topDialog) == ["Saved", "OK"])
        #expect(focusedText(host) == "OK")
        try click(host, "OK")

        try click(host, "Confirm")
        #expect(texts(host, in: host.topDialog) == ["Discard changes?", "Cancel", "Discard"])
        #expect(focusedText(host) == "Discard")
        try host.pressEscape()
        try host.flushUpdates()
        #expect(host.topDialog == nil)
        #expect(log.entries.isEmpty)
    }

    @Test func aSheetGoesWithTheViewThatPresentsIt() throws {
        struct Outer: View {
            @State var shows = true
            var body: some View {
                VStack {
                    Button("Hide") { shows = false }
                    if shows {
                        SheetHost(log: Log())
                    }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Outer())
        try click(host, "Open")
        #expect(host.topDialog != nil)
        // The sheet covers the page, so hide it from Swift, as a model change would.
        try host.click(host.find(text: "Hide"))
        try host.flushUpdates()
        #expect(host.topDialog == nil)
        #expect(host.find(kind: "dialog") == nil)
        #expect(host.lastOps.contains { $0.hasSuffix(#""close""#) })
    }

    @Test func aFocusedFieldInASheetGetsTheFocusAfterItOpens() throws {
        struct Search: View {
            @State var isPresented = false
            @FocusState var focused: Bool
            @State var text = ""
            var body: some View {
                Button("Find") { isPresented = true }
                    .sheet(isPresented: $isPresented) {
                        VStack {
                            Button("Options") {}
                            TextField("Search", text: $text).focused($focused)
                        }
                        .onAppear { focused = true }
                    }
            }
        }
        let host = HeadlessHost()
        try host.mount(Search())
        try click(host, "Find")
        try host.flushUpdates()
        #expect(host.tree.focused.flatMap { host.tree.nodes[$0] }?.kind == "input")
    }
}
