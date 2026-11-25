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

        init(logRenders: Bool = false) {
            connection = RendererConnection(
                scheduler: scheduler, logRenders: logRenders,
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
        harness.connection.receive(#"{"t":"hello","protocol":[2,2]}"#)
        harness.connection.receive(#"{"t":"hello","protocol":[2,2]}"#)
        #expect(harness.mounts == 1)
        #expect(harness.button.map { harness.tree.textContent(of: $0.id) } == "Count: 0")
    }

    @Test func aRendererThatDoesntSpeakThisVersionIsReportedAndNotMounted() {
        let harness = Harness()
        harness.connection.receive(#"{"t":"hello","protocol":[3,4]}"#)
        #expect(harness.mounts == 0)
        #expect(harness.reports.map(\.0) == [.error])
        #expect(harness.reports.first?.1.contains("protocol 3...4") == true)
    }

    @Test func eventsRunTheirHandlers() throws {
        let harness = Harness()
        harness.connection.receive(#"{"t":"hello","protocol":[2,2]}"#)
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
            harness.connection.receive(#"{"t":"hello","protocol":[2,2]}"#)
            let handler = try #require(harness.button?.listeners["click"])
            harness.connection.receive(#"{"t":"event","h":\#(handler.rawValue),"kind":"click"}"#)
            harness.scheduler.runPendingFrames()
            let debug = harness.reports.filter { $0.0 == .debug }.map(\.1)
            #expect(debug == (logRenders ? ["render: Counter: @State count changed"] : []))
        }
    }
}
