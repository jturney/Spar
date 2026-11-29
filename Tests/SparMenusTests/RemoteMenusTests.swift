import Foundation
import Observation
import SparCore
import SparRuntime
import Testing

@testable import SparMenus

@MainActor
@Observable
private final class Counter {
    var count = 0
    var isOn = false
    var label = "Plain"
}

private struct CounterCommands: Commands {
    let counter: Counter

    var body: some Commands {
        CommandMenu("Count") {
            Button("Add") { counter.count += 1 }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button(counter.label) {}
            Toggle("On", isOn: Bindable(counter).isOn)
        }
    }
}

/// Waits for the rebuilds that Observation schedules on the main actor.
@MainActor
private func settle() async {
    for _ in 0..<5 {
        await Task.yield()
    }
}

@MainActor
@Suite struct RemoteMenusTests {
    private func menus(_ counter: Counter, sent: @escaping @MainActor (RemoteMenuBar) -> Void)
        -> RemoteMenus
    {
        RemoteMenus(
            appName: "Tally", commandSources: [{ CounterCommands(counter: counter) }],
            keyWindow: KeyWindowValues(), platform: .macOS, send: sent)
    }

    private func latest(_ bars: [RemoteMenuBar]) throws -> RemoteMenuBar {
        try #require(bars.last)
    }

    private func id(_ title: String, in bar: RemoteMenuBar) throws -> String {
        try #require(command(title, in: bar))
    }

    private func command(_ title: String, in bar: RemoteMenuBar) -> String? {
        for menu in bar.menus {
            for case .command(let id, let itemTitle, _, _, _) in menu.items where itemTitle == title
            {
                return id
            }
        }
        return nil
    }

    @Test func theMenuBarIsMacOSsWithTheAppsCommandsAndTheirShortcuts() throws {
        var bars: [RemoteMenuBar] = []
        let counter = Counter()
        _ = menus(counter) { bars.append($0) }
        let bar = try #require(bars.first)
        #expect(bars.count == 1)
        #expect(bar.version == 1)
        #expect(bar.menus.map(\.title) == ["Tally", "File", "Edit", "Count", "Window"])
        let count = try #require(bar.menus.first { $0.title == "Count" })
        #expect(
            count.items.first
                == .command(
                    id: "1.0", title: "Add",
                    shortcut: RemoteMenuBar.Shortcut(
                        KeyboardShortcut("k", modifiers: [.command, .shift])),
                    isEnabled: true, isOn: false))
        #expect(
            bar.menus[0].items.last
                == .standard(
                    .quit, title: "Quit Tally",
                    shortcut: RemoteMenuBar.Shortcut(KeyboardShortcut("q"))))
    }

    @Test func aChosenCommandRunsByItsId() throws {
        var bars: [RemoteMenuBar] = []
        let counter = Counter()
        let remote = menus(counter) { bars.append($0) }
        let add = try id("Add", in: try latest(bars))
        #expect(remote.perform(add))
        #expect(counter.count == 1)
        #expect(!remote.perform("1.99"))
        #expect(!remote.perform("not an id"))
    }

    @Test func aChangeTheMenusShowIsSentAsANewVersionAndOnlyTheLastTwoVersionsIdsWork() async throws
    {
        var bars: [RemoteMenuBar] = []
        let counter = Counter()
        let remote = menus(counter) { bars.append($0) }
        let oldAdd = try id("Add", in: try latest(bars))
        counter.label = "Fancy"
        await settle()
        #expect(bars.count == 2)
        let bar = try latest(bars)
        #expect(bar.version == 2)
        #expect(command("Fancy", in: bar) != nil)
        // A command chosen from the bar before, as the new one was on its way, still runs.
        #expect(remote.perform(oldAdd))
        #expect(counter.count == 1)
        #expect(remote.perform(try id("Add", in: bar)))
        #expect(counter.count == 2)
        // One from two bars back doesn't.
        counter.label = "Plainer"
        await settle()
        #expect(bars.count == 3)
        #expect(!remote.perform(oldAdd))
        #expect(counter.count == 2)

        // A toggle's checkmark follows its value.
        #expect(remote.perform(try id("On", in: try latest(bars))))
        await settle()
        let toggled = try #require(bars.last?.menus.first { $0.title == "Count" })
        #expect(
            toggled.items.contains {
                if case .command(_, "On", _, _, true) = $0 { return true }
                return false
            })
    }

    @Test func aRebuildThatShowsTheSameIsntSentAndKeepsItsIds() async throws {
        var bars: [RemoteMenuBar] = []
        let counter = Counter()
        let remote = menus(counter) { bars.append($0) }
        let add = try id("Add", in: try latest(bars))
        // Adding reads nothing the menus show, but the commands' body reads the label, which is
        // set to what it was.
        counter.label = "Plain"
        await settle()
        #expect(bars.count == 1)
        #expect(remote.perform(add))
        #expect(counter.count == 1)
    }

    @Test func theMenuBarsJSONIsWhatTheTransportDocuments() throws {
        let bar = RemoteMenuBar(
            version: 3,
            menus: [
                .init(
                    title: "Station",
                    items: [
                        .command(
                            id: "3.0", title: "New Station",
                            shortcut: RemoteMenuBar.Shortcut(
                                KeyboardShortcut("n", modifiers: [.command, .option])),
                            isEnabled: true, isOn: false),
                        .separator,
                        .standard(
                            .close, title: "Close",
                            shortcut: RemoteMenuBar.Shortcut(KeyboardShortcut("w"))),
                    ])
            ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(bar), as: UTF8.self)
        #expect(
            json
                == #"{"menus":[{"items":[{"checked":false,"command":"3.0","enabled":true,"shortcut":{"key":"n","modifiers":["command","option"]},"title":"New Station"},{"separator":true},{"shortcut":{"key":"w","modifiers":["command"]},"standard":"close","title":"Close"}],"title":"Station"}],"version":3}"#
        )
        #expect(try JSONDecoder().decode(RemoteMenuBar.self, from: Data(json.utf8)) == bar)
    }

    @Test func aMenuItemThatIsntOneOfTheThreeKindsDoesntDecode() {
        for json in [
            #"{"title":"Nothing"}"#, #"{"standard":"launch","title":"Launch"}"#,
            #"{"separator":false}"#,
        ] {
            #expect(throws: (any Error).self, "\(json)") {
                try JSONDecoder().decode(RemoteMenuBar.Item.self, from: Data(json.utf8))
            }
        }
    }

    @Test func aShortcutWithAnUnknownModifierOrNotOneKeyIsNone() {
        let unknown = try? JSONDecoder().decode(
            RemoteMenuBar.Shortcut.self, from: Data(#"{"key":"k","modifiers":["hyper"]}"#.utf8))
        #expect(unknown != nil)
        #expect(unknown?.keyboardShortcut == nil)
        let long = try? JSONDecoder().decode(
            RemoteMenuBar.Shortcut.self, from: Data(#"{"key":"kk","modifiers":[]}"#.utf8))
        #expect(long?.keyboardShortcut == nil)
        #expect(
            RemoteMenuBar.Shortcut(KeyboardShortcut("k", modifiers: [.control])).keyboardShortcut
                == KeyboardShortcut("k", modifiers: [.control]))
    }
}
