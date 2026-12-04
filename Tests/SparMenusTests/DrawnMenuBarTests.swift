import Observation
import SparCore
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

@testable import SparMenus

/// What the server's session puts in its menus.
private struct SessionCommands: Commands {
    var body: some Commands {
        CommandMenu("Station") {
            Button("New Station") {}.keyboardShortcut("n", modifiers: [.command, .option])
            Button("Pinned") {}
        }
    }
}

@MainActor
@Observable
private final class Tools {
    var runs = 0
    var label = "Local Tool"
    var isOn = false
}

/// What the desktop app adds of its own.
private struct AppCommands: Commands {
    let tools: Tools

    var body: some Commands {
        CommandMenu("Tools") {
            Button(tools.label) { tools.runs += 1 }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Toggle("Verbose", isOn: Bindable(tools).isOn)
        }
    }
}

@MainActor
private func settle() async {
    for _ in 0..<5 {
        await Task.yield()
    }
}

@MainActor
@Suite struct DrawnMenuBarTests {
    /// The session's Windows bar, as it sends it, at `version`.
    private func session(version: Int = 1) throws -> RemoteMenuBar {
        var bars: [RemoteMenuBar] = []
        let menus = RemoteMenus(
            appName: "Stations", commandSources: [{ SessionCommands() }],
            keyWindow: KeyWindowValues(), platform: .windows, send: { bars.append($0) })
        _ = menus
        var bar = try #require(bars.last)
        bar.version = version
        return bar
    }

    private func merged(
        _ tools: Tools, sent: @escaping @MainActor (RemoteMenuBar) -> Void
    ) -> MergedMenuBar {
        MergedMenuBar(
            commandSources: [{ AppCommands(tools: tools) }], keyWindow: KeyWindowValues(),
            send: sent)
    }

    private func command(_ title: String, in bar: RemoteMenuBar) -> String? {
        for menu in bar.menus {
            for case .command(let id, let itemTitle, _, _, _) in menu.items
            where itemTitle.hasPrefix(title) {
                return id
            }
        }
        return nil
    }

    // MARK: The desktop app's merge

    @Test func theSessionsMenusAreMergedWithTheAppsAndKeepTheirIds() throws {
        var bars: [RemoteMenuBar] = []
        let bar = merged(Tools()) { bars.append($0) }
        #expect(bars.isEmpty, "nothing is sent before the session's menus come")
        let from = try session(version: 4)
        bar.update(session: from)

        let sent = try #require(bars.last)
        #expect(sent.version == 4, "it carries the version of the session's bar")
        // The app's menu goes before Help, as on macOS and Linux.
        #expect(sent.menus.map(\.title) == ["File", "Edit", "Station", "Tools", "Help"])
        let sessionID = try #require(command("New Station", in: from))
        #expect(command("New Station", in: sent) == sessionID)
        let appID = try #require(command("Local Tool", in: sent))
        #expect(appID.hasPrefix("app:"))
        // The standard items stay standard.
        let file = try #require(sent.menus.first)
        guard case .standard(.quit, _, _) = file.items.last else {
            Issue.record("File doesn't end with Exit")
            return
        }
    }

    @Test func anAppItemRunsHereAndTheSessionsItemsDoNot() throws {
        var bars: [RemoteMenuBar] = []
        let tools = Tools()
        let bar = merged(tools) { bars.append($0) }
        bar.update(session: try session())
        let sent = try #require(bars.last)
        let appID = try #require(command("Local Tool", in: sent))
        #expect(bar.perform(appID))
        #expect(tools.runs == 1)
        // An id the session issued is the session's to run, and one from nowhere is nobody's.
        let sessionID = try #require(command("New Station", in: sent))
        #expect(!bar.perform(sessionID))
        #expect(!bar.perform("app:9.9"))
        #expect(!bar.perform("app:1"))
        #expect(!bar.perform("app:x.y"))
        #expect(tools.runs == 1)
    }

    @Test func theBarIsMergedAgainWhenWhatTheAppsCommandsReadChanges() async throws {
        var bars: [RemoteMenuBar] = []
        let tools = Tools()
        let bar = merged(tools) { bars.append($0) }
        bar.update(session: try session(version: 2))
        let before = bars.count
        tools.label = "Renamed Tool"
        await settle()
        #expect(bars.count == before + 1)
        let sent = try #require(bars.last)
        #expect(sent.version == 2, "the session's bar is the same one")
        #expect(command("Renamed Tool", in: sent) != nil)

        // A change the bar doesn't show sends nothing.
        tools.runs += 1
        await settle()
        #expect(bars.count == before + 1)
    }

    @Test func aCommandFromTheBarBeforeTheLatestStillRunsButNotOlderOnes() async throws {
        var bars: [RemoteMenuBar] = []
        let tools = Tools()
        let bar = merged(tools) { bars.append($0) }
        bar.update(session: try session())
        let firstBar = try #require(bars.last)
        let first = try #require(command("Local Tool", in: firstBar))
        tools.label = "Second"
        await settle()
        let secondBar = try #require(bars.last)
        let second = try #require(command("Second", in: secondBar))
        #expect(first != second)
        #expect(bar.perform(first), "the user chose it as the next bar was on its way")
        tools.label = "Third"
        await settle()
        #expect(!bar.perform(first))
        #expect(bar.perform(second))
        #expect(tools.runs == 2)
    }

    @Test func aFreshSessionsMenusAreSentEvenWhenTheyEqualTheLastOnes() throws {
        var bars: [RemoteMenuBar] = []
        let bar = merged(Tools()) { bars.append($0) }
        let from = try session()
        bar.update(session: from)
        bar.update(session: from)
        #expect(bars.count == 2)
    }

    // MARK: The session's drawing

    private func drawn(
        _ model: DrawnMenuModel, chosen: @escaping @MainActor (String) -> Void,
        performed: @escaping @MainActor (StandardCommand) -> Void = { _ in }
    ) throws -> HeadlessHost {
        let fallback = CommandsMenuBar(
            appName: "Stations", commandSources: [{ SessionCommands() }], platform: .windows,
            keyWindow: KeyWindowValues())
        // A Windows page says "other" in its hello, so `.command` is Ctrl there.
        let host = HeadlessHost(focusedValues: nil, platform: .other)
        try host.mount(
            MenuBarRoot(
                menuBar: SessionDrawnMenuBar(
                    model: model, fallback: fallback, choose: chosen, performStandard: performed),
                content: Text("inbox")))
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

    /// The merged bar the desktop app would send for the session's `version`.
    private func mergedBar(version: Int, _ tools: Tools = Tools()) throws -> RemoteMenuBar {
        var bars: [RemoteMenuBar] = []
        let bar = merged(tools) { bars.append($0) }
        bar.update(session: try session(version: version))
        return try #require(bars.last)
    }

    @Test func untilTheDesktopAppSendsABarThePageDrawsTheSessionsOwn() async throws {
        let model = DrawnMenuModel()
        let host = try drawn(model) { _ in }
        #expect(titles(host) == ["File", "Edit", "Station", "Help"])

        #expect(model.draw(try mergedBar(version: 1), session: 1))
        try await host.settle()
        #expect(titles(host) == ["File", "Edit", "Station", "Tools", "Help"])
        let bar = try #require(host.find(role: "menubar"))
        #expect(bar.attributes["aria-keyshortcuts"] == .string("F10 Alt"))
    }

    @Test func chosenItemsGoToWhereTheyRun() async throws {
        let model = DrawnMenuModel()
        var chosen: [String] = []
        var performed: [StandardCommand] = []
        let host = try drawn(
            model, chosen: { chosen.append($0) }, performed: { performed.append($0) })
        let bar = try mergedBar(version: 1)
        model.draw(bar, session: 1)
        try await host.settle()

        try host.click(item(host, "New Station"))
        try host.click(item(host, "Local Tool"))
        let station = try #require(command("New Station", in: bar))
        let tool = try #require(command("Local Tool", in: bar))
        #expect(chosen == [station, tool])
        // An app item's shortcut works in the page, and sends its id.
        #expect(try host.press("l", modifiers: ["ctrl", "shift"]))
        #expect(chosen.last == tool)
        try host.click(item(host, "Copy"))
        #expect(performed == [.copy])
    }

    @Test func aBarFromOlderMenusThanTheSessionsLatestIsDropped() throws {
        let model = DrawnMenuModel()
        #expect(model.draw(try mergedBar(version: 3), session: 3))
        #expect(!model.draw(try mergedBar(version: 2), session: 3), "older than the session's")
        #expect(model.bar?.version == 3)
        #expect(!model.draw(try mergedBar(version: 2), session: 2), "older than the one drawn")
        #expect(model.draw(try mergedBar(version: 4), session: 3), "newer is taken")
        #expect(model.bar?.version == 4)
        let fresh = DrawnMenuModel()
        #expect(!fresh.draw(try mergedBar(version: 1), session: 2))
        #expect(fresh.bar == nil)
    }

    @Test func aShortcutTheSessionHasStaysItsAndIsReportedOnce() throws {
        struct Clashing: Commands {
            var body: some Commands {
                CommandMenu("Tools") {
                    // The session's New Station has Ctrl+Alt+N here.
                    Button("Clash") {}.keyboardShortcut("N", modifiers: [.command, .option])
                    Button("Fine") {}.keyboardShortcut("f", modifiers: [.command])
                }
            }
        }
        var bars: [RemoteMenuBar] = []
        let bar = MergedMenuBar(
            commandSources: [{ Clashing() }], keyWindow: KeyWindowValues(),
            send: { bars.append($0) })
        bar.update(session: try session())
        var reports: [String] = []
        let model = DrawnMenuModel { reports.append($0) }
        let sent = try #require(bars.last)
        model.draw(sent, session: 1)
        model.draw(sent, session: 1)

        let drawn = try #require(model.bar)
        var shortcuts: [String: RemoteMenuBar.Shortcut?] = [:]
        for menu in drawn.menus {
            for case .command(_, let title, let shortcut, _, _) in menu.items {
                shortcuts[title] = .some(shortcut)
            }
        }
        #expect(
            shortcuts["Clash"] == .some(nil), "the app's item keeps its place, without the keys")
        #expect(shortcuts["New Station"]??.key == "n")
        #expect(shortcuts["Fine"]??.key == "f")
        #expect(reports.count == 1)
        #expect(reports.first?.contains("Tools > Clash") == true)
    }
}
