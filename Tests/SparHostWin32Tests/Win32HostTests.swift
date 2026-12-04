#if os(Windows)
    import Foundation
    import Testing

    /// Drives the Windows host end to end, each test in a process of its own: WebView2 needs a
    /// thread in COM's single-threaded apartment that pumps its window messages, which the test
    /// runner's main actor isn't. `SparWin32Scenarios` runs a named scenario on its main thread,
    /// through the host's message loop; the real apps run the same way.
    @Suite(.serialized, .timeLimit(.minutes(3)))
    struct Win32HostTests {
        static let directory = URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent()

        /// Runs a scenario and expects it to pass, showing what it printed when it doesn't.
        func run(
            _ scenario: String, seconds: Double = 120,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            let executable = Self.directory.appendingPathComponent("SparWin32Scenarios.exe")
            try #require(
                FileManager.default.fileExists(atPath: executable.path),
                "SparWin32Scenarios isn't built next to the tests: swift build",
                sourceLocation: sourceLocation)
            let process = Process()
            process.executableURL = executable
            process.arguments = [scenario]
            var environment = ProcessInfo.processInfo.environment
            environment["SPAR_TRACE"] = "1"
            process.environment = environment
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-scenario-\(UUID().uuidString).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            let output = try FileHandle(forWritingTo: log)
            process.standardOutput = output
            process.standardError = output
            try process.run()
            try output.close()
            defer { try? FileManager.default.removeItem(at: log) }
            let deadline = Date().addingTimeInterval(seconds)
            while process.isRunning, Date() < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
            let timedOut = process.isRunning
            if timedOut {
                process.terminate()
            }
            let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            #expect(
                !timedOut, "the scenario hung; it said:\n\(text)", sourceLocation: sourceLocation)
            #expect(
                timedOut || process.terminationStatus == 0,
                "the scenario failed; it said:\n\(text)", sourceLocation: sourceLocation)
            #expect(
                !text.contains("[Spar] error"), "\(text)", sourceLocation: sourceLocation)
        }

        @Test func aPageRendersItsViewAndAnswersClicks() async throws {
            try await run("page-renders-and-answers-clicks")
        }

        @Test func thePageNavigatesNowhereElse() async throws {
            try await run("page-navigates-nowhere-else")
        }

        @Test func iconsDrawFromTheSpriteInThePage() async throws {
            try await run("icons-draw-from-the-sprite-in-the-page")
        }

        @Test func dataImagesDrawUnderThePageSecurityPolicy() async throws {
            try await run("data-images-draw-under-the-page-security-policy")
        }

        @Test func contextMenusAreThePagesToDecide() async throws {
            try await run("context-menus-are-the-pages-to-decide")
        }

        @Test func aDragMovesAnItemBetweenListsByPointerAndByKeyboard() async throws {
            try await run("a-drag-moves-an-item-between-lists")
        }

        @Test func aToolbarSitsBelowTheSafeAreaAndItsButtonsReachSwift() async throws {
            try await run("a-toolbar-sits-below-the-safe-area-and-its-buttons-reach-swift")
        }

        @Test func aFormTakesTypingTogglesListsSheetsAndItsPluginsFields() async throws {
            try await run("form-takes-typing-toggles-lists-sheets-and-plugin-fields")
        }

        @Test func groupsOpenWindowsAndValuesFindTheirWindow() async throws {
            try await run("groups-open-windows-and-values-find-their-window")
        }

        @Test func viewsOpenAndCloseWindowsThroughTheirEnvironment() async throws {
            try await run("views-open-and-close-windows-through-their-environment")
        }

        @Test func aGroupsFirstWindowReopensWhereItWas() async throws {
            try await run("a-groups-first-window-reopens-where-it-was")
        }

        @Test func theTitleAndTheGoMenuFollowTheStack() async throws {
            try await run("the-title-and-the-go-menu-follow-the-stack")
        }

        @Test func menusFollowWindowsConventionsAndTheModel() async throws {
            try await run("menus-follow-windows-conventions-and-the-model")
        }

        @Test func theEditMenuWorksInTextFields() async throws {
            try await run("the-edit-menu-works-in-text-fields")
        }

        @Test func theMenuBarCoversNothing() async throws {
            try await run("the-menu-bar-covers-nothing")
        }

        @Test func anExtensionRendersAndTellsTheApp() async throws {
            try await run("an-extension-renders-and-tells-the-app")
        }

        @Test func aRemoteAppShowsTheServersPage() async throws {
            try await run("a-remote-app-shows-the-servers-page")
        }

        @Test func aRemoteAppOpensTheWindowsItsPageAsksFor() async throws {
            try await run("a-remote-app-opens-the-windows-its-page-asks-for")
        }

        @Test func theDesktopCookieGoesWithThePageAndItsWebSocket() async throws {
            try await run("the-desktop-cookie-goes-with-the-page-and-its-websocket")
        }

        @Test func aClosureAppStartsFailsTriesAgainAndRestarts() async throws {
            try await run("a-closure-app-starts-fails-tries-again-and-restarts")
        }

        @Test func aPageANewerLoadReplacesIsNotAFailure() async throws {
            try await run("a-page-a-newer-load-replaces-is-not-a-failure")
        }

        @Test func aSecondLaunchStartsNoSecondServer() async throws {
            try await run("a-second-launch-starts-no-second-server")
        }

        @Test func closingTheLastWindowRunsTheQuitHandler() async throws {
            try await run("closing-the-last-window-runs-the-quit-handler")
        }

        @Test func theSessionEndingRunsTheQuitHandlerWithinTheCap() async throws {
            try await run("the-session-ending-runs-the-quit-handler-within-the-cap")
        }

        @Test func aMenuBarItemPutsItsIconInTheNotificationArea() async throws {
            try await run("a-menu-bar-item-puts-its-icon-in-the-notification-area")
        }

        @Test func selectingTheIconShowsThePopupAndItsSizeFollowsTheContent() async throws {
            try await run("selecting-the-icon-shows-the-popup-and-its-size-follows-the-content")
        }

        @Test func aMenuBarImageIsFittedAndTintedForTheTaskbar() async throws {
            try await run("a-menu-bar-image-is-fitted-and-tinted-for-the-taskbar")
        }

        @Test func aThemeChangeGivesTheShellAnIconInTheNewColor() async throws {
            try await run("a-theme-change-gives-the-shell-an-icon-in-the-new-color")
        }

        @Test func thePopupStaysOpenWhileAListOrDialogOfItsOwnTakesFocus() async throws {
            try await run("the-popup-stays-open-while-a-list-or-dialog-of-its-own-takes-focus")
        }

        @Test func filePanelsWorkFromThePopup() async throws {
            try await run("file-panels-work-from-the-popup")
        }

        @Test func isInsertedRemovesTheIconAndAddsItBack() async throws {
            try await run("isinserted-removes-the-icon-and-adds-it-back")
        }

        @Test func anAppWithOnlyAnItemStaysAndOneWithoutAnItemQuits() async throws {
            try await run("an-app-with-only-an-item-stays-and-one-without-an-item-quits")
        }

        @Test func aViewsQuitRunsTheAppsQuitPath() async throws {
            try await run("a-views-quit-runs-the-apps-quit-path")
        }

        @Test func theSettingsSceneOpensOneWindowFromTheMenuAndTheEnvironment() async throws {
            try await run("the-settings-scene-opens-one-window-from-the-menu-and-the-environment")
        }

        @Test func theSettingsWindowDoesNotKeepTheAppAlive() async throws {
            try await run("the-settings-window-does-not-keep-the-app-alive")
        }

        @Test func theAppsQuitHandlersRunTogetherAndWhenTheSessionEnds() async throws {
            try await run("the-apps-quit-handlers-run-together-and-when-the-session-ends")
        }

        @Test func openAndSaveDialogsAnswerTheViewThatAsked() async throws {
            try await run("dialogs-answer-the-view-that-asked")
        }

        /// Runs the real Counter app, whose Win32 message loop runs Swift's main actor, and waits
        /// for the page to report it fetched its first frames.
        @Test func theCounterAppRunsOnTheMessageLoop() async throws {
            let executable = Self.directory.appendingPathComponent("Counter.exe")
            try #require(
                FileManager.default.fileExists(atPath: executable.path),
                "Counter isn't built next to the tests: swift build")
            let process = Process()
            process.executableURL = executable
            var environment = ProcessInfo.processInfo.environment
            environment["SPAR_REPORT_READY"] = "1"
            environment["SPAR_TRACE"] = "1"
            process.environment = environment
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-counter-\(UUID().uuidString).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            let errors = try FileHandle(forWritingTo: log)
            process.standardError = errors
            try process.run()
            try errors.close()
            let text = { (try? String(contentsOf: log, encoding: .utf8)) ?? "" }
            defer {
                if process.isRunning {
                    process.terminate()
                }
                try? FileManager.default.removeItem(at: log)
            }
            let deadline = Date().addingTimeInterval(45)
            while Date() < deadline, process.isRunning, !text().contains("[Spar] ready") {
                try await Task.sleep(for: .milliseconds(50))
            }
            if !text().contains("[Spar] ready") {
                print("[test] the Counter app never became ready; it said:\n\(text())")
            }
            #expect(text().contains("[Spar] ready"), "the app said: \(text())")
            #expect(process.isRunning, "the app quit: \(text())")
            #expect(!text().contains("[Spar] error"), "\(text())")

            // Counter's two pictures come from its Assets folder, which its debug build finds
            // from its source file: both are asked for at the app's own path, and neither is
            // missing.
            let pictures = [
                "request app://spar/assets/counter-mark.png",
                "request app://spar/assets/counter-divider.svg",
            ]
            let askedBy = Date().addingTimeInterval(15)
            while Date() < askedBy, process.isRunning, !pictures.allSatisfy({ text().contains($0) })
            {
                try await Task.sleep(for: .milliseconds(50))
            }
            for picture in pictures {
                #expect(text().contains(picture), "the app said: \(text())")
            }
            #expect(!text().contains("[Spar] error"), "\(text())")
        }
    }
#endif
