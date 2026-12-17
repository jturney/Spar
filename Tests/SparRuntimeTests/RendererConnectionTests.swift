import SparCore
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

@MainActor
@Suite struct RendererConnectionTests {
    struct Counter: View {
        @State private var count = 0

        var body: some View {
            Button("Count: \(count)") { count += 1 }
        }
    }

    /// A connection whose frames go to a headless tree, with what it reported.
    @MainActor
    final class Harness {
        var tree = HeadlessTree()
        var reports: [(RendererConnection.Level, String)] = []
        var mounts = 0
        let scheduler = ManualFrameScheduler()
        var connection: RendererConnection!

        init(logRenders: Bool = false, plugins: [any FrameworkPlugin.Type] = []) {
            connection = RendererConnection(
                scheduler: scheduler, logRenders: logRenders, plugins: plugins,
                send: { [unowned self] bytes in
                    do { try self.tree.apply(bytes) } catch { Issue.record("\(error)") }
                },
                report: { [unowned self] level, message in self.reports.append((level, message)) },
                mount: { [unowned self] runtime in
                    self.mounts += 1
                    runtime.mount(Counter())
                })
        }

        var button: HeadlessNode? { tree.descendants().first { $0.kind == "button" } }
    }

    @Test func helloMountsTheAppOnce() {
        let harness = Harness()
        #expect(harness.connection.runtime == nil, "nothing happens before hello")
        harness.connection.receive(#"{"t":"hello","protocol":[2,9]}"#)
        harness.connection.receive(#"{"t":"hello","protocol":[2,9]}"#)
        #expect(harness.mounts == 1)
        #expect(harness.button.map { harness.tree.textContent(of: $0.id) } == "Count: 0")
    }

    enum ChartsPlugin: FrameworkPlugin {
        static let id = "charts"
        static let protocolVersions = 2...9
        static func register(in registry: inout PluginRegistry) {}
    }

    enum OldPlugin: FrameworkPlugin {
        static let id = "old"
        static let protocolVersions = 1...1
        static func register(in registry: inout PluginRegistry) {}
    }

    @Test func aPluginTheRuntimeRefusesIsReportedWhenTheConnectionStarts() {
        let harness = Harness(plugins: [OldPlugin.self])
        #expect(harness.reports.map(\.0) == [.error])
        #expect(
            harness.reports.first?.1
                == #"plugin "old" speaks protocol 1...1, but this runtime speaks 9"#)
    }

    @Test func aRegisteredPluginThePageCantRenderIsReportedAtHello() {
        let harness = Harness(plugins: [ChartsPlugin.self])
        harness.connection.receive(#"{"t":"hello","protocol":[2,9],"plugins":["charts"]}"#)
        #expect(harness.reports.isEmpty)

        let missing = Harness(plugins: [ChartsPlugin.self])
        missing.connection.receive(#"{"t":"hello","protocol":[2,9],"plugins":[]}"#)
        #expect(
            missing.reports.map(\.1) == [
                #"the page has no renderer for plugin "charts", which the app registers; its elements won't show"#
            ])
        #expect(missing.mounts == 1, "the app still runs")
    }

    @Test func aRendererThatDoesntSpeakThisVersionIsReportedAndNotMounted() {
        let harness = Harness()
        harness.connection.receive(#"{"t":"hello","protocol":[10,11]}"#)
        #expect(harness.mounts == 0)
        #expect(harness.reports.map(\.0) == [.error])
        #expect(harness.reports.first?.1.contains("protocol 10...11") == true)
    }

    @Test func anExtensionInstancesMessagesToAnAppsSessionAreIgnoredWithAWarning() {
        let harness = Harness()
        harness.connection.receive(#"{"t":"hello","protocol":[2,9]}"#)
        harness.connection.receive(#"{"t":"input","value":"{}"}"#)
        harness.connection.receive(#"{"t":"end"}"#)
        #expect(harness.mounts == 1)
        #expect(harness.reports.map(\.0) == [.warning, .warning])
        #expect(
            harness.reports.first?.1
                == "ignoring an extension instance's message: this is an app's session")
    }

    @Test func eventsRunTheirHandlers() throws {
        let harness = Harness()
        harness.connection.receive(#"{"t":"hello","protocol":[2,9]}"#)
        let handler = try #require(harness.button?.listeners["click"])
        harness.connection.receive(#"{"t":"event","h":\#(handler.rawValue),"kind":"click"}"#)
        harness.scheduler.runPendingFrames()
        #expect(harness.button.map { harness.tree.textContent(of: $0.id) } == "Count: 1")
    }

    @Test func invalidMessagesAndRendererErrorsAreReported() {
        let harness = Harness()
        harness.connection.receive("not json")
        harness.connection.receive(#"{"t":"error","code":"unknownOp","offset":9,"detail":"x"}"#)
        #expect(harness.reports.map(\.0) == [.warning, .error])
        #expect(harness.reports.last?.1 == "the renderer rejected a frame: unknownOp at 9: x")
    }

    @Test func rendersAreReportedOnlyWhenAsked() throws {
        for logRenders in [false, true] {
            let harness = Harness(logRenders: logRenders)
            harness.connection.receive(#"{"t":"hello","protocol":[2,9]}"#)
            let handler = try #require(harness.button?.listeners["click"])
            harness.connection.receive(#"{"t":"event","h":\#(handler.rawValue),"kind":"click"}"#)
            harness.scheduler.runPendingFrames()
            let debug = harness.reports.filter { $0.0 == .debug }.map(\.1)
            #expect(debug == (logRenders ? ["render: Counter: @State count changed"] : []))
        }
    }
}
