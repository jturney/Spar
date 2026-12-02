import Foundation
import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

/// URLs opened through a page, with the page played by the test: it records each call and
/// answers when the test says.
@MainActor
@Suite struct PageURLsTests {
    @MainActor
    private final class Page {
        var calls: [(method: String, arguments: [PatchBatchBuilder.Value])] = []
        // Weak: the page goes first when a test ends.
        lazy var urls = PageURLs { [weak self] method, arguments in
            self?.calls.append((method, arguments))
        }

        /// The id of the latest call, its first argument.
        var lastID: Int? {
            guard case .int(let id)? = calls.last?.arguments.first else { return nil }
            return Int(id)
        }
    }

    private func settle(_ page: Page, calls count: Int) async {
        for _ in 0..<2000 where page.calls.count < count {
            await Task.yield()
        }
        #expect(page.calls.count >= count, "waiting for \(count) calls")
    }

    private let help = URL(string: "https://docs.example/help")!

    @Test func aRequestCallsTheRootWithAnIDAndTheAddressAndReturnsWhatThePageAnswers() async throws
    {
        let page = Page()
        let action = page.urls.action
        let opening = Task { await action(help) }
        await settle(page, calls: 1)
        #expect(page.calls.first?.method == "openURL")
        #expect(
            page.calls.first?.arguments == [.int(1), .string("https://docs.example/help")])
        page.urls.receive(#"{"id":1,"opened":true}"#)
        #expect(await opening.value)
    }

    @Test func aRefusalIsReturnedAsFalse() async throws {
        let page = Page()
        let action = page.urls.action
        let opening = Task { await action(URL(string: "file:///etc/hosts")!) }
        await settle(page, calls: 1)
        page.urls.receive(#"{"id":1,"opened":false}"#)
        #expect(await opening.value == false)
    }

    @Test func requestsAreAnsweredByTheirOwnIDsInAnyOrder() async throws {
        let page = Page()
        let action = page.urls.action
        let first = Task { await action(help) }
        await settle(page, calls: 1)
        let second = Task { await action(URL(string: "mailto:help@docs.example")!) }
        await settle(page, calls: 2)
        #expect(page.lastID == 2)
        page.urls.receive(#"{"id":2,"opened":false}"#)
        page.urls.receive(#"{"id":1,"opened":true}"#)
        #expect(await first.value)
        #expect(await second.value == false)
    }

    @Test func anAnswerThatIsntValidOrAnswersNothingAskedIsIgnored() async throws {
        let page = Page()
        let action = page.urls.action
        let opening = Task { await action(help) }
        await settle(page, calls: 1)
        for text in [
            "not json", #"{"opened":true}"#, #"{"id":1}"#, #"{"id":1,"opened":"yes"}"#,
            #"{"id":9,"opened":true}"#,
        ] {
            page.urls.receive(text)
        }
        page.urls.receive(#"{"id":1,"opened":true}"#)
        #expect(await opening.value)
        // The same answer twice answers nothing the second time.
        page.urls.receive(#"{"id":1,"opened":false}"#)
    }

    @Test func aRuntimeSendsTheCallAndHearsTheAnswerAsASparopenEventOnTheRoot() async throws {
        let host = HeadlessHost()
        try host.mount(Text("page"))
        let runtime = try #require(host.runtime)
        let action = runtime.urls.action
        let opening = Task { @MainActor in await action(help) }
        try await host.settle()
        #expect(host.lastOps.contains(#"call 1 "openURL""#))
        try host.send(
            EventPayload(kind: "sparopen", value: #"{"id":1,"opened":true}"#), to: host.tree.root)
        #expect(await opening.value)
    }

    @Test func finishingAnswersEveryWaitingRequestNotOpenedAndEachOnlyOnce() async throws {
        let page = Page()
        let action = page.urls.action
        let first = Task { await action(help) }
        await settle(page, calls: 1)
        let second = Task { await action(URL(string: "mailto:help@docs.example")!) }
        await settle(page, calls: 2)
        page.urls.receive(#"{"id":2,"opened":true}"#)
        #expect(await second.value)
        page.urls.finish()
        #expect(await first.value == false)
        // A late answer, and a second finish, resume nothing.
        page.urls.receive(#"{"id":1,"opened":true}"#)
        page.urls.finish()
    }

    @Test func aRequestMadeAfterTheEndIsNotOpenedAndNeverReachesThePage() async throws {
        let page = Page()
        page.urls.finish()
        #expect(await page.urls.action(help) == false)
        #expect(page.calls.isEmpty)
    }

    @Test func aRuntimeWhosePageEndedAnswersItsWaitingRequestsNotOpened() async throws {
        let host = HeadlessHost()
        try host.mount(Text("page"))
        let runtime = try #require(host.runtime)
        let action = runtime.urls.action
        let opening = Task { @MainActor in await action(help) }
        try await host.settle()
        runtime.pageEnded()
        #expect(await opening.value == false)
    }

    @Test func aRuntimeThatNeverOpenedAURLEndsWithoutMakingTheService() async throws {
        let host = HeadlessHost()
        try host.mount(Text("page"))
        try #require(host.runtime).pageEnded()
    }

    @Test func anAppWithoutAPageToOpenThemGetsFalseAndAWarning() async throws {
        // The environment's default, where nothing opens URLs: Spar's own platform check.
        let action = EnvironmentValues().openURL
        #expect(await action(help) == false)
    }
}
