#if os(Linux)
    import CGtk
    import Foundation
    import Observation
    import SparCore
    import SparRuntime
    import Testing

    @testable import SparHostGTK
    @testable import SparNative

    @MainActor
    @Observable private final class TrayModel {
        var isInserted = true
    }

    private struct TrayPage: View {
        @Environment(\.quit) private var quit

        var body: some View {
            VStack {
                Text("tray page")
                Button("Quit now") { quit() }
            }
            .frame(width: 280, height: 90)
        }
    }

    private struct TrayOnly: Scene {
        let model: TrayModel

        var body: some Scene {
            MenuBarExtra("Tray", image: "tray.png", isInserted: Bindable(model).isInserted) {
                TrayPage()
            }
        }
    }

    private struct WindowAndTray: Scene {
        let model: TrayModel

        var body: some Scene {
            WindowGroup("Main", id: "spar-test-tray-main") { Text("main window") }
            MenuBarExtra("Tray", image: "tray.png", isInserted: Bindable(model).isInserted) {
                TrayPage()
            }
        }
    }

    private struct QuitView: View {
        @Environment(\.quit) private var quit

        var body: some View {
            Button("Quit from window") { quit() }
        }
    }

    private struct WindowOnly: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-tray-main") { QuitView() }
        }
    }

    private struct MissingImage: Scene {
        var body: some Scene {
            MenuBarExtra("Tray", image: "missing.png") { Text("tray page") }
        }
    }

    /// The menu bar item on GTK: a StatusNotifierItem that registers with a watcher, shows its
    /// page when activated, and follows `isInserted`, and the rule for when the app quits.
    ///
    /// The tests run under `dbus-run-session`, so the session bus is private to them. Each test
    /// that needs a watcher starts a fake one on a connection of its own, which answers
    /// `RegisterStatusNotifierItem` and records what it was given.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(2)))
    struct GtkMenuBarExtraTests {
        private static let watcherName = "org.kde.StatusNotifierWatcher"

        private let application: UnsafeMutableRawPointer
        private let assets: AppAssets

        init() throws {
            gtk_init()
            application = try #require(
                spar_application_new("dev.spar.tests.tray\(UInt32.random(in: 0...UInt32.max))"))
            #expect(spar_application_register(application) != 0, "the session bus is missing")
            // Three pixels: opaque red, half transparent black, and clear; and the same drawn
            // twice as wide and tall, as the `@2x` file.
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-tray-\(UUID().uuidString)")
                .appendingPathComponent("Assets")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try #require(
                Data(
                    base64Encoded:
                        "iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAAEklEQVR4nGP4z8AARAwNQMwAABd4An//VR1GAAAAAElFTkSuQmCC"
                )
            ).write(to: folder.appendingPathComponent("tray.png"))
            try #require(
                Data(
                    base64Encoded:
                        "iVBORw0KGgoAAAANSUhEUgAAAAYAAAACCAYAAAB7Xa1eAAAAGElEQVR4nGP4z8DwH4QZGBgaoBgCcEkAADY5Cfn71kwPAAAAAElFTkSuQmCC"
                )
            ).write(to: folder.appendingPathComponent("tray@2x.png"))
            assets = try #require(AppAssets(folder: folder))
        }

        private func app(_ scene: any Scene) -> GtkDesktopApplication {
            GtkDesktopApplication(
                name: "Test", application: application, placements: WindowPlacements(file: nil),
                appAssets: assets, scene: scene)
        }

        /// Runs GTK's events until `condition` holds, or fails after `seconds`.
        private func pump(
            _ what: String, seconds: Double = 30, sourceLocation: SourceLocation = #_sourceLocation,
            until condition: () async -> Bool
        ) async {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                for _ in 0..<200 where g_main_context_iteration(nil, 0) != 0 {}
                if await condition() {
                    return
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        /// Runs GTK's events for `seconds`, for something that must not happen.
        private func idle(_ seconds: Double) async {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                for _ in 0..<200 where g_main_context_iteration(nil, 0) != 0 {}
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        private func take(_ raw: UnsafeMutablePointer<CChar>?) -> String? {
            guard let raw else { return nil }
            defer { g_free(raw) }
            return String(cString: raw)
        }

        private func evaluate(_ page: GtkPage, _ script: String) async -> String? {
            var result: String??
            page.evaluate(script) { result = .some($0) }
            await pump("the script \(script)", seconds: 10) { result != nil }
            return result ?? nil
        }

        private func waitFor(
            _ window: GtkAppWindow, toShow text: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async {
            await pump("the page to show \(text)", sourceLocation: sourceLocation) {
                await evaluate(window.page, "document.body.innerText")?.contains(text) == true
            }
        }

        private func click(_ window: GtkAppWindow, _ title: String) async {
            _ = await evaluate(
                window.page,
                "[...document.querySelectorAll('button, a')].find((b) => b.innerText.trim() === '\(title)').click(); 'ok'"
            )
        }

        // MARK: The bus

        /// A connection of its own to the session bus.
        private func makeBus() throws -> UnsafeMutableRawPointer {
            try #require(spar_test_bus_new(), "the session bus is missing")
        }

        private func hasOwner(_ bus: UnsafeMutableRawPointer, _ name: String) -> Bool {
            spar_test_name_has_owner(bus, name) != 0
        }

        /// Starts a watcher on `bus`, once nothing else is one.
        private func startWatcher(_ bus: UnsafeMutableRawPointer) async {
            #expect(!hasOwner(bus, Self.watcherName), "a watcher is already on the bus")
            #expect(spar_test_watcher_start(bus) != 0)
            await pump("the watcher's name") { spar_test_watcher_has_name(bus) != 0 }
        }

        /// Ends the watcher and waits until the bus says it's gone.
        private func stopWatcher(_ bus: UnsafeMutableRawPointer) async {
            spar_test_watcher_stop(bus)
            await pump("the watcher to go") { !hasOwner(bus, Self.watcherName) }
        }

        private func service(_ bus: UnsafeMutableRawPointer, _ index: Int) -> String? {
            take(spar_test_watcher_service(bus, Int32(index)))
        }

        private func registrations(_ bus: UnsafeMutableRawPointer) -> Int {
            Int(spar_test_watcher_count(bus))
        }

        /// What the item exposes on the bus as `name`.
        private func property(
            _ bus: UnsafeMutableRawPointer, _ service: String, _ name: String
        ) async -> String {
            spar_test_get_property(bus, service, name)
            var text = ""
            await pump("the property \(name)") {
                guard let found = take(spar_test_result(bus)) else { return false }
                text = found
                return true
            }
            return text
        }

        /// Ends what a test started: the items, the windows and the watcher.
        private func finish(_ app: GtkDesktopApplication, _ bus: UnsafeMutableRawPointer) async {
            for item in app.menuBarItems.values {
                item.remove()
            }
            for window in app.windows {
                window.window.close()
            }
            await pump("every window to close") { app.windows.isEmpty }
            await stopWatcher(bus)
            spar_test_bus_free(bus)
        }

        /// The tray image's pixels as the bus carries them, ARGB with straight alpha: the 1x file
        /// and then the `@2x` one.
        private static let expectedIcons: String = {
            let red = "ffff0000"
            let half = "80000000"
            let clear = "00000000"
            let row =
                String(repeating: red, count: 2) + String(repeating: half, count: 2)
                + String(repeating: clear, count: 2)
            return "3x1:" + red + half + clear + ";6x2:" + row + row
        }()

        // MARK: The item

        @Test func itRegistersWithTheWatcherAndExposesItsProperties() async throws {
            let bus = try makeBus()
            await startWatcher(bus)
            let app = app(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the registration") { registrations(bus) == 1 }
            let name = try #require(service(bus, 0))
            #expect(name == item.busName)
            #expect(name.hasPrefix("org.kde.StatusNotifierItem-\(getpid())-"), "\(name)")
            await pump("the item to be shown") { item.presence == .shown }
            #expect(hasOwner(bus, name))

            let title = await property(bus, name, "Title")
            let id = await property(bus, name, "Id")
            let category = await property(bus, name, "Category")
            let status = await property(bus, name, "Status")
            let icons = await property(bus, name, "IconPixmap")
            #expect(title == "Tray")
            #expect(id == "Test")
            #expect(category == "ApplicationStatus")
            #expect(status == "Active")
            #expect(icons == Self.expectedIcons)
            #expect(item.page == nil, "registering doesn't open the page")
            #expect(app.windows.isEmpty)
            await finish(app, bus)
        }

        @Test func anItemThatCannotOwnItsNameRegistersByItsUniqueName() async throws {
            let bus = try makeBus()
            await startWatcher(bus)
            let app = app(TrayOnly(model: TrayModel()))
            // The item exists before it's on the bus, so its name can be taken first, as a
            // sandbox without permission to own it would leave it.
            let item = GtkMenuBarExtraItem(
                extra: app.scenes.menuBarExtras[0], id: "Test", application: app, assets: assets)
            let name = try #require(item.busName)
            spar_test_name_take(bus, name)
            await pump("the name to be taken") { hasOwner(bus, name) }
            item.begin()
            await pump("the registration") { registrations(bus) == 1 }
            let registered = try #require(service(bus, 0))
            let sender = try #require(take(spar_test_watcher_sender(bus, 0)))
            #expect(registered.hasPrefix(":"), "\(registered) is the connection's unique name")
            #expect(registered == sender, "the unique name is the sender's")
            await pump("the item to be shown") { item.presence == .shown }

            let title = await property(bus, registered, "Title")
            #expect(title == "Tray", "the item answers at its unique name")
            item.remove()
            await pump("the item to go") { item.busName == nil }
            for window in app.windows {
                window.window.close()
            }
            await pump("every window to close") { app.windows.isEmpty }
            await stopWatcher(bus)
            spar_test_bus_free(bus)
        }

        @Test func activatingTheItemShowsThePageInAWindowSizedToItsContent() async throws {
            let bus = try makeBus()
            await startWatcher(bus)
            let app = app(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the registration") { registrations(bus) == 1 }
            let name = try #require(service(bus, 0))
            #expect(item.page == nil)

            spar_test_activate(bus, name, 10, 20)
            await pump("the first activation") { take(spar_test_result(bus)) == "ok" }
            await pump("the page") { item.page != nil }
            let page = try #require(item.page)
            await waitFor(page, toShow: "tray page")
            #expect(page.title == "Tray")

            // The width is the content's, and the height follows it, less the window's chrome.
            await pump("the content's size") { item.measuredSize != nil }
            #expect(item.measuredSize == Size(width: 280, height: 90))
            let placement = page.savedPlacement
            #expect(placement.width == 280)
            #expect(placement.height >= 90 && placement.height < 90 + 200, "\(placement)")

            // Activating again brings the same window forward.
            spar_test_activate(bus, name, 0, 0)
            await pump("the second activation") { take(spar_test_result(bus)) == "ok" }
            #expect(item.page === page)

            page.close()
            await pump("the page to close") { item.page == nil }
            spar_test_activate(bus, name, 0, 0)
            await pump("the page again") { item.page != nil }
            #expect(item.page !== page, "a closed page opens as a new window")
            await finish(app, bus)
        }

        @Test func withNoWatcherThePageOpensAsAWindow() async throws {
            let bus = try makeBus()
            #expect(!hasOwner(bus, Self.watcherName), "a watcher is on the bus")
            let app = app(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the item to find no watcher") { item.presence == .absent }
            let page = try #require(item.page, "the page opens as a window")
            await waitFor(page, toShow: "tray page")
            #expect(!app.hasInsertedMenuBarExtra, "an item nothing shows keeps nothing alive")
            #expect(app.hasOpenMenuBarExtraPage)
            await finish(app, bus)
        }

        @Test func aWatcherThatAppearsLaterShowsTheItem() async throws {
            let bus = try makeBus()
            let app = app(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the item to find no watcher") { item.presence == .absent }
            #expect(item.page != nil)

            await startWatcher(bus)
            await pump("the registration") { registrations(bus) == 1 }
            await pump("the item to be shown") { item.presence == .shown }
            #expect(item.hasBeenShown)
            await finish(app, bus)
        }

        @Test func aWatcherWithNoHostDoesNotShowTheItemAndThePageOpensAsAWindow() async throws {
            let bus = try makeBus()
            spar_test_watcher_set_host(bus, 0)
            await startWatcher(bus)
            let app = app(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the registration") { registrations(bus) == 1 }
            await pump("the item to find no host") { item.presence == .absent }
            #expect(!item.hasBeenShown)
            let page = try #require(item.page, "the page opens as a window")
            await waitFor(page, toShow: "tray page")
            #expect(!app.hasInsertedMenuBarExtra, "an item nothing shows keeps nothing alive")
            #expect(app.hasOpenMenuBarExtraPage)
            await finish(app, bus)
        }

        @Test func aHostThatRegistersLaterShowsTheItem() async throws {
            let bus = try makeBus()
            spar_test_watcher_set_host(bus, 0)
            await startWatcher(bus)
            let app = app(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the item to find no host") { item.presence == .absent }
            #expect(item.page != nil)

            spar_test_watcher_set_host(bus, 1)
            await pump("the item to be shown") { item.presence == .shown }
            #expect(item.hasBeenShown)
            #expect(registrations(bus) == 1, "the item registered once, and stays registered")

            // A host that leaves again takes the item's place with it, and one returning restores it.
            spar_test_watcher_set_host(bus, 0)
            await pump("the item to lose its host") { item.presence == .absent }
            #expect(item.keepsAppAlive, "a host that restarts brings the item back")
            spar_test_watcher_set_host(bus, 1)
            await pump("the item to be shown again") { item.presence == .shown }
            await finish(app, bus)
        }

        @Test func aMissingImageIsReportedAndTheItemStillRegisters() async throws {
            let bus = try makeBus()
            await startWatcher(bus)
            let app = app(MissingImage())
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the registration") { registrations(bus) == 1 }
            let name = try #require(service(bus, 0))
            let icons = await property(bus, name, "IconPixmap")
            let iconName = await property(bus, name, "IconName")
            #expect(icons.isEmpty)
            #expect(!iconName.isEmpty, "a theme icon stands in")
            await pump("the item to be shown") { item.presence == .shown }
            await finish(app, bus)
        }

        @Test func isInsertedFalseUnregistersTheItemAndTrueRegistersItAgain() async throws {
            let bus = try makeBus()
            await startWatcher(bus)
            let model = TrayModel()
            let app = app(TrayOnly(model: model))
            app.syncMenuBarExtras()
            await pump("the registration") { registrations(bus) == 1 }
            let first = try #require(service(bus, 0))
            await pump("the item to be shown") { app.menuBarItems[0]?.presence == .shown }
            #expect(hasOwner(bus, first))

            model.isInserted = false
            await pump("the item to go") { app.menuBarItems[0] == nil }
            await pump("its name to leave the bus") { !hasOwner(bus, first) }

            model.isInserted = true
            await pump("the item again") { registrations(bus) == 2 }
            let second = try #require(service(bus, 1))
            #expect(second != first)
            await pump("the new item to be shown") { app.menuBarItems[0]?.presence == .shown }
            #expect(hasOwner(bus, second))
            let title = await property(bus, second, "Title")
            #expect(title == "Tray")
            await finish(app, bus)
        }

        // MARK: Quitting

        /// An app the way the GTK host runs it: held, and quitting itself, with the end of the
        /// quit recorded instead of ending the process.
        private func running(_ scene: any Scene) -> (GtkDesktopApplication, Counter) {
            let app = app(scene)
            let quits = Counter()
            app.quitCoordinator.quit = { quits.count += 1 }
            app.keepRunning()
            return (app, quits)
        }

        @MainActor
        private final class Counter {
            var count = 0
        }

        @Test func theAppHoldsItsApplicationWhileItRuns() async throws {
            let (app, _) = running(WindowOnly())
            #expect(app.isHolding)
            #expect(app.quitsWhenNothingIsLeft)
        }

        @Test func closingTheLastWindowQuitsWhenNoItemIsInserted() async throws {
            let (app, quits) = running(WindowOnly())
            let window = try #require(app.openInitialWindow())
            window.close()
            await pump("the quit") { quits.count == 1 }
        }

        @Test func closingTheLastWindowKeepsTheAppWhileAnItemIsShown() async throws {
            let bus = try makeBus()
            await startWatcher(bus)
            let model = TrayModel()
            let (app, quits) = running(WindowAndTray(model: model))
            let window = try #require(app.openInitialWindow())
            app.syncMenuBarExtras()
            await pump("the item to be shown") { app.menuBarItems[0]?.presence == .shown }

            window.close()
            await pump("the window to close") { app.windows.isEmpty }
            await idle(0.3)
            #expect(quits.count == 0, "the item keeps the app running")
            #expect(!app.quitCoordinator.isQuitting)

            // The last item going, with no window open, ends the app.
            model.isInserted = false
            await pump("the quit") { quits.count == 1 }
            await finish(app, bus)
        }

        @Test func anAppOfOnlyAnItemKeepsRunningWithNoWindow() async throws {
            let bus = try makeBus()
            await startWatcher(bus)
            let (app, quits) = running(TrayOnly(model: TrayModel()))
            #expect(app.openInitialWindow() == nil, "there is no window to open")
            app.syncMenuBarExtras()
            app.quitIfNothingLeft()
            await pump("the item to be shown") { app.menuBarItems[0]?.presence == .shown }
            await idle(0.3)
            #expect(quits.count == 0)
            #expect(app.windows.isEmpty)
            await finish(app, bus)
        }

        @Test func anItemNoWatcherShowsDoesNotKeepTheAppRunning() async throws {
            let bus = try makeBus()
            let (app, quits) = running(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the page") { item.page != nil }
            await idle(0.3)
            #expect(quits.count == 0, "the page is a window, and it's open")

            // Closing it leaves nothing to reach the app by.
            try #require(item.page).close()
            await pump("the quit") { quits.count == 1 }
            await finish(app, bus)
        }

        @Test func aWatcherThatGoesAwayAfterShowingTheItemIsWaitedFor() async throws {
            let bus = try makeBus()
            await startWatcher(bus)
            let (app, quits) = running(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the item to be shown") { item.presence == .shown }

            await stopWatcher(bus)
            await pump("the item to lose its watcher") { item.presence == .absent }
            await idle(0.3)
            #expect(quits.count == 0, "a shell that restarts brings the item back")
            #expect(item.page == nil, "and the page doesn't pop up meanwhile")

            #expect(spar_test_watcher_start(bus) != 0)
            await pump("the registration again") { registrations(bus) == 2 }
            await pump("the item to be shown again") { item.presence == .shown }
            await finish(app, bus)
        }

        @Test func aViewInAWindowQuitsTheAppThroughItsEnvironment() async throws {
            let (app, quits) = running(WindowOnly())
            let window = try #require(app.openInitialWindow())
            await waitFor(window.window, toShow: "Quit from window")
            await click(window.window, "Quit from window")
            await pump("the quit") { quits.count == 1 }
            #expect(app.quitCoordinator.isQuitting)
            await pump("the quit to finish") { app.quitCoordinator.hasFinished }
            window.close()
            await pump("the window to close") { app.windows.isEmpty }
        }

        @Test func aTerminationSignalQuitsThroughTheQuitCoordinator() async throws {
            let (app, quits) = running(WindowOnly())
            GtkApplicationHost.quit(onSignal: 15, running: app)
            #expect(app.quitCoordinator.isQuitting, "the signal starts the coordinator's quit")
            await pump("the quit") { quits.count == 1 }
            await pump("the quit to finish") { app.quitCoordinator.hasFinished }
        }

        @Test func aViewInTheItemsPageQuitsTheAppThroughItsEnvironment() async throws {
            let bus = try makeBus()
            await startWatcher(bus)
            let (app, quits) = running(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            await pump("the registration") { registrations(bus) == 1 }
            let name = try #require(service(bus, 0))
            spar_test_activate(bus, name, 0, 0)
            await pump("the page") { item.page != nil }
            let page = try #require(item.page)
            await waitFor(page, toShow: "Quit now")
            await click(page, "Quit now")
            await pump("the quit") { quits.count == 1 }
            await finish(app, bus)
        }
    }
#endif
