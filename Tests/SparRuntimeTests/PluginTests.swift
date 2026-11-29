import SparCore
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

@MainActor
private final class Selections {
    var values: [String?] = []
}

private struct Badge: PluginElement {
    static let kind = "test/badge"
    let label: String
    let count: Int
    let selections: Selections

    func describe(into element: inout PluginElementDescription) {
        element.attributes["label"] = .string(label)
        element.properties["count"] = .int(count)
        element.actions["select"] = { [selections] event in selections.values.append(event.value) }
        element.content = Text("inside \(label)")
        element.fillsWidth = true
    }
}

private struct Stray: PluginElement {
    static let kind = "test/stray"
    func describe(into element: inout PluginElementDescription) {}
}

private struct Unknown: PluginElement {
    static let kind = "maps/pin"
    func describe(into element: inout PluginElementDescription) {}
}

private enum TestPlugin: FrameworkPlugin {
    static let id = "test"
    static let protocolVersions = 1...3
    static func register(in registry: inout PluginRegistry) {
        registry.addElement(Badge.self)
    }
}

private enum OldPlugin: FrameworkPlugin {
    static let id = "old"
    static let protocolVersions = 1...1
    static func register(in registry: inout PluginRegistry) {}
}

@MainActor
@Suite struct PluginTests {
    @Test func aRegisteredPluginsElementIsItsCustomElementKind() throws {
        let selections = Selections()
        let host = HeadlessHost(focusedValues: nil, plugins: [TestPlugin.self])
        try host.mount(VStack { Badge(label: "new", count: 3, selections: selections) })
        let badge = try #require(host.find(kind: "test/badge"))
        #expect(badge.attributes["label"] == .string("new"))
        #expect(badge.attributes[".count"] == .int(3))
        #expect(badge.classes == ["spar-fill-h"])
        #expect(host.text(of: badge) == "inside new")
        #expect(host.warnings.isEmpty)

        try host.send(EventPayload(kind: "select", value: "7"), to: badge)
        #expect(selections.values == ["7"])
    }

    @Test func anElementOfAnUnregisteredPluginWarnsOnceAndRendersNothing() throws {
        struct Twice: View {
            @State var count = 0
            var body: some View {
                VStack {
                    Unknown()
                    Button("Again") { count += 1 }
                    Text("\(count)")
                }
            }
        }
        let host = HeadlessHost(focusedValues: nil, plugins: [TestPlugin.self])
        try host.mount(Twice())
        try host.click(host.find(text: "Again"))
        #expect(host.find(kind: "maps/pin") == nil)
        #expect(
            host.warnings == [
                #""maps/pin" belongs to plugin "maps", which the app doesn't register; add it to App.plugins; rendering nothing"#
            ])
    }

    @Test func aKindItsPluginDidntAddIsCaught() throws {
        let host = HeadlessHost(focusedValues: nil, plugins: [TestPlugin.self])
        try host.mount(Stray())
        #expect(host.find(kind: "test/stray") == nil)
        #expect(
            host.warnings == [
                #"plugin "test" doesn't add an element "test/stray"; rendering nothing"#
            ])
    }

    @Test func aPluginThatDoesntSpeakTheRuntimesProtocolIsRefusedNamingBoth() throws {
        var registry = PluginRegistry()
        #expect(throws: PluginError.unsupportedProtocol(plugin: "old", speaks: 1...1, runtime: 3)) {
            try registry.register(OldPlugin.self)
        }
        #expect(registry.kinds.isEmpty)
        #expect(
            PluginError.unsupportedProtocol(plugin: "old", speaks: 1...1, runtime: 3).description
                == #"plugin "old" speaks protocol 1...1, but this runtime speaks 3"#)

        let host = HeadlessHost(focusedValues: nil, plugins: [OldPlugin.self])
        #expect(
            host.warnings == [#"plugin "old" speaks protocol 1...1, but this runtime speaks 3"#])
    }

    @Test func kindsMustBeNamespaceSlashName() {
        let registry = PluginRegistry()
        for kind in ["badge", "Test/badge", "test/", "/badge", "test/badge/x", "test/1badge"] {
            #expect(
                registry.problem(with: kind)?.contains("isn't a plugin kind") == true, "\(kind)")
        }
    }
}
