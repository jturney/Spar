import Observation
import SparCore
import SparHeadless
import SparRuntime
import Testing

@MainActor
@Suite struct DisabledTests {
    struct Form: View {
        @State private var locked = true
        @State private var taps = 0
        @State private var name = ""

        var body: some View {
            VStack {
                VStack {
                    Button("Tap \(taps)") { taps += 1 }
                    TextField("Name", text: $name)
                    Toggle("On", isOn: .constant(false)).disabled(false)
                }
                .disabled(locked)
                Button("Unlock") { locked = false }
            }
        }
    }

    private func disabled(_ host: HeadlessHost, _ kind: String, role: String? = nil) -> [Bool] {
        host.findAll {
            $0.kind == kind && (role == nil || $0.attributes["role"] == .string(role ?? ""))
        }
        .map { $0.attributes["disabled"] == .bool(true) }
    }

    @Test func disablingTurnsOffEveryControlInsideAndCantBeUndoneBelow() throws {
        let host = HeadlessHost()
        try host.mount(Form())
        #expect(disabled(host, "button") == [true, true, false], "tap, the toggle, unlock")
        #expect(disabled(host, "input") == [true])
        try host.click(host.find(text: "Unlock"))
        #expect(disabled(host, "button") == [false, false, false])
        #expect(disabled(host, "input") == [false])
    }

    @Test func aDisabledControlIgnoresAnEventThatArrivesAnyway() throws {
        let host = HeadlessHost()
        try host.mount(Form())
        try host.click(host.find(text: "Tap 0"))
        #expect(host.find(text: "Tap 0") != nil, "the page wouldn't send it, and Swift ignores it")
    }
}

@MainActor
@Suite struct DividerTests {
    @Test func aDividerIsASeparatorThatSpansItsStack() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("a"); Divider(); Text("b")
            })
        let divider = try #require(host.findAll { $0.classes.first == "spar-divider" }.first)
        #expect(divider.attributes["role"] == .string("separator"))
        #expect(host.find(kind: "div")?.classes.contains("spar-fill-h") == true)
        try host.update(
            HStack {
                Text("a"); Divider()
            })
        #expect(host.find(kind: "div")?.classes.contains("spar-fill-v") == true)
    }
}

@MainActor
@Observable final class Inbox {
    var unread = 0
    var flagged = false
}

private struct InboxCommands: Commands {
    let inbox: Inbox

    var body: some Commands {
        CommandMenu("Mail") {
            Button("Mark All Read") {}.disabled(inbox.unread == 0).keyboardShortcut("k")
            Group {
                if inbox.unread > 5 {
                    Button("Archive Old") {}
                }
                Button("Compact") {}
            }
            .keyboardShortcut("j")
            Divider()
            ForEach([1, 2], id: \.self) { number in
                Button {
                } label: {
                    Text("Account \(number)")
                }
            }
            Toggle("Flagged", isOn: Bindable(inbox).flagged)
        }
        CommandGroup(replacing: .help) {
            Button("Mail Help") {}
        }
    }
}

/// Groups views without adding anything: lets the test put a modifier on several commands.
private struct Group<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View { content }
}

@MainActor
@Suite struct CommandsReaderTests {
    @Test func menusReadThroughStructureAndComposites() {
        let inbox = Inbox()
        let commands = CommandsDescription([InboxCommands(inbox: inbox)])
        let mail = commands.menus.first
        #expect(mail?.name == "Mail")
        #expect(
            mail?.items.map(\.title) == [
                "Mark All Read", "Compact", "", "Account 1", "Account 2", "Flagged",
            ])
        #expect(mail?.items.first?.isEnabled == false)
        #expect(mail?.items.first?.shortcut == KeyboardShortcut("k"))
        #expect(mail?.items[1].shortcut == nil, "one key can't run several commands")
        #expect(commands.items(.replacing, .help)?.map(\.title) == ["Mail Help"])
        #expect(commands.items(.after, .help) == nil)

        inbox.unread = 9
        inbox.flagged = true
        let again = CommandsDescription([InboxCommands(inbox: inbox)]).menus.first
        #expect(again?.items.map(\.title).prefix(3) == ["Mark All Read", "Archive Old", "Compact"])
        #expect(again?.items[1].shortcut == nil && again?.items[2].shortcut == nil)
        #expect(again?.items.first?.isEnabled == true)
        #expect(again?.items.last?.isOn == true)
    }
}

private struct Gallery: Scene {
    var body: some Scene {
        WindowGroup("Main") { Text("main") }
        WindowGroup("Photo", for: Int.self) { id in Text("photo \(id)") }
            .commands { CommandMenu("Photo") { Button("Rotate") {} } }
        WindowGroup("Note", id: "notes", for: String.self) { text in Text(text) }
    }
}

/// Two groups, one with a size of its own.
private struct MainAndPhotos: Scene {
    var body: some Scene {
        WindowGroup("Main") { Text("main") }
            .defaultSize(width: 1280, height: 800)
        WindowGroup("Photo", for: Int.self) { id in Text("photo \(id)") }
    }
}

private struct SizedScenes: Scene {
    var body: some Scene {
        MainAndPhotos()
            .defaultSize(Size(width: 640, height: 480))
        WindowGroup("Note", id: "notes", for: String.self) { text in Text(text) }
        WindowGroup("Broken", id: "broken") { Text("broken") }
            .defaultSize(width: 0, height: 300)
    }
}

@MainActor
@Suite struct SceneReaderTests {
    @Test func scenesFlattenIntoGroupsAndCommandSources() {
        let scenes = SceneContents(Gallery())
        #expect(scenes.windowGroups.map(\.groupID) == ["Main", "Int", "notes"])
        #expect(scenes.commandSources.count == 1)
        #expect(scenes.group(id: nil, value: nil)?.groupID == "Main")
        #expect(scenes.group(id: nil, value: 4)?.groupID == "Int")
        #expect(scenes.group(id: nil, value: "x")?.groupID == "notes")
        #expect(scenes.group(id: "notes", value: nil)?.groupTitle == "Note")
        #expect(scenes.group(id: nil, value: 2.5) == nil, "no group shows Doubles")
        #expect(scenes.group(id: "Int", value: nil)?.makeView(for: 3) != nil)
        #expect(scenes.group(id: "Int", value: nil)?.makeView(for: "3") == nil, "wrong value type")
    }

    @Test func aGroupOpensAtTheDefaultSizeNearestItOrTheStandardOne() {
        let scenes = SceneContents(SizedScenes())
        #expect(scenes.defaultSize(for: "Main") == Size(width: 1280, height: 800))
        #expect(scenes.defaultSize(for: "Int") == Size(width: 640, height: 480))
        #expect(scenes.defaultSize(for: "notes") == SceneContents.standardWindowSize)
        // A size that isn't one leaves the standard size.
        #expect(scenes.defaultSize(for: "broken") == SceneContents.standardWindowSize)
        #expect(SceneContents.standardWindowSize == Size(width: 1000, height: 720))
    }
}

@MainActor @Observable private final class TrayState {
    var isInserted = true
}

private struct TrayScenes: Scene {
    let state: TrayState

    var body: some Scene {
        WindowGroup("Main") { Text("main") }
        MenuBarExtra("First", image: "first.png", isInserted: Bindable(state).isInserted) {
            Text("first page")
        }
        .commands { CommandMenu("Tray") { Button("Do") {} } }
        MenuBarExtra("Second", image: "second.png") { Text("second page") }
            .defaultSize(width: 10, height: 10)
    }
}

@MainActor
@Suite(.serialized) struct MenuBarExtraSceneTests {
    @Test func extrasAreReadInOrderBesideTheGroupsAndThroughModifiers() {
        let state = TrayState()
        let scenes = SceneContents(TrayScenes(state: state))
        #expect(scenes.windowGroups.map(\.groupID) == ["Main"])
        #expect(scenes.menuBarExtras.map(\.extraTitle) == ["First", "Second"])
        #expect(scenes.menuBarExtras.map(\.extraImage) == ["first.png", "second.png"])
        #expect(scenes.commandSources.count == 1, "the commands on an extra are still read")
        #expect(scenes.menuBarExtras[0].makeExtraView() is Text)
    }

    @Test func isInsertedIsReadFromTheAppsStateEachTime() {
        let state = TrayState()
        let scenes = SceneContents(TrayScenes(state: state))
        #expect(scenes.menuBarExtras.map(\.extraIsInserted) == [true, true], "it's the default")
        state.isInserted = false
        #expect(scenes.menuBarExtras.map(\.extraIsInserted) == [false, true])
    }

    @Test func aSceneWithoutExtrasHasNone() {
        #expect(SceneContents(Gallery()).menuBarExtras.isEmpty)
    }

    @Test func theBrowserSaysOnceThatItIgnoresThem() {
        MenuBarExtraWarning.given = false
        let scenes = SceneContents(TrayScenes(state: TrayState()))
        var said: [String] = []
        MenuBarExtraWarning.warnOnce(about: scenes) { said.append($0) }
        MenuBarExtraWarning.warnOnce(about: scenes) { said.append($0) }
        #expect(said.count == 1)
        #expect(said.first?.contains("MenuBarExtra") == true)
        MenuBarExtraWarning.given = false
        MenuBarExtraWarning.warnOnce(about: SceneContents(Gallery())) { said.append($0) }
        #expect(said.count == 1, "an app without extras has nothing to warn about")
        MenuBarExtraWarning.given = false
    }
}

private struct SettingsScenes: Scene {
    let log: SettingsLog

    var body: some Scene {
        WindowGroup("Main") { Text("main") }
            .onQuit { self.log.entries.append("outer") }
        Settings { Text("settings page") }
            .defaultSize(width: 640, height: 300)
            .onQuit(timeout: .seconds(1)) { self.log.entries.append("inner") }
    }
}

private struct PlainSettings: Scene {
    var body: some Scene {
        WindowGroup("Main") { Text("main") }
            .defaultSize(width: 900, height: 600)
        Settings { Text("settings page") }
    }
}

private struct TwoSettingsScenes: Scene {
    var body: some Scene {
        Settings { Text("first") }
        Settings { Text("second") }
    }
}

@MainActor private final class SettingsLog {
    var entries: [String] = []
}

@MainActor
@Suite(.serialized) struct SettingsSceneContentsTests {
    @Test func aSettingsSceneIsReadBesideTheGroupsAndThroughModifiers() {
        let scenes = SceneContents(SettingsScenes(log: SettingsLog()))
        #expect(scenes.windowGroups.map(\.groupID) == ["Main"], "settings is not a window group")
        #expect(scenes.settings?.makeSettingsView() is Text)
        #expect(scenes.ignoredSettingsCount == 0)
    }

    @Test func settingsOpensAt520By420UnlessItsSceneSaysOtherwise() {
        #expect(SceneContents(PlainSettings()).settingsWindowSize == Size(width: 520, height: 420))
        #expect(
            SceneContents(SettingsScenes(log: SettingsLog())).settingsWindowSize
                == Size(width: 640, height: 300))
    }

    @Test func aDefaultSizeOnAGroupDoesNotSizeTheSettingsWindow() {
        let scenes = SceneContents(PlainSettings())
        #expect(scenes.defaultSize(for: "Main") == Size(width: 900, height: 600))
        #expect(scenes.settingsDefaultSize == nil)
    }

    @Test func aSecondSettingsSceneIsCountedAndTheFirstKept() throws {
        let scenes = SceneContents(TwoSettingsScenes())
        #expect(scenes.ignoredSettingsCount == 1)
        let text = try #require(scenes.settings?.makeSettingsView() as? Text)
        #expect("\(text)".contains("first"))
    }

    @Test func anAppWithoutSettingsHasNone() {
        #expect(SceneContents(Gallery()).settings == nil)
    }

    @Test func quitHandlersAreReadThroughModifiersWithTheirTimeouts() async {
        let log = SettingsLog()
        let scenes = SceneContents(SettingsScenes(log: log))
        #expect(scenes.quitHandlers.map(\.timeout) == [.seconds(3), .seconds(1)])
        for handler in scenes.quitHandlers {
            await handler.action()
        }
        #expect(log.entries == ["outer", "inner"])
    }

    @Test func anAppWithoutQuitHandlersHasNone() {
        #expect(SceneContents(Gallery()).quitHandlers.isEmpty)
    }

    @Test func theBrowserSaysOnceThatItIgnoresSettings() {
        SettingsSceneWarning.given = false
        let scenes = SceneContents(PlainSettings())
        var said: [String] = []
        SettingsSceneWarning.warnOnce(about: scenes) { said.append($0) }
        SettingsSceneWarning.warnOnce(about: scenes) { said.append($0) }
        #expect(said.count == 1)
        #expect(said.first?.contains("Settings") == true)
        SettingsSceneWarning.given = false
        SettingsSceneWarning.warnOnce(about: SceneContents(Gallery())) { said.append($0) }
        #expect(said.count == 1, "an app without settings has nothing to warn about")
        SettingsSceneWarning.given = false
    }

    @Test func theWarningForAnAppWithNoSettingsComesOnce() {
        OpenSettingsAction.warnedOfMissingSettings = false
        var said: [String] = []
        OpenSettingsAction.warnOfMissingSettings { said.append($0) }
        OpenSettingsAction.warnOfMissingSettings { said.append($0) }
        #expect(said.count == 1)
        OpenSettingsAction.warnedOfMissingSettings = false
    }
}
