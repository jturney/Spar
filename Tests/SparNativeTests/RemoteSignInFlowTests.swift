#if !os(WASI)
    import Foundation
    import SparBundleSigning
    import Testing

    @testable import SparNative

    /// The system's side of a sign-in, which a test answers.
    @MainActor
    private final class FakeSession: RemoteSignInSession {
        let redirectURI = "http://127.0.0.1:49152/spar-callback"
        var started: URL?
        var cancelled = 0
        var forwarded = 0
        private var continuation: CheckedContinuation<RemoteSignInResult, Never>?

        func run(_ url: URL) async -> RemoteSignInResult {
            started = url
            return await withCheckedContinuation { continuation = $0 }
        }

        func cancel() {
            cancelled += 1
            answer(.cancelled)
        }

        func bringForward() { forwarded += 1 }

        func answer(_ result: RemoteSignInResult) {
            continuation?.resume(returning: result)
            continuation = nil
        }

        /// What the sign-in page was asked, from the address the session was given.
        func asked(_ name: String) -> String? {
            started.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?
                .first { $0.name == name }?.value
        }

        /// The callback the sign-in page would send the user back with.
        func callback(code: String? = "c0de", state: String? = nil, error: String? = nil) -> URL {
            var items: [URLQueryItem] = []
            if let code { items.append(URLQueryItem(name: "code", value: code)) }
            if let state = state ?? asked("state") {
                items.append(URLQueryItem(name: "state", value: state))
            }
            if let error { items.append(URLQueryItem(name: "error", value: error)) }
            var components = URLComponents(string: redirectURI) ?? URLComponents()
            components.queryItems = items
            return components.url ?? URL(fileURLWithPath: "/")
        }
    }

    @MainActor
    private final class FlowWindow: RemoteShellWindow {
        var identity = RemoteWindowIdentity.first
        var shown: [String] = []
        var loaded: [URL] = []

        func deliver(_ message: [String: Any]) {}
        func bringToFront() {}
        func close() {}
        func showShellPage(_ html: String) { shown.append(html) }
        func load(_ url: URL) { loaded.append(url) }
        func openPanel(types: [String], allowsMultiple: Bool) async -> [String] { [] }
        func savePanel(name: String, types: [String]) async -> String? { nil }
    }

    private struct NoSession: Error, LocalizedError {
        var errorDescription: String? { "No port is free." }
    }

    @MainActor
    @Suite struct RemoteSignInFlowTests {
        private let server = URL(string: "http://127.0.0.1:8080/")!

        @MainActor
        private final class Harness {
            var sessions: [FakeSession] = []
            var failsToMake = false
            let window = FlowWindow()
            var signIn: RemoteSignIn!

            init(timeout: Duration = .seconds(600)) {
                signIn = RemoteSignIn(appName: "Fixture", timeout: timeout) { [unowned self] in
                    if failsToMake { throw NoSession() }
                    let session = FakeSession()
                    sessions.append(session)
                    return session
                }
                signIn.minimumWait = .zero
            }

            var session: FakeSession { sessions[sessions.count - 1] }

            /// Lets the controller's tasks run.
            func settle() async {
                for _ in 0..<20 { await Task.yield() }
            }

            func waitUntilIdle() async {
                for _ in 0..<500 where signIn.isActive {
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
        }

        @Test func aGoodCallbackLoadsTheServersCompletionInTheWindow() async throws {
            let harness = Harness()
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            #expect(harness.signIn.isActive)
            #expect(harness.window.shown.count == 1)
            #expect(harness.window.shown[0].contains("Continue signing in in your browser"))
            let session = harness.session
            #expect(session.started?.path == "/sign-in")
            #expect(session.asked("redirect_uri") == session.redirectURI)
            #expect(session.asked("code_challenge_method") == "S256")
            session.answer(.callback(session.callback(code: "the-code")))
            await harness.waitUntilIdle()
            #expect(!harness.signIn.isActive)
            let loaded = try #require(harness.window.loaded.first)
            #expect(harness.window.loaded.count == 1)
            #expect(loaded.path == "/spar/sign-in")
            let items = URLComponents(url: loaded, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(items.first { $0.name == "code" }?.value == "the-code")
            // The verifier it sends is the one the challenge in the start address came from.
            let verifier = try #require(items.first { $0.name == "code_verifier" }?.value)
            let digest = SHA256Digest.of(Data(verifier.utf8)).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            #expect(session.asked("code_challenge") == digest)
            #expect(session.started?.absoluteString.contains(verifier) == false)
            #expect(harness.window.shown.count == 1)
        }

        @Test func aCallbackWithAnotherStateShowsTheCantSignInPage() async {
            let harness = Harness()
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.session.answer(.callback(harness.session.callback(state: "someone-elses")))
            await harness.waitUntilIdle()
            #expect(harness.window.loaded.isEmpty)
            #expect(harness.window.shown.count == 2)
            #expect(harness.window.shown[1].contains("Can't sign in to Fixture"))
            #expect(
                harness.window.shown[1].contains("The sign-in didn&#39;t come back to this window.")
            )
            #expect(harness.window.shown[1].contains("Try Again"))
        }

        @Test func aDeclinedOrCodelessCallbackShowsTheCantSignInPage() async {
            let harness = Harness()
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.session.answer(
                .callback(harness.session.callback(code: nil, error: "access_denied")))
            await harness.waitUntilIdle()
            #expect(harness.window.shown.last?.contains("The sign-in was declined.") == true)
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.session.answer(.callback(harness.session.callback(code: nil)))
            await harness.waitUntilIdle()
            #expect(harness.window.shown.last?.contains("The sign-in didn&#39;t finish.") == true)
            #expect(harness.window.loaded.isEmpty)
        }

        @Test func eachAttemptHasItsOwnStateAndVerifier() async {
            let harness = Harness()
            var states: Set<String> = []
            var challenges: Set<String> = []
            for _ in 0..<3 {
                harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
                await harness.settle()
                states.insert(harness.session.asked("state") ?? "")
                challenges.insert(harness.session.asked("code_challenge") ?? "")
                harness.session.answer(.cancelled)
                await harness.waitUntilIdle()
            }
            #expect(states.count == 3)
            #expect(challenges.count == 3)
            #expect(harness.sessions.count == 3)
        }

        @Test func cancelEndsTheSessionAndShowsThePage() async {
            let harness = Harness()
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            let session = harness.session
            harness.signIn.cancel()
            await harness.settle()
            #expect(session.cancelled == 1)
            #expect(!harness.signIn.isActive)
            #expect(harness.window.shown.last?.contains("The sign-in was cancelled.") == true)
            // A callback that comes after the cancel does nothing.
            session.answer(.callback(session.callback()))
            await harness.settle()
            #expect(harness.window.loaded.isEmpty)
        }

        @Test func dismissingTheSystemsSessionShowsThePage() async {
            let harness = Harness()
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.session.answer(.cancelled)
            await harness.waitUntilIdle()
            #expect(harness.window.shown.last?.contains("The sign-in was cancelled.") == true)
        }

        @Test func aSessionThatCantRunShowsWhy() async {
            let harness = Harness()
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.session.answer(.failed("The default browser couldn't be opened."))
            await harness.waitUntilIdle()
            #expect(
                harness.window.shown.last?.contains("The default browser couldn&#39;t be opened.")
                    == true)
        }

        @Test func anAttemptThatTakesTooLongEndsAndShowsThePage() async {
            let harness = Harness(timeout: .milliseconds(50))
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            let session = harness.session
            await harness.waitUntilIdle()
            #expect(session.cancelled == 1)
            #expect(harness.window.shown.last?.contains("The sign-in took too long.") == true)
            #expect(harness.window.loaded.isEmpty)
        }

        @Test func aSignInThatFinishesAtOnceLeavesTheWaitingPageUpForAMoment() async {
            let harness = Harness()
            // An hour is longer than any stall of a slow runner, so the page can't be due.
            harness.signIn.minimumWait = .seconds(3600)
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            let session = harness.session
            session.answer(.callback(session.callback()))
            await harness.settle()
            #expect(!harness.signIn.isActive)
            #expect(harness.signIn.hasPageWaiting)
            #expect(harness.window.loaded.isEmpty, "the page replaced the waiting page at once")
            #expect(harness.window.shown.count == 1)
        }

        @Test func theWaitingPageIsReplacedOnceItsMomentHasPassed() async {
            let harness = Harness()
            harness.signIn.minimumWait = .milliseconds(100)
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.session.answer(.callback(harness.session.callback()))
            for _ in 0..<1000 where harness.window.loaded.isEmpty {
                try? await Task.sleep(for: .milliseconds(10))
            }
            #expect(harness.window.loaded.count == 1)
            #expect(!harness.signIn.hasPageWaiting)
        }

        /// Ends an attempt at once, so its page waits for the waiting page's moment.
        private func attemptWithAPageWaiting(_ harness: Harness) async {
            harness.signIn.minimumWait = .seconds(3600)
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.session.answer(.failed("It broke."))
            await harness.settle()
            #expect(harness.signIn.hasPageWaiting)
        }

        @Test func aPageWaitingForThatMomentIsDroppedByANewAttempt() async {
            let harness = Harness()
            await attemptWithAPageWaiting(harness)
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            #expect(!harness.signIn.hasPageWaiting)
        }

        @Test func aPageWaitingForThatMomentIsDroppedByTheWindowClosing() async {
            let harness = Harness()
            await attemptWithAPageWaiting(harness)
            harness.signIn.windowClosed(FlowWindow())
            #expect(harness.signIn.hasPageWaiting, "another window's closing changes nothing")
            harness.signIn.windowClosed(harness.window)
            #expect(!harness.signIn.hasPageWaiting)
        }

        @Test func aPageWaitingForThatMomentIsDroppedByTheQuit() async {
            let harness = Harness()
            await attemptWithAPageWaiting(harness)
            harness.signIn.stop()
            #expect(!harness.signIn.hasPageWaiting)
        }

        @Test func theTimeoutIsTenMinutes() {
            let signIn = RemoteSignIn(appName: "Fixture") { FakeSession() }
            #expect(signIn.timeout == .seconds(600))
        }

        @Test func aSecondSignInBringsTheFirstForwardAndStartsNoOther() async {
            let harness = Harness()
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            harness.signIn.begin(path: "/other", server: server, in: harness.window)
            #expect(harness.sessions.count == 1)
            #expect(harness.session.forwarded == 2)
            #expect(harness.window.shown.count == 1)
        }

        @Test func closingTheWindowOrQuittingEndsTheAttemptWithoutAPage() async {
            let harness = Harness()
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.signIn.windowClosed(FlowWindow())
            #expect(harness.signIn.isActive, "another window's closing changes nothing")
            harness.signIn.windowClosed(harness.window)
            await harness.settle()
            #expect(!harness.signIn.isActive)
            #expect(harness.session.cancelled == 1)
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            await harness.settle()
            harness.signIn.stop()
            await harness.settle()
            #expect(harness.sessions[1].cancelled == 1)
            #expect(harness.window.shown.count == 2, "only the two waiting pages")
            #expect(harness.window.loaded.isEmpty)
        }

        @Test func aSessionThatCantBeMadeShowsWhyAndStartsNothing() async {
            let harness = Harness()
            harness.failsToMake = true
            harness.signIn.begin(path: "/sign-in", server: server, in: harness.window)
            #expect(!harness.signIn.isActive)
            #expect(harness.window.shown.count == 1)
            #expect(harness.window.shown[0].contains("No port is free."))
        }

        @Test func aPathThatIsntOneIsRefusedAndTheSessionIsEnded() async {
            let harness = Harness()
            harness.signIn.begin(path: "//evil.example/x", server: server, in: harness.window)
            #expect(!harness.signIn.isActive)
            #expect(harness.session.cancelled == 1)
            #expect(harness.window.shown.last?.contains("Can't sign in") == true)
        }
    }
#endif
