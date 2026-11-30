import Observation
import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Observable
private final class Notes {
    var last = "none"
    var pinned = false
}

private struct Row: View {
    let notes: Notes
    var disabled = false

    var body: some View {
        HStack {
            Text("Note")
            Button("Open") { notes.last = "open" }
        }
        .contextMenu {
            Button("Rename") { notes.last = "rename" }
                .keyboardShortcut("r", modifiers: .command)
            Button("Archive") { notes.last = "archive" }.disabled(true)
            Divider()
            Toggle("Pinned", isOn: Bindable(notes).pinned)
            if notes.last == "none" {
                Button("Delete", role: .destructive) { notes.last = "delete" }
            }
        }
        .disabled(disabled)
    }
}

@MainActor
@Suite struct ContextMenuTests {
    private func items(_ host: HeadlessHost) -> [HeadlessNode] {
        host.findAll {
            $0.attributes["role"] == .string("menuitem")
                || $0.attributes["role"] == .string("menuitemcheckbox")
                || $0.attributes["role"] == .string("separator")
        }
    }

    private func item(_ host: HeadlessHost, _ title: String) -> HeadlessNode? {
        items(host).first { host.text(of: $0).hasPrefix(title) }
    }

    @Test func theAnchorWrapsTheContentAndTheMenuIsItsLastChild() throws {
        let host = HeadlessHost()
        try host.mount(Row(notes: Notes()))
        let anchor = try #require(
            host.findAll { $0.attributes["data-spar-contextmenu"] != nil }.first)
        #expect(anchor.kind == "div")
        #expect(anchor.classes.contains("spar-contextmenu-anchor"))
        let menu = try #require(host.find(role: "menu"))
        #expect(menu.attributes["popover"] == .string("auto"))
        #expect(anchor.children.last == menu.id, "the menu is the anchor's last child")
        #expect(anchor.children.count == 2, "the content is one element before it")
        #expect(
            host.findAll { $0.attributes["aria-haspopup"] != nil }.isEmpty,
            "nothing on the content claims a popup")
    }

    @Test func itemsAreReadThroughAnyStructureWithTheirRoles() throws {
        let host = HeadlessHost()
        try host.mount(Row(notes: Notes()))
        #expect(
            items(host).map { $0.attributes["role"] } == [
                .string("menuitem"), .string("menuitem"), .string("separator"),
                .string("menuitemcheckbox"), .string("menuitem"),
            ])
        let archive = try #require(item(host, "Archive"))
        #expect(archive.attributes["aria-disabled"] == .string("true"))
        #expect(archive.listeners["click"] == nil)
        let delete = try #require(item(host, "Delete"))
        #expect(delete.classes.contains("spar-menu-item-destructive"))
        #expect(
            try #require(item(host, "Rename")).classes.contains("spar-menu-item-destructive")
                == false)
    }

    @Test func aShortcutIsShownButNotRegistered() async throws {
        let notes = Notes()
        let host = HeadlessHost()
        try host.mount(Row(notes: notes))
        let rename = try #require(item(host, "Rename"))
        #expect(host.text(of: rename) == "Rename⌘R")
        #expect(try !host.press("r", modifiers: ["meta"]), "no shortcut is registered")
        try await host.settle()
        #expect(notes.last == "none", "the shortcut doesn't fire the menu's command")
    }

    @Test func choosingRunsTheCommand() async throws {
        let notes = Notes()
        let host = HeadlessHost()
        try host.mount(Row(notes: notes))
        try host.click(item(host, "Pinned"))
        try await host.settle()
        #expect(notes.pinned)
        #expect(try #require(item(host, "Pinned")).attributes["aria-checked"] == .string("true"))
        try host.click(item(host, "Rename"))
        try await host.settle()
        #expect(notes.last == "rename")
        #expect(item(host, "Delete") == nil, "the items follow the model")
    }

    @Test func disablingTheViewDisablesEveryItem() throws {
        let host = HeadlessHost()
        try host.mount(Row(notes: Notes(), disabled: true))
        for command in items(host) where command.attributes["role"] != .string("separator") {
            #expect(command.attributes["aria-disabled"] == .string("true"))
            #expect(command.listeners["click"] == nil)
        }
    }
}
