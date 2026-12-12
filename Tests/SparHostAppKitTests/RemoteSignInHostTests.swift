#if os(macOS)
    import AppKit
    import Foundation
    import SparApp
    import SparNative
    import Testing
    import WebKit

    @testable import SparHostAppKit

    /// Stands in for `ASWebAuthenticationSession`, which is never shown in tests: it asks the
    /// fixture server's sign-in page for the callback, as the user's browser would, and hands
    /// the app that callback, or, as a test says, a different one, or nothing.
    @MainActor
    final class SignInSeam {
        enum Mode {
            /// The callback the sign-in page sent back.
            case approve
            /// The callback with another state.
            case wrongState
            /// A callback with an error, as when the user declines.
            case denied
            /// Never answers, until cancelled: the user is still in the browser.
            case wait
        }

        var mode: Mode
        /// The addresses the app asked to show, one per attempt.
        private(set) var started: [URL] = []
        private(set) var cancelled = 0
        private(set) var forwarded = 0

        init(_ mode: Mode = .approve) {
            self.mode = mode
        }

        func makeSession() -> any RemoteSignInSession {
            Session(seam: self)
        }

        /// What the redirect makes of a request: nothing, so the callback can be read from it.
        private final class NoRedirect: NSObject, URLSessionTaskDelegate {
            func urlSession(
                _ session: URLSession, task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse,
                newRequest request: URLRequest,
                completionHandler: @escaping (URLRequest?) -> Void
            ) {
                completionHandler(nil)
            }
        }

        @MainActor
        private final class Session: RemoteSignInSession {
            let redirectURI = "spar-fixture:/signin"
            private unowned let seam: SignInSeam
            private var continuation: CheckedContinuation<RemoteSignInResult, Never>?
            private var isDone = false

            init(seam: SignInSeam) {
                self.seam = seam
            }

            func run(_ url: URL) async -> RemoteSignInResult {
                seam.started.append(url)
                switch seam.mode {
                case .wait:
                    return await withCheckedContinuation { continuation = $0 }
                case .denied:
                    return .callback(
                        URL(string: "\(redirectURI)?error=access_denied") ?? url)
                case .approve, .wrongState:
                    // The user's browser signs in on the server's own pages, without the app's
                    // cookies, and is sent back to the app.
                    let browser = URLSession(
                        configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
                    defer { browser.finishTasksAndInvalidate() }
                    guard let (_, response) = try? await browser.data(from: url),
                        let http = response as? HTTPURLResponse,
                        let location = http.value(forHTTPHeaderField: "Location"),
                        var callback = URLComponents(string: location)
                    else { return .failed("the fixture's sign-in page didn't answer") }
                    if seam.mode == .wrongState {
                        callback.queryItems = callback.queryItems?.map {
                            $0.name == "state" ? URLQueryItem(name: "state", value: "forged") : $0
                        }
                    }
                    return callback.url.map { .callback($0) } ?? .failed("no callback")
                }
            }

            func cancel() {
                seam.cancelled += 1
                continuation?.resume(returning: .cancelled)
                continuation = nil
            }

            func bringForward() {
                seam.forwarded += 1
            }
        }
    }

    extension RemoteWindowGroupTests {
        /// The shared cookie store has no session of the fixture's left from another test.
        func signedOutOfTheFixture() async {
            let store = WKWebsiteDataStore.default().httpCookieStore
            for cookie in await store.allCookies() where cookie.name == "fixture-user" {
                await store.deleteCookie(cookie)
            }
        }

        /// A remote window on the fixture server with a sign-in, at its sign-in page, with the
        /// seam standing in for the system's authentication session.
        func signedOutApp(_ seam: SignInSeam) async throws -> DesktopApplication {
            await signedOutOfTheFixture()
            let port = freePort()
            try await startServer(port: port, arguments: ["--sign-in"])
            let remote = try remote(port: port)
            try remote.group.signIn.makeSession = { seam.makeSession() }
            remote.openInitialWindow()
            // The page's own request was refused, so the window is at the sign-in page.
            try await waitForText("Ready to sign in", in: remote)
            return remote
        }

        @Test func aWindowSignsInThroughTheSystemsSessionAndTheServerAdmitsIt() async throws {
            let seam = SignInSeam()
            let remote = try await signedOutApp(seam)
            let webView = try remote.webView
            // The bridge offers the sign-in page the call, and the page calls it.
            let offered =
                try await webView.callAsyncJavaScriptBounded(
                    "return typeof window.sparDesktop.signIn;", arguments: [:], in: nil,
                    contentWorld: .page) as? String
            #expect(offered == "function")
            try await click("Sign in", in: webView)
            try await waitForText("Signed in as Ada", in: remote)
            try await waitForText("Client desktop", in: remote)
            #expect(seam.started.count == 1)
            let asked = try #require(seam.started.first)
            let items = URLComponents(url: asked, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(asked.path == "/sign-in")
            #expect(items.first { $0.name == "redirect_uri" }?.value == "spar-fixture:/signin")
            #expect(items.first { $0.name == "code_challenge_method" }?.value == "S256")
            #expect(items.contains { $0.name == "code_verifier" } == false)
            #expect(try remote.group.firstWindow.webView.url?.path == "/")
            #expect(try !remote.group.signIn.isActive)
        }

        @Test func theWaitingPageSaysWhereTheUserIsAndCancelEndsIt() async throws {
            let seam = SignInSeam(.wait)
            let remote = try await signedOutApp(seam)
            try await click("Sign in", in: remote.webView)
            try await waitForText("Continue signing in in your browser", in: remote)
            #expect(try remote.group.signIn.isActive)
            try await clickLink("Cancel", in: remote.webView)
            try await waitForText("Can't sign in to Fixture", in: remote)
            try await waitForText("The sign-in was cancelled.", in: remote)
            #expect(seam.cancelled == 1)
            #expect(try !remote.group.signIn.isActive)
            // Try Again goes back to the server, and so to the sign-in page, which works.
            seam.mode = .approve
            try await clickLink("Try Again", in: remote.webView)
            try await waitForText("Ready to sign in", in: remote)
            try await click("Sign in", in: remote.webView)
            try await waitForText("Signed in as Ada", in: remote)
        }

        @Test func aCallbackThatIsntThisAttemptsSignsNobodyIn() async throws {
            let seam = SignInSeam(.wrongState)
            let remote = try await signedOutApp(seam)
            try await click("Sign in", in: remote.webView)
            try await waitForText("Can't sign in to Fixture", in: remote)
            try await waitForText("The sign-in didn't come back to this window.", in: remote)
            // The window isn't signed in: its server's page sends it back to sign in.
            try await clickLink("Try Again", in: remote.webView)
            try await waitForText("Ready to sign in", in: remote)
        }

        @Test func aDeclinedSignInShowsTheCantSignInPage() async throws {
            let seam = SignInSeam(.denied)
            let remote = try await signedOutApp(seam)
            try await click("Sign in", in: remote.webView)
            try await waitForText("The sign-in was declined.", in: remote)
            try await waitForText("Try Again", in: remote)
        }

        @Test func anAttemptThatTakesTooLongEnds() async throws {
            let seam = SignInSeam(.wait)
            let remote = try await signedOutApp(seam)
            try remote.group.signIn.timeout = .milliseconds(300)
            try await click("Sign in", in: remote.webView)
            try await waitForText("The sign-in took too long.", in: remote)
            #expect(seam.cancelled == 1)
        }

        @Test func aSecondSignInWhileOneRunsBringsItForwardAndStartsNoOther() async throws {
            let seam = SignInSeam(.wait)
            let remote = try await signedOutApp(seam)
            try await click("Sign in", in: remote.webView)
            try await waitForText("Continue signing in in your browser", in: remote)
            let group = try remote.group
            group.windows.received(.signIn(path: "/sign-in"), from: group.firstWindow)
            #expect(seam.started.count == 1)
            #expect(seam.forwarded == 1)
        }

        @Test func theAppsOwnSignInAgainUsesTheLastNamedPageAndNothingBeforeOne() async throws {
            let seam = SignInSeam()
            let remote = try await signedOutApp(seam)
            let launch = try remote.group.launch
            // Nothing has named a sign-in page yet.
            #expect(launch.signInPath == nil)
            launch.beginSignIn?()
            #expect(seam.started.isEmpty)
            #expect(try !remote.group.signIn.isActive)
            try await click("Sign in", in: remote.webView)
            try await waitForText("Signed in as Ada", in: remote)
            #expect(launch.signInPath == "/sign-in")
            // "Sign In Again": the same flow, started from the app.
            launch.beginSignIn?()
            try await wait(for: "the second attempt to start") { seam.started.count == 2 }
            try await wait(for: "the second sign-in to finish") {
                (try? !remote.group.signIn.isActive) ?? false
            }
            try await waitForText("Signed in as Ada", in: remote)
        }

        @Test func aSessionSendsItsWindowToAPathOnTheServerAndTheNoteWindowsClose() async throws {
            let seam = SignInSeam()
            let remote = try await signedOutApp(seam)
            try await click("Sign in", in: remote.webView)
            try await waitForText("Signed in as Ada", in: remote)
            let group = try remote.group
            try await click("Open note 1", in: remote.webView)
            try await wait(for: "the note's window") { group.windows.windows.count == 2 }
            // The session sends the first window to the route that clears the cookie it can't
            // touch; the page leaves, so the session ends and its note window closes with it.
            try await click("Leave for sign-out", in: remote.webView)
            try await waitForText("Ready to sign in", in: remote)
            #expect(try remote.group.firstWindow.webView.url?.path == "/sign-in")
            try await wait(for: "the note to close") { group.windows.windows.count == 1 }
        }

        @Test func closingTheWindowEndsTheAttemptWithoutAPage() async throws {
            let seam = SignInSeam(.wait)
            let remote = try await signedOutApp(seam)
            try await click("Sign in", in: remote.webView)
            try await waitForText("Continue signing in in your browser", in: remote)
            try remote.group.firstWindow.window.close()
            try await wait(for: "the attempt to end") {
                (try? !remote.group.signIn.isActive) ?? false
            }
            #expect(seam.cancelled == 1)
        }

        @Test func quittingEndsTheAttempt() async throws {
            let seam = SignInSeam(.wait)
            let remote = try await signedOutApp(seam)
            try await click("Sign in", in: remote.webView)
            try await waitForText("Continue signing in in your browser", in: remote)
            try remote.group.leaveForQuit {}
            #expect(try !remote.group.signIn.isActive)
            #expect(seam.cancelled == 1)
        }

        @Test func theSystemSessionsSchemeIsTheAppsAndItsCallbackIsOnIt() {
            #expect(
                RemoteSignIn.callbackScheme(bundleIdentifier: "Com.Example.My_App")
                    == "spar-com.example.my-app")
            #expect(RemoteSignIn.callbackScheme(bundleIdentifier: nil) == "spar-app")
            #expect(RemoteSignIn.callbackScheme(bundleIdentifier: "") == "spar-app")
            let session = SystemSignInSession(scheme: "spar-com.example.app", anchor: nil)
            #expect(session.redirectURI == "spar-com.example.app:/signin")
        }

        @Test func theSystemSessionsCompletionCanBeCalledOffTheMainThread() async throws {
            let session = SystemSignInSession(scheme: "spar-com.example.app", anchor: nil)
            let completion = SystemSignInSession.completion(for: session)
            let callback = try #require(URL(string: "spar-com.example.app:/signin?code=c"))
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async {
                    completion(callback, nil)
                    done.resume()
                }
            }
            for _ in 0..<100 where session.result == nil { await Task.yield() }
            #expect(session.result == .callback(callback))
        }
    }
#endif
