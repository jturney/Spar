import Observation
import SparCore
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

@testable import SparMenus

@MainActor
@Observable
private final class Mailbox {
    var selected: Int?
    var showsHidden = false
    var sent = 0
}

private struct MailCommands: Commands {
    let mailbox: Mailbox

    var body: some Commands {
        CommandMenu("Mail") {
            Button("Send") { mailbox.sent += 1 }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(mailbox.selected == nil)
            Toggle("Show Hidden", isOn: Bindable(mailbox).showsHidden)
        }
    }
}

@MainActor
@Suite struct CommandsMenuBarTests {
    private func mount(
        _ mailbox: Mailbox, platform: MenuPlatform,
        performed: @escaping @MainActor (StandardCommand) -> Void = { _ in }
    ) throws -> HeadlessHost {
        let bar = CommandsMenuBar(
            appName: "Post", commandSources: [{ MailCommands(mailbox: mailbox) }],
            platform: platform, keyWindow: KeyWindowValues(), performStandard: performed)
        // A Windows page says "other" in its hello, so `.command` is Ctrl there.
        let host = HeadlessHost(
            focusedValues: nil, platform: platform == .windows ? .other : .apple)
        try host.mount(MenuBarRoot(menuBar: bar, content: Text("inbox")))
        return host
    }

    private func titles(_ host: HeadlessHost) -> [String] {
        host.findAll { $0.attributes["aria-haspopup"] == .string("menu") }.map { host.text(of: $0) }
    }

    private func item(_ host: HeadlessHost, _ title: String) -> HeadlessNode? {
        host.findAll {
            ($0.attributes["role"] == .string("menuitem")
                || $0.attributes["role"] == .string("menuitemcheckbox"))
                && host.text(of: $0).hasPrefix(title)
        }.first
    }

    @Test func inTheBrowserTheBarHoldsOnlyTheAppsCommands() throws {
        let host = try mount(Mailbox(), platform: .web)
        let bar = try #require(host.find(role: "menubar"))
        #expect(bar.classes.contains("spar-menubar"))
        #expect(bar.attributes["aria-keyshortcuts"] == nil, "F10 and Alt stay the browser's")
        #expect(titles(host) == ["Mail"])
        // The bar comes before the app's content, at the root.
        #expect(host.tree.root.children.first == bar.id)
        #expect(host.find(text: "inbox") != nil)
    }

    @Test func itemsFollowTheModelAndChoosingRunsTheCommand() async throws {
        let mailbox = Mailbox()
        let host = try mount(mailbox, platform: .web)
        #expect(item(host, "Send")?.attributes["aria-disabled"] == .string("true"))
        mailbox.selected = 3
        try await host.settle()
        #expect(item(host, "Send")?.attributes["aria-disabled"] == nil)
        try host.click(item(host, "Send"))
        #expect(mailbox.sent == 1)
        // The command's shortcut works in the page.
        #expect(try host.press("d", modifiers: ["meta", "shift"]))
        #expect(mailbox.sent == 2)
        try host.click(item(host, "Show Hidden"))
        try await host.settle()
        #expect(mailbox.showsHidden)
        #expect(item(host, "Show Hidden")?.attributes["aria-checked"] == .string("true"))
    }

    @Test func aShortcutTheBrowserKeepsIsReported() throws {
        struct NewWindow: Commands {
            var body: some Commands {
                CommandMenu("Window") {
                    Button("New Window") {}.keyboardShortcut("n")
                    Button("Next Tab") {}.keyboardShortcut("]", modifiers: [.command, .shift])
                }
            }
        }
        let bar = CommandsMenuBar(
            appName: "Post", commandSources: [{ NewWindow() }], platform: .web,
            keyWindow: KeyWindowValues())
        let host = HeadlessHost(focusedValues: nil)
        try host.mount(MenuBarRoot(menuBar: bar, content: Text("inbox")))
        #expect(
            host.warnings == [
                "the browser keeps ⌘N for itself, so Window > New Window can't be chosen with it in the page"
            ])
    }

    @Test func onWindowsTheBarHasTheStandardMenusAndAccessKeys() throws {
        var performed: [StandardCommand] = []
        let host = try mount(Mailbox(), platform: .windows) { performed.append($0) }
        #expect(titles(host) == ["File", "Edit", "Mail", "Help"])
        let bar = try #require(host.find(role: "menubar"))
        #expect(bar.attributes["aria-keyshortcuts"] == .string("F10 Alt"))
        let keys = host.findAll { $0.attributes["aria-haspopup"] == .string("menu") }
            .map { $0.attributes["aria-keyshortcuts"] }
        #expect(keys == [.string("Alt+F"), .string("Alt+E"), .string("Alt+M"), .string("Alt+H")])

        // Copy shows its keys, which the page handles itself, and runs the host's Copy when
        // chosen; Close's keys are the app's.
        let copy = try #require(item(host, "Copy"))
        #expect(host.text(of: copy) == "CopyCtrl+C")
        #expect(try !host.press("c", modifiers: ["ctrl"]), "the page handles Ctrl+C itself")
        try host.click(copy)
        #expect(performed == [.copy])
        #expect(try host.press("w", modifiers: ["ctrl"]))
        #expect(performed == [.copy, .close])
    }
}
