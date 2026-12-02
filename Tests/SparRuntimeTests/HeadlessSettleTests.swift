import Observation
import SparCore
import SparHeadless
import Testing

@MainActor
@Observable
final class SettleStatus {
    var text = "Loading"
}

@MainActor
@Suite struct HeadlessSettleTests {
    struct StatusView: View {
        let status: SettleStatus
        var body: some View { Text(status.text) }
    }

    @Test func settleUntilWaitsForWorkThatFinishesAfterADelay() async throws {
        let status = SettleStatus()
        let host = HeadlessHost()
        try host.mount(StatusView(status: status))
        #expect(host.find(text: "Ready") == nil)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            status.text = "Ready"
        }
        try await host.settle(until: { $0.find(text: "Ready") != nil }, timeout: .seconds(10))
        #expect(host.find(text: "Ready") != nil)
    }

    @Test func settleUntilReturnsAtOnceWhenTheConditionAlreadyHolds() async throws {
        let host = HeadlessHost()
        try host.mount(StatusView(status: SettleStatus()))
        try await host.settle(until: { $0.find(text: "Loading") != nil }, timeout: .seconds(10))
    }

    @Test func settleUntilTimesOutWithAnErrorOfItsOwn() async throws {
        let host = HeadlessHost()
        try host.mount(StatusView(status: SettleStatus()))
        await #expect(throws: HeadlessError.conditionNotMet(timeout: .milliseconds(50))) {
            try await host.settle(
                until: { $0.find(text: "Never") != nil }, timeout: .milliseconds(50))
        }
    }

    @Test func clickingNothingIsNotAnUnknownNode() throws {
        let host = HeadlessHost()
        try host.mount(StatusView(status: SettleStatus()))
        #expect(throws: HeadlessError.noNode) { try host.click(host.find(text: "Missing")) }
        #expect(throws: HeadlessError.noNode) { try host.focus(nil) }
        #expect(throws: HeadlessError.noNode) { try host.type("x", into: nil) }
    }
}
