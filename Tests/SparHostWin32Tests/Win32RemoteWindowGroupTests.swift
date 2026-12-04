#if os(Windows)
    import Foundation
    import Testing

    /// A remote window group beside an app's own windows and settings on the Windows host: the
    /// last-window rule, the quit's order, the can't-start page's settings button, the scene's
    /// rules, and the `app` scheme. Each runs as a scenario in a process of its own, as
    /// `Win32HostTests` does.
    @Suite(.serialized, .timeLimit(.minutes(3)))
    struct Win32RemoteWindowGroupTests {
        private func run(_ scenario: String, sourceLocation: SourceLocation = #_sourceLocation)
            async throws
        {
            try await Win32HostTests().run(scenario, seconds: 150, sourceLocation: sourceLocation)
        }

        @Test func aRemoteGroupSitsBesideALocalGroupAndSettingsInOneApp() async throws {
            try await run("a-remote-group-sits-beside-a-local-group-and-settings")
        }

        @Test func aRemoteGroupAfterALocalOneDoesntOpenAtLaunch() async throws {
            try await run("a-remote-group-after-a-local-one-does-not-open-at-launch")
        }

        @Test func closingTheLastRemoteWindowWithOnlySettingsOpenQuits() async throws {
            try await run("closing-the-last-remote-window-with-only-settings-open-quits")
        }

        @Test func aLocalWindowKeepsTheAppAliveWhenTheRemoteOnesClose() async throws {
            try await run("a-local-window-keeps-the-app-alive-when-the-remote-ones-close")
        }

        @Test func aRemoteWindowKeepsTheAppAliveWhenTheLocalOnesClose() async throws {
            try await run("a-remote-window-keeps-the-app-alive-when-the-local-ones-close")
        }

        @Test func theQuitTellsTheRemotePagesTheyAreLeavingBeforeTheHandlers() async throws {
            try await run("the-quit-tells-the-remote-pages-they-are-leaving-before-the-handlers")
        }

        @Test func aSecondRemoteWindowGroupWarnsAndIsIgnored() async throws {
            try await run("a-second-remote-window-group-warns-and-is-ignored")
        }

        @Test func theCantStartPageHasNoSettingsButtonWithoutASettingsScene() async throws {
            try await run(
                "the-cant-start-page-has-no-settings-button-without-a-settings-scene")
        }

        @Test func theCantStartPagesSettingsButtonOpensSettingsAndTheWindowStays() async throws {
            try await run(
                "the-cant-start-pages-settings-button-opens-settings-and-the-window-stays")
        }

        @Test func aDefaultSizeSizesTheFirstRemoteWindowWhichSavesItsSize() async throws {
            try await run("a-default-size-sizes-the-first-remote-window-which-saves-its-size")
        }

        /// The server's sign-in page hands the sign-in to the default browser, which the scenario
        /// plays against a real loopback listener: a good callback signs the window in; another
        /// state, a declined sign-in, Cancel and a timeout don't.
        @Test func aRemoteAppSignsInThroughTheBrowser() async throws {
            try await run("a-remote-app-signs-in-through-the-browser")
        }

        /// The session's menus are merged with the app's own and handed back to the page to draw,
        /// and an item of the app's the page asks for runs in the app.
        @Test func aRemotePagesMenuBarIsTheSessionsMergedWithTheAppsOwn() async throws {
            try await run("a-remote-pages-menu-bar-is-the-sessions-merged-with-the-apps-own")
        }

        /// The lock page a suspended session shows loads in a frame of the remote window, reaches
        /// the desktop bridge through its parent, and brings the app back.
        @Test func aLockPageLoadsInAFrameOfTheRemoteWindowAndResumes() async throws {
            try await run("a-lock-page-loads-in-a-frame-of-the-remote-window-and-resumes")
        }

        @Test func aRemotePageCantReachTheAppsOwnScheme() async throws {
            try await run("a-remote-page-cant-reach-the-apps-own-scheme")
        }
    }
#endif
