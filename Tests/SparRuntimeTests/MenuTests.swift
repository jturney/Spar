import Observation
import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

@MainActor
@Observable
private final class Sorting {
    var order = "none"
    var descending = false
}

private struct SortMenu: View {
    let sorting: Sorting
    var disabled = false

    var body: some View {
        VStack {
            Text("sorted by \(sorting.order)")
            Menu("Sort") {
                Button("By Name") { sorting.order = "name" }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("By Date") { sorting.order = "date" }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(true)
                Divider()
                Toggle("Descending", isOn: Bindable(sorting).descending)
            }
            .disabled(disabled)
        }
    }
}

@MainActor
@Suite struct MenuTests {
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

    @Test func aMenuIsAButtonThenAListOfItemsInARIAsTerms() throws {
        let host = HeadlessHost()
        try host.mount(SortMenu(sorting: Sorting()))
        let button = try #require(
            host.findAll { $0.attributes["aria-haspopup"] == .string("menu") }.first)
        #expect(button.kind == "button")
        #expect(button.attributes["aria-expanded"] == .string("false"))
        #expect(host.text(of: button) == "Sort")
        let menu = try #require(host.find(role: "menu"))
        #expect(menu.attributes["popover"] == .string("auto"))
        // The menu comes right after its button, as the renderer expects.
        let parent = try #require(host.findAll { $0.children.contains(button.id) }.first)
        let index = try #require(parent.children.firstIndex(of: button.id))
        #expect(parent.children[index + 1] == menu.id)

        #expect(
            items(host).map { $0.attributes["role"] } == [
                .string("menuitem"), .string("menuitem"), .string("separator"),
                .string("menuitemcheckbox"),
            ])
        let name = try #require(item(host, "By Name"))
        #expect(host.text(of: name) == "By Name⇧⌘N", "the shortcut follows the title")
        #expect(name.listeners["click"] != nil)
        let date = try #require(item(host, "By Date"))
        #expect(date.attributes["aria-disabled"] == .string("true"))
        #expect(date.listeners["click"] == nil, "a disabled command can't be chosen")
        let descending = try #require(item(host, "Descending"))
        #expect(descending.attributes["aria-checked"] == .string("false"))
    }

    @Test func choosingRunsTheCommandAndTheCheckmarkFollowsTheModel() async throws {
        let sorting = Sorting()
        let host = HeadlessHost()
        try host.mount(SortMenu(sorting: sorting))
        try host.click(item(host, "By Name"))
        try await host.settle()
        #expect(sorting.order == "name")
        #expect(host.find(text: "sorted by name") != nil)

        try host.click(item(host, "Descending"))
        try await host.settle()
        #expect(sorting.descending)
        #expect(item(host, "Descending")?.attributes["aria-checked"] == .string("true"))
    }

    @Test func anAvailableCommandsShortcutWorksAndADisabledOnesDoesnt() async throws {
        let sorting = Sorting()
        let host = HeadlessHost()
        try host.mount(SortMenu(sorting: sorting))
        #expect(try host.press("n", modifiers: ["meta", "shift"]))
        try await host.settle()
        #expect(sorting.order == "name")
        #expect(try !host.press("d", modifiers: ["meta", "shift"]), "By Date is disabled")
        #expect(sorting.order == "name")
    }

    @Test func disablingTheMenuDisablesEveryCommand() throws {
        let host = HeadlessHost()
        try host.mount(SortMenu(sorting: Sorting(), disabled: true))
        let commands = items(host).filter { $0.attributes["role"] != .string("separator") }
        #expect(commands.count == 3)
        #expect(commands.allSatisfy { $0.attributes["aria-disabled"] == .string("true") })
        #expect(try !host.press("n", modifiers: ["meta", "shift"]))
    }

    @Test func shortcutsReadAsEachPlatformWritesThem() {
        let save = KeyboardShortcut("s", modifiers: [.command, .shift])
        #expect(shortcutLabel(save, on: .apple) == "⇧⌘S")
        #expect(shortcutLabel(save, on: .other) == "Ctrl+Shift+S")
        let back = KeyboardShortcut(.leftArrow, modifiers: .option)
        #expect(shortcutLabel(back, on: .apple) == "⌥←")
        #expect(shortcutLabel(back, on: .other) == "Alt+Left")
        let overlay = KeyboardShortcut("l", modifiers: [.control, .option, .command])
        #expect(shortcutLabel(overlay, on: .apple) == "⌃⌥⌘L")
        #expect(shortcutLabel(overlay, on: .other) == "Ctrl+Shift+Alt+L")
    }
}
