#if os(macOS)
    import AppKit
    import Observation
    import SparCore
    import Testing
    import WebKit

    @testable import SparHostAppKit
    @testable import SparNative

    @MainActor
    @Observable private final class TrayModel {
        var isInserted = true
        var taps = 0
    }

    private struct TrayPage: View {
        @Environment(\.quit) private var quit

        var body: some View {
            VStack {
                Text("tray page")
                Button("Quit now") { quit() }
            }
            .frame(width: 240)
        }
    }

    private struct PanelPage: View {
        @Environment(\.openPanel) private var openPanel
        @Environment(\.savePanel) private var savePanel
        @State private var result = "nothing yet"

        var body: some View {
            VStack {
                Text(result)
                Button("Choose") {
                    Task {
                        let paths = await openPanel(types: ["json"], allowsMultiple: true)
                        result = "opened " + paths.joined(separator: ",")
                    }
                }
                Button("Save as") {
                    Task {
                        let path = await savePanel(suggestedName: "notes.json", types: ["json"])
                        result = "saved " + (path ?? "none")
                    }
                }
            }
            .frame(width: 240)
        }
    }

    private struct PanelTray: Scene {
        var body: some Scene {
            MenuBarExtra("Tray", image: "tray.png") { PanelPage() }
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

    private struct WindowOnly: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-tray-main") {
                QuitView()
            }
        }
    }

    private struct QuitView: View {
        @Environment(\.quit) private var quit

        var body: some View {
            Button("Quit from window") { quit() }
        }
    }

    private struct MissingImage: Scene {
        var body: some Scene {
            MenuBarExtra("Tray", image: "missing.png") { Text("tray page") }
        }
    }

    /// Records what the quit does, in order.
    @MainActor
    private final class Journal {
        var entries: [String] = []
    }

    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)), .ownsImageCatalog)
    struct MenuBarExtraTests {
        /// An `Assets` folder with a template image, drawn here, and its `@2x` version.
        private func assets() throws -> AppAssets {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-tray-\(UUID().uuidString)")
                .appendingPathComponent("Assets")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png(pixels: 16).write(to: folder.appendingPathComponent("tray.png"))
            try png(pixels: 32).write(to: folder.appendingPathComponent("tray@2x.png"))
            return try #require(AppAssets(folder: folder))
        }

        /// A black disc on a clear background, as a menu bar template image is drawn.
        private func png(pixels: Int) throws -> Data {
            let rep = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: pixels, height: pixels)).fill()
            NSGraphicsContext.restoreGraphicsState()
            return try #require(rep.representation(using: .png, properties: [:]))
        }

        private func app(_ scene: any Scene) throws -> DesktopApplication {
            DesktopApplication(
                name: "Test", showsWindows: false, appAssets: try assets(), scene: scene)
        }

        private func hidden(_ item: MenuBarExtraItem) throws -> HiddenStatusItem {
            try #require(item.surface as? HiddenStatusItem)
        }

        private func waitUntil(
            _ what: String, sourceLocation: SourceLocation = #_sourceLocation,
            _ condition: () async throws -> Bool
        ) async throws {
            for _ in 0..<500 {
                if try await condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        private func pageText(_ item: MenuBarExtraItem) async -> String {
            let text = try? await item.host.webView.callAsyncJavaScriptBounded(
                "return document.getElementById('app')?.innerText ?? '';", arguments: [:],
                in: nil, contentWorld: .page)
            return text as? String ?? ""
        }

        private func clickInPopover(_ item: MenuBarExtraItem, _ title: String) async throws {
            _ = try await item.host.webView.callAsyncJavaScriptBounded(
                """
                [...document.querySelectorAll('button')].find((b) => b.textContent.trim() === '\(title)').click();
                """, arguments: [:], in: nil, contentWorld: .page)
        }

        @Test func anItemIsInTheStatusBarWithATemplateImage() throws {
            let app = try app(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            let surface = try hidden(item)
            #expect(app.menuBarItems.count == 1)
            #expect(surface.title == "Tray")
            let image = try #require(surface.image)
            #expect(image.isTemplate)
            #expect(image.size == NSSize(width: 16, height: 16), "the 1x file sets the size")
            #expect(image.representations.count == 2, "the @2x file is the sharper one")
            #expect(item.popover.behavior == .transient)
        }

        @Test func anItemWithoutItsImageShowsItsTitle() throws {
            let app = try app(MissingImage())
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            #expect(try hidden(item).image == nil)
            #expect(try hidden(item).title == "Tray")
        }

        @Test func aClickOpensThePopoverWithThePageAndItFollowsTheContentsSize() async throws {
            let app = try app(TrayOnly(model: TrayModel()))
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            let surface = try hidden(item)
            #expect(!item.isOpen)
            surface.click()
            #expect(item.isOpen)
            #expect(surface.presentations == 1)
            try await waitUntil("the page") { await pageText(item).contains("tray page") }
            try await waitUntil("the content's size") { item.measuredSize != nil }
            // Let any further report of the size arrive before reading it.
            try await Task.sleep(for: .milliseconds(200))
            let size = try #require(item.measuredSize)
            #expect(size.width == 240, "the width the content gave itself")
            #expect(size.height > 0)
            #expect(item.popover.contentSize.width == 240)
            #expect(abs(item.popover.contentSize.height - size.height.rounded(.up)) < 0.01)
            #expect(item.popover.contentSize.height != MenuBarExtraItem.initialSize.height)
            surface.click()
            #expect(!item.isOpen, "a second click closes it")
        }

        @Test func isInsertedRemovesTheItemAndAddsItAgain() async throws {
            let model = TrayModel()
            let app = try app(WindowAndTray(model: model))
            // With no window open, removing the item leaves nothing, and the app quits.
            app.terminate = {}
            app.syncMenuBarExtras()
            let first = try #require(app.menuBarItems[0])
            model.isInserted = false
            try await waitUntil("the item's removal") { app.menuBarItems.isEmpty }
            #expect(try hidden(first).isRemoved)
            model.isInserted = true
            try await waitUntil("the item again") { app.menuBarItems[0] != nil }
            let second = try #require(app.menuBarItems[0])
            #expect(second !== first)
            #expect(try !hidden(second).isRemoved)
        }

        @Test func anAppWithOnlyAnItemKeepsRunningWithoutWindowsAndHasNoDockIcon() throws {
            let app = try app(TrayOnly(model: TrayModel()))
            #expect(app.activationPolicy == .accessory)
            #expect(app.openInitialWindow() == nil, "there is no window to open")
            app.syncMenuBarExtras()
            #expect(!app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
        }

        @Test func anAppWithWindowsIsOrdinaryAndStaysWhileAnItemIsInserted() throws {
            let model = TrayModel()
            let app = try app(WindowAndTray(model: model))
            #expect(app.activationPolicy == .regular)
            let window = try #require(app.openInitialWindow())
            app.syncMenuBarExtras()
            window.close()
            #expect(app.windows.isEmpty)
            #expect(
                !app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared),
                "an item is still inserted")
        }

        @Test func anAppWithoutAnItemStillQuitsWhenItsLastWindowCloses() throws {
            let app = try app(WindowOnly())
            #expect(app.activationPolicy == .regular)
            let window = try #require(app.openInitialWindow())
            app.syncMenuBarExtras()
            window.close()
            #expect(app.delegate.applicationShouldTerminateAfterLastWindowClosed(.shared))
        }

        @Test func anAppWhoseLastItemIsRemovedWithNoWindowsQuits() async throws {
            let model = TrayModel()
            let app = try app(TrayOnly(model: model))
            let journal = Journal()
            app.terminate = { journal.entries.append("terminate") }
            app.syncMenuBarExtras()
            model.isInserted = false
            try await waitUntil("the quit") { !journal.entries.isEmpty }
            #expect(journal.entries == ["terminate"])
        }

        @Test func anItemsPageQuitsTheAppTheWayCommandQDoes() async throws {
            let app = try app(TrayOnly(model: TrayModel()))
            let journal = Journal()
            app.replyToTerminate = { journal.entries.append("reply \($0)") }
            // AppKit's terminate asks the delegate; the seam stands in for it.
            app.terminate = {
                journal.entries.append("terminate")
                _ = app.delegate.applicationShouldTerminate(.shared)
            }
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            try await waitUntil("the page") { await pageText(item).contains("Quit now") }
            try await clickInPopover(item, "Quit now")
            try await waitUntil("the reply") { journal.entries.contains("reply true") }
            #expect(journal.entries == ["terminate", "reply true"])
            #expect(app.quitCoordinator.hasFinished)
        }

        /// Opens the item's popover and waits for its page.
        private func openedPanelItem() async throws -> (DesktopApplication, MenuBarExtraItem) {
            let app = try app(PanelTray())
            app.syncMenuBarExtras()
            let item = try #require(app.menuBarItems[0])
            try hidden(item).click()
            try await waitUntil("the page") { await pageText(item).contains("Choose") }
            return (app, item)
        }

        @Test func aPopoversPageGetsThePathsTheOpenPanelReturns() async throws {
            let (_, item) = try await openedPanelItem()
            var seen: [String] = []
            item.panels = PanelPresenter(
                open: { types, multiple in
                    seen.append("open \(types) \(multiple)")
                    return ["/tmp/a.json", "/tmp/b.json"]
                },
                save: { _, _ in nil })
            try await clickInPopover(item, "Choose")
            try await waitUntil("the paths") {
                await pageText(item).contains("opened /tmp/a.json,/tmp/b.json")
            }
            #expect(seen == ["open [\"json\"] true"])
        }

        @Test func aPopoversPageGetsThePathTheSavePanelReturns() async throws {
            let (_, item) = try await openedPanelItem()
            var seen: [String] = []
            item.panels = PanelPresenter(
                open: { _, _ in [] },
                save: { name, types in
                    seen.append("save \(name) \(types)")
                    return "/tmp/notes.json"
                })
            try await clickInPopover(item, "Save as")
            try await waitUntil("the path") {
                await pageText(item).contains("saved /tmp/notes.json")
            }
            #expect(seen == ["save notes.json [\"json\"]"])
        }

        @Test func aCancelledPanelGivesThePageNothing() async throws {
            let (_, item) = try await openedPanelItem()
            item.panels = PanelPresenter(open: { _, _ in [] }, save: { _, _ in nil })
            try await clickInPopover(item, "Choose")
            try await waitUntil("the result") { await pageText(item).contains("opened") }
            try await clickInPopover(item, "Save as")
            try await waitUntil("the result") { await pageText(item).contains("saved none") }
        }

        @Test func thePopoverStaysOpenUnderAPanelAndIsTransientAgainAfterIt() async throws {
            let (_, item) = try await openedPanelItem()
            let surface = try hidden(item)
            #expect(item.popover.behavior == .transient)
            let shown = surface.presentations
            var during: (NSPopover.Behavior, Bool)?
            item.panels = PanelPresenter(
                open: { _, _ in
                    during = (item.popover.behavior, item.isOpen)
                    return ["/tmp/a.json"]
                },
                save: { _, _ in nil })
            try await clickInPopover(item, "Choose")
            try await waitUntil("the paths") { await pageText(item).contains("opened") }
            #expect(during?.0 == .applicationDefined)
            #expect(during?.1 == true)
            #expect(item.popover.behavior == .transient)
            #expect(item.isOpen, "the popover stays open after the panel closes")
            // The hidden item never shows the popover, so the panel's end shows it again.
            #expect(surface.presentations == shown + 1)
        }

        @Test func aWindowsPageCanQuitToo() async throws {
            let app = try app(WindowOnly())
            let journal = Journal()
            app.replyToTerminate = { journal.entries.append("reply \($0)") }
            app.terminate = {
                journal.entries.append("terminate")
                _ = app.delegate.applicationShouldTerminate(.shared)
            }
            let window = try #require(app.openInitialWindow())
            try await waitUntil("the button") {
                try await window.host.webView.callAsyncJavaScriptBounded(
                    "return document.getElementById('app')?.innerText.includes('Quit from window');",
                    arguments: [:], in: nil, contentWorld: .page) as? Bool == true
            }
            _ = try await window.host.webView.callAsyncJavaScriptBounded(
                "[...document.querySelectorAll('button')][0].click();", arguments: [:], in: nil,
                contentWorld: .page)
            try await waitUntil("the reply") { journal.entries.contains("reply true") }
            #expect(journal.entries == ["terminate", "reply true"])
        }

        @Test func commandQAsksForTheSameQuitAndAQuitUnderwayIsNotStartedAgain() async throws {
            let app = try app(WindowOnly())
            let journal = Journal()
            app.replyToTerminate = { journal.entries.append("reply \($0)") }
            #expect(app.delegate.applicationShouldTerminate(.shared) == .terminateLater)
            #expect(app.quitCoordinator.isQuitting)
            #expect(app.delegate.applicationShouldTerminate(.shared) == .terminateLater)
            try await waitUntil("the reply") { journal.entries.contains("reply true") }
            try await Task.sleep(for: .milliseconds(100))
            #expect(journal.entries == ["reply true"], "answered once")
        }
    }
#endif
