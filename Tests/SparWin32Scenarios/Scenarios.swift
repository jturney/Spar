#if os(Windows)
    import CWebView2
    import Crypto
    import Foundation
    import SparApp
    import SparBundleSigning
    import Observation
    import SparCore
    import SparForms
    import SparHostWin32
    import SparNative
    import SparRuntime

    #if canImport(FoundationNetworking)
        import FoundationNetworking
    #endif

    /// What a scenario checks, and how many checks failed.
    @MainActor
    final class Check {
        private(set) var failures = 0

        /// Records a failure, with where it happened, unless `condition` holds.
        func expect(
            _ condition: Bool, _ message: @autoclosure () -> String, line: Int = #line
        ) {
            if !condition {
                failures += 1
                print("[scenario] line \(line): \(message())")
                fflush(stdout)
            }
        }

        /// Waits up to `seconds` for `condition`, while the message loop runs, and records a
        /// failure if it never holds. Returns whether it held.
        @discardableResult
        func waitFor(
            _ what: String, seconds: Double = 30, line: Int = #line,
            until condition: () async -> Bool
        ) async -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if await condition() {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            expect(false, "timed out waiting for \(what)", line: line)
            return false
        }
    }

    /// Runs a script in the page and returns its result as text.
    @MainActor
    func evaluate(_ page: Win32Page, _ script: String) async -> String? {
        await withCheckedContinuation { done in
            page.evaluate(script) { done.resume(returning: $0) }
        }
    }

    /// Clicks the button titled `title`.
    @MainActor
    func click(_ page: Win32Page, _ title: String) async {
        _ = await evaluate(
            page,
            "[...document.querySelectorAll('button, a')].find((b) => b.innerText.trim() === '\(title)').click(); 'ok'"
        )
    }

    @MainActor
    enum Scenarios {
        static let all: [String: @MainActor (Check) async -> Void] = [
            "page-renders-and-answers-clicks": pageRendersAndAnswersClicks,
            "page-navigates-nowhere-else": pageNavigatesNowhereElse,
            "form-takes-typing-toggles-lists-sheets-and-plugin-fields": formTakesInput,
            "icons-draw-from-the-sprite-in-the-page": iconsDraw,
            "data-images-draw-under-the-page-security-policy": dataImagesDraw,
            "context-menus-are-the-pages-to-decide": contextMenusArePagesToDecide,
            "a-toolbar-sits-below-the-safe-area-and-its-buttons-reach-swift":
                toolbarSitsBelowTheSafeArea,
            "a-drag-moves-an-item-between-lists": dragMovesAnItemBetweenLists,
        ].merging(more) { first, _ in first }.merging(tray) { first, _ in first }
            .merging(settings) { first, _ in first }
            .merging(remoteGroup) { first, _ in first }

        static let userDataFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-win32-scenarios", isDirectory: true)

        /// Opens a window showing `root`, waits for its first render, and returns it.
        private static func open(
            _ root: any View, plugins: [any FrameworkPlugin.Type] = [], showing text: String,
            _ check: Check
        ) async -> Win32AppWindow? {
            let window = Win32AppWindow(
                title: "Test", plugins: plugins, userData: userDataFolder, root: root)
            // The first web view also makes the browser profile, which takes a while cold.
            await check.waitFor("the web view", seconds: 90) { window.page.isReady != nil }
            guard window.page.isReady == true else {
                check.expect(false, "WebView2 couldn't make the web view")
                return nil
            }
            let rendered = await check.waitFor("the first render") {
                await evaluate(window.page, "document.body.innerText")?.contains(text) == true
            }
            return rendered ? window : nil
        }

        private static func noReports(_ page: Win32Page, _ check: Check, line: Int = #line) {
            let reports = page.server.reports.filter { $0.level != .debug }
            check.expect(reports.isEmpty, "reports: \(reports)", line: line)
        }

        static func pageRendersAndAnswersClicks(_ check: Check) async {
            guard let window = await open(Counter(), showing: "Count: 0", check) else { return }
            defer { window.close() }
            await click(window.page, "Increment")
            await check.waitFor("the click's update") {
                await evaluate(window.page, "document.body.innerText")?.contains("Count: 1") == true
            }
            noReports(window.page, check)
        }

        static func pageNavigatesNowhereElse(_ check: Check) async {
            guard let window = await open(Counter(), showing: "Count: 0", check) else { return }
            defer { window.close() }
            let page = window.page
            _ = await evaluate(page, "location.href = 'https://example.com/'; 'ok'")
            await check.waitFor("the refusal") {
                page.server.blockedNavigations.map(\.absoluteString) == ["https://example.com/"]
            }
            // A link that would open a new window is refused too.
            _ = await evaluate(page, "window.open('https://example.org/'); 'ok'")
            await check.waitFor("the new window's refusal") {
                page.server.blockedNavigations.map(\.absoluteString).contains(
                    "https://example.org/")
            }
            let location = await evaluate(page, "location.href")
            check.expect(location == "app://spar/index.html", "the page is at \(location ?? "nil")")
        }

        static func iconsDraw(_ check: Check) async {
            guard
                let window = await open(
                    HStack {
                        Label("Settings", icon: .gear)
                        Icon(.warning, label: "Warning")
                    }, showing: "Settings", check)
            else { return }
            defer { window.close() }
            // The sprite is in the page, outside the root, and the icon's `use` finds its symbol.
            let drawn = await evaluate(
                window.page,
                """
                (() => {
                  const sprite = document.getElementById('spar-icon-sprite');
                  const use = document.querySelector('svg.spar-icon use');
                  if (!sprite || !use) { return 'missing'; }
                  const box = use.getBBox();
                  return [
                    sprite.querySelectorAll('symbol').length > 100,
                    !document.querySelector('.spar-root').contains(sprite),
                    box.width > 0 && box.height > 0,
                    document.querySelector('svg[role=img][aria-label=Warning]') !== null,
                  ].join(',');
                })()
                """)
            check.expect(drawn == "true,true,true,true", "the icon drew as \(drawn ?? "nil")")
            noReports(window.page, check)
        }

        static func dataImagesDraw(_ check: Check) async {
            let png =
                "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR42mO4Y2SEFTEMLQkAbRlQAbXtpYcAAAAASUVORK5CYII="
            // An SVG that tries to run script; drawn as an image, it must not.
            let svg =
                #"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" onload="window.__sparSvgRan = true"><script>window.__sparSvgRan = true</script><rect width="16" height="16" fill="blue"/></svg>"#
            guard
                let window = await open(
                    VStack {
                        Text("Pictures")
                        Image(
                            data: Data(base64Encoded: png) ?? Data(), type: .png,
                            label: "Red square")
                        Image(decorative: Data(svg.utf8), type: .svg)
                    }, showing: "Pictures", check)
            else { return }
            defer { window.close() }
            // Both decode and draw: an image the policy blocks is complete with no width.
            var drawn: String?
            await check.waitFor("the images to decode") {
                drawn = await evaluate(
                    window.page,
                    """
                    (() => {
                      const images = [...document.querySelectorAll('img.spar-image')];
                      if (images.length !== 2 || !images.every((image) => image.complete)) {
                        return 'loading';
                      }
                      return [
                        images[0].naturalWidth, images[0].naturalHeight, images[1].naturalWidth,
                        window.__sparSvgRan === undefined, images[0].getAttribute('alt'),
                      ].join(',');
                    })()
                    """)
                return drawn != nil && drawn != "loading"
            }
            check.expect(
                drawn == "8,8,16,true,Red square", "the images drew as \(drawn ?? "nil")")
            noReports(window.page, check)
        }

        /// With WebView2's own menus enabled in a release build, the page keeps them away
        /// everywhere but on editable text, and a context menu area opens its own menu.
        static func contextMenusArePagesToDecide(_ check: Check) async {
            guard let window = await open(ContextMenuArea(), showing: "Area", check) else {
                return
            }
            defer { window.close() }
            // A debug build keeps the web view's menu for Inspect Element; test the release rule.
            _ = await evaluate(
                window.page, "document.documentElement.removeAttribute('data-spar-debug'); 'ok'")
            let script = """
                (() => {
                  const fire = (target) => {
                    const event = new MouseEvent('contextmenu', {
                      bubbles: true, cancelable: true, clientX: 30, clientY: 30 });
                    target.dispatchEvent(event);
                    return event.defaultPrevented;
                  };
                  const texts = [...document.querySelectorAll('.spar-text')];
                  const area = texts.find((t) => t.textContent === 'Area');
                  const plain = texts.find((t) => t.textContent === 'Plain');
                  return [
                    fire(area),
                    fire(plain),
                    fire(document.querySelector('input')),
                  ].join(',');
                })()
                """
            let decided = await evaluate(window.page, script)
            check.expect(decided == "true,true,false", "the page decided \(decided ?? "nil")")
            let shown = await check.waitFor("the context menu") {
                await evaluate(
                    window.page,
                    "document.querySelector('[data-spar-contextmenu] [role=menu]').matches(':popover-open')"
                ) == "true"
            }
            check.expect(shown, "the context menu opened")
            noReports(window.page, check)
        }

        static func toolbarSitsBelowTheSafeArea(_ check: Check) async {
            guard let window = await open(Toolbarred(), showing: "Taps 0", check) else { return }
            defer { window.close() }
            let script = """
                (() => {
                  const bar = document.querySelector('[role=toolbar]');
                  const area = parseFloat(
                    getComputedStyle(document.documentElement).getPropertyValue('--spar-safe-area-top')) || 0;
                  return bar === null ? 'none' : String(bar.getBoundingClientRect().top >= area);
                })()
                """
            let below = await evaluate(window.page, script)
            check.expect(below == "true", "the bar is below the safe area: \(below ?? "nil")")
            _ = await evaluate(
                window.page,
                "[...document.querySelectorAll('[role=toolbar] button')].find((b) => b.textContent.trim() === 'Add').click(); 'ok'"
            )
            await check.waitFor("the click's update") {
                await evaluate(window.page, "document.body.textContent")?.contains("Taps 1") == true
            }
            noReports(window.page, check)
        }

        static func dragMovesAnItemBetweenLists(_ check: Check) async {
            guard let window = await open(TwoLists(), showing: "Item C", check) else { return }
            defer { window.close() }
            let page = window.page
            _ = await evaluate(page, DragScript.drag(item: "Item A", to: "Right"))
            await check.waitFor("the drop") {
                await evaluate(page, DragScript.items(in: "Right")) == "Item C,Item A"
            }
            _ = await evaluate(
                page, DragScript.keyboard(item: "Item C", keys: ["Enter", "ArrowDown", "Enter"]))
            await check.waitFor("the keyboard's drop") {
                await evaluate(page, DragScript.items(in: "Left")) == "Item B,Item C"
            }
            let left = await evaluate(
                page,
                "String(document.querySelectorAll('.spar-drop-targeted, .spar-drag-preview').length)"
            )
            check.expect(left == "0", "the drag left \(left ?? "nil") highlights or previews")
            noReports(page, check)
        }

        static func formTakesInput(_ check: Check) async {
            guard
                let window = await open(
                    Profile(), plugins: [FormsPlugin.self], showing: "Profile", check)
            else { return }
            defer { window.close() }
            let page = window.page
            let text = { await evaluate(page, "document.body.innerText") ?? "" }

            // Typing reaches Swift, and Swift's answer comes back.
            _ = await evaluate(
                page,
                """
                const field = document.querySelector('input[aria-label="Name"], input');
                field.focus();
                field.value = 'Ada';
                field.dispatchEvent(new Event('input', { bubbles: true }));
                'ok'
                """)
            await check.waitFor("the greeting") { await text().contains("Hello, Ada!") }

            _ = await evaluate(page, "document.querySelector('[role=switch]').click(); 'ok'")
            await check.waitFor("the toggle's content") {
                await text().contains("You'll get a summary every month.")
            }

            await click(page, "Add item")
            await click(page, "Add item")
            await check.waitFor("two items") {
                let shown = await text()
                return shown.contains("Item 1") && shown.contains("Item 2")
            }

            // The Forms plugin's renderer loads from app://spar/plugins/ and defines its fields.
            await check.waitFor("the Forms plugin's fields") {
                await evaluate(
                    page, "String(customElements.get('spar-forms-number') !== undefined)")
                    == "true"
            }

            await click(page, "Edit name…")
            await check.waitFor("the sheet") {
                await evaluate(page, "String(document.querySelector('dialog[open]') !== null)")
                    == "true"
            }
            noReports(page, check)
        }
    }

    /// Two lists of items; an item dragged onto the other list moves there.
    private struct TwoLists: View {
        @State private var lists: [String: [String]] = [
            "Left": ["Item A", "Item B"], "Right": ["Item C"],
        ]

        var body: some View {
            HStack(alignment: .top, spacing: 16) {
                ForEach(["Left", "Right"], id: \.self) { name in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(name)
                        ForEach(lists[name] ?? [], id: \.self) { item in
                            Text(item).padding(8).draggable(item)
                        }
                    }
                    .frame(width: 200, height: 200, alignment: .topLeading)
                    .dropDestination(for: String.self) { items, _ in
                        for item in items {
                            for key in lists.keys {
                                lists[key]?.removeAll { $0 == item }
                            }
                            lists[name, default: []].append(item)
                        }
                        return true
                    }
                    .accessibilityLabel(name)
                }
            }
        }
    }

    /// Drags in the page as a user's input would arrive there: a mouse's pointer events, and
    /// key presses on the item. Each script is an expression, so it can run twice in a page.
    private enum DragScript {
        static func quoted(_ text: String) -> String {
            "'" + text.replacingOccurrences(of: "'", with: "\\'") + "'"
        }

        /// Presses `item`, moves past the threshold onto `place`, and releases there.
        static func drag(item: String, to place: String) -> String {
            """
            (() => {
              const item = [...document.querySelectorAll('[data-spar-drag]')]
                .find((each) => each.innerText.trim() === \(quoted(item)));
              const place = document.querySelector('[aria-label=' + JSON.stringify(\(quoted(place))) + ']');
              const from = item.getBoundingClientRect();
              const to = place.getBoundingClientRect();
              const fire = (target, type, x, y) => target.dispatchEvent(new PointerEvent(type, {
                bubbles: true, cancelable: true, composed: true, pointerId: 9, pointerType: 'mouse',
                isPrimary: true, button: type === 'pointermove' ? -1 : 0,
                buttons: type === 'pointerup' ? 0 : 1, clientX: x, clientY: y }));
              fire(item, 'pointerdown', from.x + from.width / 2, from.y + from.height / 2);
              fire(document, 'pointermove', to.x + to.width / 2, to.y + to.height / 2);
              fire(document, 'pointerup', to.x + to.width / 2, to.y + to.height / 2);
              return 'ok';
            })()
            """
        }

        /// Focuses `item` and presses `keys` on it, one after another.
        static func keyboard(item: String, keys: [String]) -> String {
            """
            (() => {
              const item = [...document.querySelectorAll('[data-spar-drag]')]
                .find((each) => each.innerText.trim() === \(quoted(item)));
              item.focus();
              for (const key of [\(keys.map(quoted).joined(separator: ", "))]) {
                item.dispatchEvent(
                  new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, composed: true }));
              }
              return 'ok';
            })()
            """
        }

        /// The items in a list, as the page shows them, joined with commas.
        static func items(in place: String) -> String {
            """
            [...document.querySelector('[aria-label=' + JSON.stringify(\(quoted(place))) + ']')
              .querySelectorAll('[data-spar-drag]')].map((each) => each.innerText.trim()).join(',')
            """
        }
    }

    private struct Counter: View {
        @State private var count = 0

        var body: some View {
            VStack {
                Text("Count: \(count)")
                Button("Increment") { count += 1 }
            }
        }
    }

    /// A split view whose detail column has a toolbar with one button.
    private struct Toolbarred: View {
        @State private var taps = 0

        var body: some View {
            NavigationSplitView {
                Text("Sidebar")
            } detail: {
                Text("Taps \(taps)")
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) { Button("Add") { taps += 1 } }
                    }
            }
        }
    }

    private struct ContextMenuArea: View {
        var body: some View {
            VStack {
                Text("Area").contextMenu {
                    Button("Rename") {}
                }
                Text("Plain")
                TextField("Name", text: .constant(""))
            }
        }
    }

    /// FormDemo's pieces, in a view of the scenarios' own.
    private struct Profile: View {
        @State private var name = ""
        @State private var subscribed = false
        @State private var items: [String] = []
        @State private var editing = false
        @State private var amount: Decimal?

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Profile").font(.title)
                TextField("Name", text: $name)
                Text(name.isEmpty ? "Hello!" : "Hello, \(name)!")
                Toggle("Subscribe to updates", isOn: $subscribed)
                if subscribed {
                    Text("You'll get a summary every month.")
                }
                Button("Add item") { items.append("Item \(items.count + 1)") }
                ForEach(items, id: \.self) { Text($0) }
                CurrencyField("Monthly budget", value: $amount, currency: "USD")
                Button("Edit name…") { editing = true }
            }
            .sheet(isPresented: $editing) {
                Text("Editing \(name)")
            }
        }
    }

    // MARK: Apps, windows and menus

    @MainActor
    @Observable
    final class Mailbox {
        var selected: Int?
        var showsHidden = false
        var sent = 0
    }

    private struct MailCommands: Commands {
        let mailbox: Mailbox

        var body: some Commands {
            CommandMenu("Mail") {
                Button("Send") { mailbox.sent += 1 }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(mailbox.selected == nil)
                Toggle("Show Hidden", isOn: Bindable(mailbox).showsHidden)
            }
        }
    }

    private struct MailScene: Scene {
        let mailbox: Mailbox

        var body: some Scene {
            WindowGroup("Mail", id: "spar-test-mail") { Text("inbox") }
                .commands { MailCommands(mailbox: mailbox) }
        }
    }

    private struct SplitMailScene: Scene {
        let mailbox: Mailbox

        var body: some Scene {
            WindowGroup("Mail", id: "spar-test-split-mail") {
                NavigationSplitView {
                    Text("folders")
                } detail: {
                    Text("messages")
                }
            }
            .commands { MailCommands(mailbox: mailbox) }
        }
    }

    private struct MainView: View {
        @Environment(\.openWindow) private var openWindow

        var body: some View {
            VStack {
                Text("main")
                Button("Open 9") { openWindow(value: 9) }
            }
        }
    }

    private struct RecordView: View {
        let id: Int
        @Environment(\.dismissWindow) private var dismissWindow

        var body: some View {
            VStack {
                Text("record \(id)")
                Button("Close") { dismissWindow() }
            }
        }
    }

    private struct Records: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-main") { MainView() }
            WindowGroup("Record", id: "spar-test-record", for: Int.self) { id in
                RecordView(id: id)
            }
        }
    }

    private enum Place: Hashable, Codable {
        case detail(Int)
    }

    private struct Places: View {
        @State private var path: [Place] = []

        var body: some View {
            NavigationStack(path: $path) {
                VStack {
                    Text("places").navigationTitle("Places")
                    NavigationLink("Open 4", value: Place.detail(4))
                }
            } destination: { place in
                switch place {
                case .detail(let id): Text("detail \(id)").navigationTitle("Detail \(id)")
                }
            }
        }
    }

    private struct PlacesScene: Scene {
        var body: some Scene {
            WindowGroup("Atlas", id: "spar-test-places") { Places() }
        }
    }

    private struct NameField: View {
        @State private var name = ""

        var body: some View {
            VStack {
                TextField("Name", text: $name)
                Text("name: [\(name)]")
            }
        }
    }

    private struct NameScene: Scene {
        var body: some Scene {
            WindowGroup("Name", id: "spar-test-name") { NameField() }
        }
    }

    @MainActor
    extension Scenarios {
        static let more: [String: @MainActor (Check) async -> Void] = [
            "groups-open-windows-and-values-find-their-window": groupsOpenWindows,
            "views-open-and-close-windows-through-their-environment": environmentOpensAndCloses,
            "a-groups-first-window-reopens-where-it-was": reopensWhereItWas,
            "the-title-and-the-go-menu-follow-the-stack": titleAndGoFollowTheStack,
            "menus-follow-windows-conventions-and-the-model": menusFollowTheModel,
            "the-edit-menu-works-in-text-fields": editMenuWorks,
            "dialogs-answer-the-view-that-asked": dialogsAnswerTheViewThatAsked,
            "the-menu-bar-covers-nothing": menuBarCoversNothing,
            "an-extension-renders-and-tells-the-app": extensionRendersAndTellsTheApp,
            "a-remote-app-shows-the-servers-page": remoteAppShowsTheServersPage,
            "a-remote-app-opens-the-windows-its-page-asks-for": remoteAppOpensWindows,
            "the-desktop-cookie-goes-with-the-page-and-its-websocket": desktopCookieGoesWithThePage,
            "a-closure-app-starts-fails-tries-again-and-restarts": closureAppStartsAndRestarts,
            "a-page-a-newer-load-replaces-is-not-a-failure": aReplacedPageIsNotAFailure,
            "closing-the-last-window-runs-the-quit-handler": lastWindowRunsTheQuitHandler,
            "the-session-ending-runs-the-quit-handler-within-the-cap": sessionEndRunsTheQuitHandler,
            "a-second-launch-starts-no-second-server": secondLaunchStartsNoSecondServer,
        ]

        private static let placementsFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-scenario-windows-\(UUID().uuidString).json")

        fileprivate static func makeApp(_ scene: any Scene) -> Win32DesktopApplication {
            let app = Win32DesktopApplication(
                name: "Test", placements: WindowPlacements(file: placementsFile),
                userData: userDataFolder, scene: scene)
            // The last window closing starts the quit, which must not end the scenario's loop.
            app.quitCoordinator.quit = {}
            return app
        }

        fileprivate static func waitToShow(
            _ window: Win32DesktopWindow, _ text: String, _ check: Check, line: Int = #line
        ) async {
            var shown = ""
            let found = await check.waitFor("the page to show \(text)", line: line) {
                shown = await evaluate(window.window.page, "document.body.innerText") ?? ""
                return shown.contains(text)
            }
            if !found {
                print("[scenario] the page shows: \(shown)")
            }
        }

        fileprivate static func closeAll(_ app: Win32DesktopApplication, _ check: Check) async {
            for window in app.windows {
                window.window.close()
            }
            await check.waitFor("every window to close") { app.windows.isEmpty }
        }

        static func groupsOpenWindows(_ check: Check) async {
            let app = makeApp(Records())
            guard let main = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            check.expect(main.window.title == "Main", "the title is \(main.window.title)")
            await waitToShow(main, "main", check)
            guard let five = app.open(id: nil, value: 5) else { return check.expect(false, "no 5") }
            check.expect(five.window.title == "Record", "the title is \(five.window.title)")
            await waitToShow(five, "record 5", check)
            check.expect(
                app.open(id: nil, value: 5) === five, "the same value finds the same window")
            check.expect(app.windows.count == 2, "\(app.windows.count) windows")
            five.close()
            await check.waitFor("the record's window to close") { app.windows.count == 1 }
            check.expect(app.windows.first === main, "the main window stays")
            await closeAll(app, check)
        }

        static func environmentOpensAndCloses(_ check: Check) async {
            let app = makeApp(Records())
            guard let main = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(main, "Open 9", check)
            await click(main.window.page, "Open 9")
            await check.waitFor("the record's window") { app.windows.count == 2 }
            guard let nine = app.windows.first(where: { $0.value == AnyHashable(9) }) else {
                return check.expect(false, "no window for 9")
            }
            await waitToShow(nine, "record 9", check)
            await click(nine.window.page, "Close")
            await check.waitFor("the record's window to close") { app.windows.count == 1 }
            check.expect(
                app.windows.map(\.groupID) == ["spar-test-main"], "\(app.windows.map(\.groupID))")
            await closeAll(app, check)
        }

        static func reopensWhereItWas(_ check: Check) async {
            defer { try? FileManager.default.removeItem(at: placementsFile) }
            // A group's first window opens at its default size, before anything is saved.
            let sizedApp = makeApp(SizedScene())
            guard let sized = sizedApp.openInitialWindow() else {
                return check.expect(false, "no sized window")
            }
            // The process was aware of each monitor's DPI before its first window, so sizes are
            // pixels, and a size in points opens at the display's scale.
            check.expect(spar_win_is_dpi_aware() != 0, "the process isn't DPI-aware")
            let scale = spar_win_scale()
            let expected = SavedWindowPlacement(Size(width: 800, height: 600), scale: scale)
            check.expect(
                (sized.window.placement.width, sized.window.placement.height)
                    == (expected.width, expected.height),
                "the sized window opened at \(sized.window.placement), at scale \(scale)")
            await closeAll(sizedApp, check)
            try? FileManager.default.removeItem(at: placementsFile)

            let first = makeApp(Records())
            guard let window = first.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            let standard = SavedWindowPlacement(SceneContents.standardWindowSize, scale: scale)
            check.expect(
                (window.window.placement.width, window.window.placement.height)
                    == (standard.width, standard.height),
                "the window opened at \(window.window.placement), not the standard size")
            let placed = SavedWindowPlacement(x: 120, y: 140, width: 700, height: 500)
            window.window.placement = placed
            check.expect(window.window.placement == placed, "placed at \(window.window.placement)")
            guard let five = first.open(id: nil, value: 5) else {
                return check.expect(false, "no 5")
            }
            five.window.placement = SavedWindowPlacement(x: 300, y: 320, width: 400, height: 300)
            five.close()
            window.close()
            await check.waitFor("the windows to close") { first.windows.isEmpty }
            let saved = WindowPlacements(file: placementsFile)
            check.expect(
                saved["spar-test-main"] == placed,
                "saved \(String(describing: saved["spar-test-main"]))")
            check.expect(
                saved["spar-test-record"]
                    == SavedWindowPlacement(x: 300, y: 320, width: 400, height: 300),
                "a value group's first window saves its placement too")

            let second = makeApp(Records())
            guard let reopened = second.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            check.expect(
                reopened.window.placement == placed, "reopened at \(reopened.window.placement)")
            guard let other = second.open(id: "spar-test-main", value: nil) else {
                return check.expect(false, "no second main window")
            }
            check.expect(other.window.placement != placed, "only the first window restores")
            await closeAll(second, check)
        }

        static func titleAndGoFollowTheStack(_ check: Check) async {
            let app = makeApp(PlacesScene())
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await check.waitFor("the root's title") { window.window.title == "Places" }
            // The title comes from the view graph, which can be ready before the page shows the
            // link; clicking before then would find nothing.
            await waitToShow(window, "Open 4", check)
            await click(window.window.page, "Open 4")
            await check.waitFor("the pushed screen's title") { window.window.title == "Detail 4" }
            await check.waitFor("Back in the Go menu") {
                await item(window, "Back")?.contains("disabled") == false
            }
            await choose(window, "Go", "Back")
            await check.waitFor("Back to show the root") { window.window.title == "Places" }
            await closeAll(app, check)
        }

        /// The titles of the menus in a window's menu bar.
        private static func menus(_ window: Win32DesktopWindow) async -> [String] {
            let json =
                await evaluate(
                    window.window.page,
                    "JSON.stringify([...document.querySelectorAll('[role=menubar] > button[aria-haspopup=menu]')].map((b) => b.textContent))"
                ) ?? "[]"
            return (try? JSONDecoder().decode([String].self, from: Data(json.utf8))) ?? []
        }

        /// A menu item's state, as text: its shortcut, and "disabled" or "checked" when it is.
        private static func item(_ window: Win32DesktopWindow, _ title: String) async -> String? {
            await evaluate(
                window.window.page,
                """
                (() => {
                  const item = [...document.querySelectorAll('[role=menuitem], [role=menuitemcheckbox]')]
                    .find((i) => i.querySelector('.spar-text')?.textContent === \(quoted(title)));
                  if (!item) return null;
                  return [
                    item.querySelector('.spar-menu-shortcut')?.textContent ?? 'no shortcut',
                    item.getAttribute('aria-disabled') === 'true' ? 'disabled' : 'available',
                    item.getAttribute('aria-checked') === 'true' ? 'checked' : '',
                  ].join(' ').trim();
                })()
                """)
        }

        /// Chooses a command from a window's menu bar, as a user does: the menu's title, then the
        /// item. The renderer closes the menu and puts the focus back before Swift hears it.
        private static func choose(_ window: Win32DesktopWindow, _ menu: String, _ title: String)
            async
        {
            _ = await evaluate(
                window.window.page,
                """
                [...document.querySelectorAll('[role=menubar] > button[aria-haspopup=menu]')]
                  .find((b) => b.textContent === \(quoted(menu))).click();
                [...document.querySelectorAll('[role=menuitem], [role=menuitemcheckbox]')]
                  .find((i) => i.querySelector('.spar-text')?.textContent === \(quoted(title))).click();
                'ok'
                """)
        }

        private static func quoted(_ text: String) -> String {
            (try? String(data: JSONEncoder().encode(text), encoding: .utf8)) ?? "\"\""
        }

        /// Presses a key in the page as the keyboard would, through the browser's input.
        private static func press(
            _ window: Win32DesktopWindow, key: String, code: String, virtualKey: Int,
            control: Bool = false, shift: Bool = false
        ) async {
            // DevTools' modifier bits: Alt 1, Control 2, Meta 4, Shift 8.
            let modifiers = (control ? 2 : 0) | (shift ? 8 : 0)
            for type in ["rawKeyDown", "keyUp"] {
                _ = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                    window.window.page.devTools(
                        "Input.dispatchKeyEvent",
                        #"{"type":"\#(type)","modifiers":\#(modifiers),"key":"\#(key)","code":"\#(code)","windowsVirtualKeyCode":\#(virtualKey)}"#
                    ) { done.resume(returning: $0) }
                }
            }
        }

        static func menuBarCoversNothing(_ check: Check) async {
            let app = makeApp(SplitMailScene(mailbox: Mailbox()))
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(window, "folders", check)
            // A split view's columns clear the top of the page themselves; with the bar shown,
            // its height is the top they clear.
            let tops =
                await evaluate(
                    window.window.page,
                    """
                    (() => {
                      const bar = document.querySelector('[role=menubar]').getBoundingClientRect().bottom;
                      const top = (text) => [...document.querySelectorAll('.spar-text')]
                        .find((t) => t.textContent === text).getBoundingClientRect().top;
                      return [bar, top('folders'), top('messages')].map(Math.round).join(' ');
                    })()
                    """) ?? ""
            let numbers = tops.split(separator: " ").compactMap { Double($0) }
            check.expect(
                numbers.count == 3 && numbers[1] >= numbers[0] && numbers[2] >= numbers[0],
                "the bar's bottom, then the columns' first text: \(tops)")
            await closeAll(app, check)
        }

        static func menusFollowTheModel(_ check: Check) async {
            let mailbox = Mailbox()
            let app = makeApp(MailScene(mailbox: mailbox))
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(window, "inbox", check)
            // A debug build adds the Debug menu, with the layout overlay and the graph inspector.
            #if DEBUG
                let expected = ["File", "Edit", "Mail", "Debug", "Help"]
            #else
                let expected = ["File", "Edit", "Mail", "Help"]
            #endif
            let shown = await menus(window)
            check.expect(shown == expected, "menus: \(shown)")
            let exit = await item(window, "Exit")
            check.expect(exit == "no shortcut available", "Exit: \(exit ?? "missing")")
            let copy = await item(window, "Copy")
            check.expect(copy == "Ctrl+C available", "Copy: \(copy ?? "missing")")
            check.expect(await item(window, "About Test") != nil, "About is in Help")
            let send = await item(window, "Send")
            check.expect(send == "Ctrl+Shift+D disabled", "Send: \(send ?? "missing")")

            // Alt and F10 reach the bar, and Alt and a menu's letter opens it.
            let keys = await evaluate(
                window.window.page,
                "[document.querySelector('[role=menubar]').getAttribute('aria-keyshortcuts'), ...[...document.querySelectorAll('[role=menubar] > button')].map((b) => b.getAttribute('aria-keyshortcuts'))].join(' | ')"
            )
            check.expect(
                keys?.hasPrefix("F10 Alt | Alt+F | Alt+E | Alt+M") == true, "keys: \(keys ?? "")")

            mailbox.selected = 3
            await check.waitFor("Send to be available") {
                await item(window, "Send") == "Ctrl+Shift+D available"
            }
            await choose(window, "Mail", "Send")
            await check.waitFor("choosing Send to send") { mailbox.sent == 1 }

            // The shortcut, pressed as the keyboard does; the page keeps Ctrl+C for itself.
            await press(
                window, key: "D", code: "KeyD", virtualKey: 0x44, control: true, shift: true)
            await check.waitFor("the shortcut to send") { mailbox.sent == 2 }
            let listed =
                await evaluate(
                    window.window.page,
                    "document.getElementById('app')?.getAttribute('data-spar-shortcuts') ?? document.querySelector('.spar-root')?.getAttribute('data-spar-shortcuts') ?? ''"
                ) ?? ""
            check.expect(
                !listed.split(separator: " ").contains("ctrl+c"),
                "Ctrl+C isn't the app's: \(listed)")

            await choose(window, "Mail", "Show Hidden")
            await check.waitFor("the toggle to flip the model") { mailbox.showsHidden }
            await check.waitFor("the checkmark") {
                await item(window, "Show Hidden") == "no shortcut available checked"
            }
            await closeAll(app, check)
        }

        static func editMenuWorks(_ check: Check) async {
            let app = makeApp(NameScene())
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(window, "name: []", check)
            let page = window.window.page
            let field = "document.querySelector('input')"
            _ = await evaluate(
                page,
                """
                const field = \(field);
                field.focus();
                field.value = 'Ada';
                field.dispatchEvent(new Event('input', { bubbles: true }));
                'ok'
                """)
            await waitToShow(window, "name: [Ada]", check)
            let value = { await evaluate(page, "\(field).value") }
            // Chosen from the page's Edit menu: the focus goes back to the field first.
            let choose = { (title: String) in await Self.choose(window, "Edit", title) }

            await choose("Select All")
            await check.waitFor("Select All") {
                await evaluate(page, "String(\(field).selectionEnd - \(field).selectionStart)")
                    == "3"
            }
            await choose("Cut")
            await check.waitFor("Cut to empty the field") { await value() == "" }
            await waitToShow(window, "name: []", check)
            await choose("Paste")
            await check.waitFor("Paste to put the name back") { await value() == "Ada" }
            await waitToShow(window, "name: [Ada]", check)
            await choose("Undo")
            await check.waitFor("Undo to take the paste back") { await value() == "" }
            await waitToShow(window, "name: []", check)
            await choose("Redo")
            await check.waitFor("Redo to paste again") { await value() == "Ada" }
            await waitToShow(window, "name: [Ada]", check)
            await closeAll(app, check)
        }
    }

    private struct Files: View {
        @Environment(\.openPanel) private var openPanel
        @Environment(\.savePanel) private var savePanel
        @Environment(\.openFiles) private var openFiles
        @Environment(\.saveFile) private var saveFile
        @State private var chosen = "nothing"

        var body: some View {
            VStack {
                Text("chosen: \(chosen)")
                Button("Open") {
                    Task {
                        let paths = await openPanel(types: ["json"])
                        chosen = paths.isEmpty ? "none" : paths.joined(separator: ";")
                    }
                }
                Button("Save") {
                    Task {
                        chosen =
                            await savePanel(suggestedName: "Budget.json", types: ["json"])
                            ?? "cancelled"
                    }
                }
                // The files themselves, read and written a chunk at a time.
                Button("Read") {
                    Task {
                        guard let file = await openFiles(types: ["json"]).first else {
                            chosen = "none"
                            return
                        }
                        let data = (try? await file.data(upTo: 1 << 20)) ?? []
                        chosen = "read \(file.name): \(String(decoding: data, as: UTF8.self))"
                    }
                }
                Button("Write") {
                    Task {
                        guard
                            let destination = await saveFile(
                                suggestedName: "Budget.json", types: ["json"])
                        else {
                            chosen = "cancelled"
                            return
                        }
                        do {
                            try await destination.write(Array(#"{"a":"#.utf8))
                            try await destination.write(Array("1}".utf8))
                            try await destination.finish()
                            chosen = "wrote \(destination.name)"
                        } catch {
                            chosen = "failed"
                        }
                    }
                }
            }
        }
    }

    private struct FilesScene: Scene {
        var body: some Scene {
            WindowGroup("Files", id: "spar-test-files") { Files() }
        }
    }

    @MainActor
    extension Scenarios {
        static func dialogsAnswerTheViewThatAsked(_ check: Check) async {
            let folderName = "spar-dialogs-\(UUID().uuidString)"
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent(folderName, isDirectory: true)
            // A path as a user types it on Windows: Foundation's URL.path has forward slashes,
            // which the dialog doesn't take as a file's path.
            let typed = { (url: URL) in url.path.replacingOccurrences(of: "/", with: "\\") }
            // What the dialog answers with is its own form of the path, with backslashes and
            // perhaps long folder names; the folder's unique name and the file's name are ours.
            let names = { (file: String) in "\\\(folderName)\\\(file)" }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let budget = folder.appendingPathComponent("budget.json")
            try? Data("{}".utf8).write(to: budget)

            let app = makeApp(FilesScene())
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(window, "chosen: nothing", check)

            // Open: the user types the file's path and presses Open.
            spar_test_answer_file_dialog(typed(budget))
            await click(window.window.page, "Open")
            await waitToShow(window, names("budget.json"), check)

            // Cancelling answers with nothing.
            spar_test_answer_file_dialog(nil)
            await click(window.window.page, "Open")
            await waitToShow(window, "chosen: none", check)

            // Save: the user types where, and presses Save.
            let march = folder.appendingPathComponent("March.json")
            spar_test_answer_file_dialog(typed(march))
            await click(window.window.page, "Save")
            await waitToShow(window, names("March.json"), check)

            // The files themselves: the chosen file's contents, and a file written in pieces.
            spar_test_answer_file_dialog(typed(budget))
            await click(window.window.page, "Read")
            await waitToShow(window, "chosen: read budget.json: {}", check)
            let april = folder.appendingPathComponent("April.json")
            spar_test_answer_file_dialog(typed(april))
            await click(window.window.page, "Write")
            await waitToShow(window, "chosen: wrote April.json", check)
            check.expect(
                (try? Data(contentsOf: april)) == Data(#"{"a":1}"#.utf8),
                "April.json holds \(String(describing: try? Data(contentsOf: april)))")
            await closeAll(app, check)
        }
    }

    private struct StampInput: Codable {
        var city: String
    }

    private enum StampEvent: Codable {
        case stamped(city: String)
    }

    /// An app with a Stamps card, which shows what it reports.
    private struct Passport: View {
        @State private var status = "none"
        @State private var last = "none"

        var body: some View {
            VStack {
                Text("status: \(status)")
                Text("last stamp: \(last)")
                ExtensionView(
                    "stamps/card", input: StampInput(city: "Kyoto"),
                    onStatus: { (value: ExtensionStatus) in
                        switch value {
                        case .loading: status = "loading"
                        case .ready: status = "ready"
                        case .failed(let reason): status = "failed: \(reason)"
                        }
                    },
                    onEvent: { (event: StampEvent) in
                        if case .stamped(let city) = event {
                            last = city
                        }
                    }
                )
                .frame(height: 120)
            }
        }
    }

    private struct PassportScene: Scene {
        var body: some Scene {
            WindowGroup("Passport", id: "spar-test-passport") { Passport() }
        }
    }

    private struct SizedScene: Scene {
        var body: some Scene {
            // Small enough for a CI machine's screen, which Windows shrinks a larger window to.
            WindowGroup("Sized", id: "spar-test-sized") { Text("sized") }
                .defaultSize(width: 800, height: 600)
        }
    }

    /// A remote window group on a server at a fixed address, and nothing else.
    private struct FixedRemote: Scene {
        let server: URL

        var body: some Scene {
            RemoteWindowGroup(server: server)
        }
    }

    @MainActor
    extension Scenarios {
        /// An app the way the host runs it, with a profile of its own, whose quit ends only
        /// itself, not the scenario's loop.
        fileprivate static func remoteApp(
            _ scene: any Scene, name: String = "Fixture"
        ) -> Win32DesktopApplication {
            let app = Win32DesktopApplication(
                name: name, placements: WindowPlacements(file: nil),
                userData: FileManager.default.temporaryDirectory.appendingPathComponent(
                    "spar-remote-profile-\(UUID().uuidString)", isDirectory: true),
                scene: scene)
            app.quitCoordinator.quit = {}
            return app
        }

        /// A desktop app whose page comes from a server: here a static page that Python's
        /// `http.server` serves, since SparServer doesn't run on Windows. It says when the server
        /// can't be reached, until it can; tells the server it's a desktop app; takes the page's
        /// title; and opens other links outside.
        static func remoteAppShowsTheServersPage(_ check: Check) async {
            guard
                // Windows names it `Path`, in any case.
                let python =
                    (ProcessInfo.processInfo.environment.first {
                        $0.key.caseInsensitiveCompare("PATH") == .orderedSame
                    }?.value ?? "")
                    .split(separator: ";").map({
                        URL(fileURLWithPath: String($0)).appendingPathComponent("python.exe")
                    })
                    .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
            else {
                return check.expect(false, "Python isn't on PATH to serve the page")
            }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-remote-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try Data(
                    """
                    <!doctype html><html><head><meta charset="utf-8"><title>Remote test</title></head>
                    <body><p>Hello from the server</p></body></html>
                    """.utf8
                ).write(to: folder.appendingPathComponent("index.html"))
            } catch {
                return check.expect(false, "couldn't write the page: \(error)")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let address = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let app = remoteApp(FixedRemote(server: address))
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            var opened: [URL] = []
            remote.openURL.launch = {
                opened.append($0)
                return true
            }
            let text = { () async -> String in
                await withCheckedContinuation { done in
                    remote.evaluate("document.body ? document.body.innerText : ''") {
                        done.resume(returning: $0 ?? "")
                    }
                }
            }
            let run = { (script: String) async -> String? in
                await withCheckedContinuation { done in
                    remote.evaluate(script) { done.resume(returning: $0) }
                }
            }
            // Nothing answers yet.
            _ = app.openInitialWindow()
            await check.waitFor("the unreachable page") {
                await text().contains("Can't reach Fixture")
            }

            let server = Process()
            server.executableURL = python
            server.arguments = [
                "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", folder.path,
            ]
            do {
                try server.run()
            } catch {
                return check.expect(false, "the page's server didn't start: \(error)")
            }
            defer { server.terminate() }
            // Try Again, as a person would, until the server has started and answers.
            await check.waitFor("the server's page") {
                let shown = await text()
                if shown.contains("Can't reach") {
                    _ = await run("document.querySelector('a.spar-button').click(); 'ok'")
                    try? await Task.sleep(for: .milliseconds(500))
                }
                return shown.contains("Hello from the server")
            }
            let agent = await run("navigator.userAgent") ?? ""
            check.expect(
                agent.contains(RemotePolicy.userAgentToken), "the user agent is \(agent)")
            await check.waitFor("the page's title on the window") {
                remote.windowTitle == "Remote test"
            }

            _ = await run("location.href = 'https://docs.example/help'; 'ok'")
            _ = await run("window.open('https://news.example/'); 'ok'")
            await check.waitFor("the links to open outside") { opened.count == 2 }
            // Each opens on its own; the order they're decided in is WebView2's.
            check.expect(
                opened.map(\.absoluteString).sorted() == [
                    "https://docs.example/help", "https://news.example/",
                ], "opened \(opened)")
            check.expect(
                await text().contains("Hello from the server"), "the window left the server's page")

            // A link that has a target opens outside too, and the window stays on the page.
            opened = []
            _ = await run(
                """
                document.body.insertAdjacentHTML('beforeend',
                  '<a id="link" href="https://docs.example/link" target="_blank" rel="noopener noreferrer">A link</a>');
                document.getElementById('link').click();
                'ok'
                """)
            await check.waitFor("the link to open outside") { opened.count == 1 }
            check.expect(
                opened.map(\.absoluteString) == ["https://docs.example/link"],
                "the link opened \(opened)")
            check.expect(
                await text().contains("Hello from the server"), "the window left the server's page")

            // A page asks the desktop app to open URLs through the bridge, as a session's app does
            // with openURL: what the policy allows reaches the system (here, the seam), and each
            // request is answered.
            opened = []
            _ = await run(
                """
                window.answers = [];
                window.sparDesktop.receive = (message) => window.answers.push(message.urlAnswer);
                for (const [id, url] of [[1, 'https://docs.example/help'], [2, 'file:///C:/Windows/win.ini'], [3, 'slack://open']]) {
                  window.sparDesktop.post(JSON.stringify({ openURL: { id, url } }));
                }
                'ok'
                """)
            await check.waitFor("the three answers") {
                (await run("window.answers.length"))?.contains("3") == true
            }
            let answers = await run(
                "window.answers.map((a) => a.id + ':' + a.opened).sort().join(',')")
            check.expect(
                answers?.contains("1:true,2:false,3:false") == true,
                "the answers were \(answers ?? "none")")
            check.expect(
                opened.map(\.absoluteString) == ["https://docs.example/help"],
                "the page's URLs opened \(opened)")
            remote.close()
        }

        /// A desktop app's bridge, as a server's page sees it: here a static page that Python's
        /// `http.server` serves, which asks for a window as a session would, hears which window
        /// is active, and asks the app to close a window, as Windows' menu bar in the page does.
        static func remoteAppOpensWindows(_ check: Check) async {
            guard
                let python =
                    (ProcessInfo.processInfo.environment.first {
                        $0.key.caseInsensitiveCompare("PATH") == .orderedSame
                    }?.value ?? "")
                    .split(separator: ";").map({
                        URL(fileURLWithPath: String($0)).appendingPathComponent("python.exe")
                    })
                    .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
            else {
                return check.expect(false, "Python isn't on PATH to serve the page")
            }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-remote-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                // The page titles itself by what the bridge says, and keeps the app's last
                // message.
                try Data(
                    """
                    <!doctype html><html><head><meta charset="utf-8"><title>Loading</title></head>
                    <body><p>Bridge test</p><script>
                    const bridge = window.sparDesktop;
                    document.title = !bridge ? "No bridge"
                      : bridge.join ? "Joined " + bridge.join.window
                      : "Bridge " + bridge.platform + (bridge.menus ? " with menus" : "");
                    if (bridge) { bridge.receive = (message) => { window.lastMessage = JSON.stringify(message); }; }
                    </script></body></html>
                    """.utf8
                ).write(to: folder.appendingPathComponent("index.html"))
            } catch {
                return check.expect(false, "couldn't write the page: \(error)")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let address = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let server = Process()
            server.executableURL = python
            server.arguments = [
                "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", folder.path,
            ]
            do {
                try server.run()
            } catch {
                return check.expect(false, "the page's server didn't start: \(error)")
            }
            defer { server.terminate() }
            let app = remoteApp(FixedRemote(server: address))
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            let run = { (window: Win32RemoteWindow, script: String) async -> String? in
                await withCheckedContinuation { done in
                    window.evaluate(script) { done.resume(returning: $0) }
                }
            }
            // The page loads once its server answers.
            await check.waitFor("the page's server") {
                (try? await URLSession.shared.data(from: address)) != nil
            }
            _ = app.openInitialWindow()
            await check.waitFor("the page with the bridge") {
                remote.windowTitle == "Bridge windows"
            }

            // The page asks for a window, as the session does through it.
            let token = "0123456789abcdef0123456789abcdef"
            _ = await run(
                remote.firstWindow,
                #"window.sparDesktop.post(JSON.stringify({openWindow: {window: "2", group: "notes", title: "Note", session: "\#(token)"}})); 'ok'"#
            )
            await check.waitFor("the second window") { remote.windows.windows.count == 2 }
            guard remote.windows.windows.count == 2 else { return }
            let second = remote.windows.windows[1]
            await check.waitFor("the second window to join") { second.title == "Joined 2" }
            check.expect(
                second.identity == RemoteWindowIdentity(session: token, window: "2"),
                "the second window is \(second.identity)")
            // Asking again brings it forward rather than opening another.
            _ = await run(
                remote.firstWindow,
                #"window.sparDesktop.post(JSON.stringify({openWindow: {window: "2", group: "notes", title: "Note", session: "\#(token)"}})); 'ok'"#
            )
            try? await Task.sleep(for: .milliseconds(300))
            check.expect(remote.windows.windows.count == 2, "another window opened")

            // The page hears which window is active.
            remote.windows.keyChanged(remote.firstWindow, isKey: true)
            await check.waitFor("the first page to hear it's key") {
                await run(remote.firstWindow, "window.lastMessage || ''") == #"{"key":true}"#
            }

            // The page's menu bar asks the app to close its window.
            _ = await run(
                second, #"window.sparDesktop.post(JSON.stringify({perform: "close"})); 'ok'"#)
            await check.waitFor("the second window to close") { remote.windows.windows.count == 1 }
            remote.close()
        }

        /// Python on `PATH`, which serves the remote scenarios' pages.
        private static var python: URL? {
            // Windows names it `Path`, in any case.
            (ProcessInfo.processInfo.environment.first {
                $0.key.caseInsensitiveCompare("PATH") == .orderedSame
            }?.value ?? "")
            .split(separator: ";").map {
                URL(fileURLWithPath: String($0)).appendingPathComponent("python.exe")
            }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        }

        /// A remote app whose server comes from a closure: it says why when the closure throws,
        /// runs the closure again on Try Again, which the server's page can't follow, and starts
        /// over on a restart.
        static func closureAppStartsAndRestarts(_ check: Check) async {
            guard let python else {
                return check.expect(false, "Python isn't on PATH to serve the page")
            }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-remote-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try Data(
                    """
                    <!doctype html><html><head><meta charset="utf-8"><title>Remote test</title></head>
                    <body><p>Hello from the server</p></body></html>
                    """.utf8
                ).write(to: folder.appendingPathComponent("index.html"))
            } catch {
                return check.expect(false, "couldn't write the page: \(error)")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let address = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let server = Process()
            server.executableURL = python
            server.arguments = [
                "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", folder.path,
            ]
            do {
                try server.run()
            } catch {
                return check.expect(false, "the page's server didn't start: \(error)")
            }
            defer { server.terminate() }
            struct NoServer: LocalizedError {
                var errorDescription: String? { "no server address is set" }
            }
            @MainActor final class Runs {
                var count = 0
            }
            let runs = Runs()
            let app = remoteApp(
                RemoteWindowGroup(server: { _ in
                    runs.count += 1
                    if runs.count == 1 { throw NoServer() }
                    // The server answers before the closure returns, as its contract says.
                    for _ in 0..<200 {
                        if (try? await URLSession.shared.data(from: address)) != nil { break }
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    return address
                }))
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            let launch = remote.launch
            let run = { (script: String) async -> String? in
                await withCheckedContinuation { done in
                    remote.evaluate(script) { done.resume(returning: $0) }
                }
            }
            let text = { await run("document.body ? document.body.innerText : ''") ?? "" }
            _ = app.openInitialWindow()
            await check.waitFor("the can't-start page", seconds: 90) {
                await text().contains("Can't start Fixture")
            }
            let shown = await text()
            check.expect(shown.contains("no server address is set"), "the page says \(shown)")
            _ = await run("document.querySelector('a.spar-button').click(); 'ok'")
            let loaded = await check.waitFor("the server's page") {
                await text().contains("Hello from the server")
            }
            if !loaded {
                let address = await run("location.href") ?? "nothing"
                print("[scenario] the window shows \(address): \(await text())")
            }
            check.expect(runs.count == 2, "the closure ran \(runs.count) times")

            // The server's page can't follow the app's own link.
            _ = await run("location.href = 'spar-remote:retry'; 'ok'")
            try? await Task.sleep(for: .milliseconds(300))
            check.expect(runs.count == 2, "the server's page reran the closure")

            launch.restart?()
            await check.waitFor("the closure to run again") { runs.count == 3 }
            let loadedAgain = await check.waitFor("the server's page again") {
                await text().contains("Hello from the server")
            }
            if !loadedAgain {
                let address = await run("location.href") ?? "nothing"
                print("[scenario] the window shows \(address): \(await text())")
            }
            remote.close()
        }

        /// A page of the app's own replaced by the server's before it has finished, as when a
        /// closure's server answers just after the starting page began. WebView2 ends the
        /// replaced navigation as aborted, which must not show the unreachable page over the
        /// server's.
        static func aReplacedPageIsNotAFailure(_ check: Check) async {
            guard let python else {
                return check.expect(false, "Python isn't on PATH to serve the page")
            }
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-remote-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
                try Data(
                    """
                    <!doctype html><html><head><meta charset="utf-8"><title>Remote test</title></head>
                    <body><p>Hello from the server</p></body></html>
                    """.utf8
                ).write(to: folder.appendingPathComponent("index.html"))
            } catch {
                return check.expect(false, "couldn't write the page: \(error)")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let address = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let server = Process()
            server.executableURL = python
            server.arguments = [
                "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", folder.path,
            ]
            do {
                try server.run()
            } catch {
                return check.expect(false, "the page's server didn't start: \(error)")
            }
            defer { server.terminate() }
            let app = remoteApp(FixedRemote(server: address))
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            let text = { () async -> String in
                await withCheckedContinuation { done in
                    remote.evaluate("document.body ? document.body.innerText : ''") {
                        done.resume(returning: $0 ?? "")
                    }
                }
            }
            await check.waitFor("the page's server") {
                (try? await URLSession.shared.data(from: address)) != nil
            }
            _ = app.openInitialWindow()
            await check.waitFor("the server's page") {
                await text().contains("Hello from the server")
            }
            // Several times over, each replacing the app's page in the turn that shows it.
            for attempt in 1...5 {
                let window = remote.firstWindow
                window.showShellPage(RemotePolicy.startingPage(app: "Fixture"))
                window.load()
                let loaded = await check.waitFor(
                    "the server's page after replacement \(attempt)", seconds: 20
                ) {
                    await text().contains("Hello from the server")
                }
                if !loaded {
                    print("[scenario] the window shows: \(await text())")
                    break
                }
            }
            remote.close()
        }

        /// What a quit did, in order.
        @MainActor
        private final class Journal {
            var entries: [String] = []
        }

        /// How long a window took to answer, once it has.
        @MainActor
        private final class Answer {
            var duration: Duration?
        }

        /// A remote app whose quit ends the process records it instead, so the scenario goes on.
        private static func quittingApp(
            _ journal: Journal, handler: @escaping @MainActor () async -> Void,
            timeout: Duration = .seconds(3)
        ) -> Win32DesktopApplication {
            // Nothing answers on port 9, so the window shows the unreachable page.
            let app = remoteApp(
                RemoteWindowGroup(
                    server: URL(string: "http://127.0.0.1:9/") ?? URL(fileURLWithPath: "/")
                )
                .onQuit(timeout: timeout, perform: handler))
            app.quitCoordinator.quit = { journal.entries.append("quit") }
            return app
        }

        static func lastWindowRunsTheQuitHandler(_ check: Check) async {
            let journal = Journal()
            let app = quittingApp(journal) {
                try? await Task.sleep(for: .milliseconds(200))
                journal.entries.append("handler")
            }
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await check.waitFor("the web view", seconds: 90) { remote.isReady != nil }
            remote.firstWindow.close()
            await check.waitFor("the quit") { journal.entries.contains("quit") }
            check.expect(
                journal.entries == ["handler", "quit"], "the quit went \(journal.entries)")
        }

        /// Windows asks whether the session may end, then says it's ending, and may end the
        /// process once the window answers: the quit runs before it does, within the cap.
        static func sessionEndRunsTheQuitHandler(_ check: Check) async {
            let journal = Journal()
            let app = quittingApp(journal) {
                try? await Task.sleep(for: .milliseconds(300))
                journal.entries.append("handler")
            }
            _ = app.openInitialWindow()
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await check.waitFor("the web view", seconds: 90) { remote.isReady != nil }
            let handle = remote.firstWindow.handle
            check.expect(
                spar_win_send(handle, UInt32(SPAR_WM_QUERYENDSESSION), 0, 0) == 1,
                "the app held the session open")
            check.expect(journal.entries.isEmpty, "the quit started before the session ended")
            // Posted, so the message loop delivers it as Windows does, rather than this task
            // calling the window procedure from inside the main queue's work.
            let took = Answer()
            app.didHandleSessionEnd = { duration, finished in
                took.duration = duration
                journal.entries.append("answered, finished \(finished)")
            }
            // ENDSESSION_LOGOFF.
            spar_win_post(handle, UInt32(SPAR_WM_ENDSESSION), 1, Int(bitPattern: 0x8000_0000))
            await check.waitFor("the answer") { took.duration != nil }
            check.expect(
                journal.entries == ["handler", "quit", "answered, finished true"],
                "by the answer, the quit went \(journal.entries)")
            check.expect(
                (took.duration ?? .zero) < .milliseconds(2500),
                "the quit took \(String(describing: took.duration))")

            // A handler that takes longer than the cap is left behind when the cap passes.
            let slow = Journal()
            let stuck = quittingApp(
                slow,
                handler: {
                    try? await Task.sleep(for: .seconds(20))
                    slow.entries.append("handler")
                }, timeout: .seconds(30))
            _ = stuck.openInitialWindow()
            guard let stuckRemote = stuck.remote else {
                return check.expect(false, "the app has no remote group")
            }
            await check.waitFor("the web view", seconds: 90) { stuckRemote.isReady != nil }
            let capped = Answer()
            stuck.didHandleSessionEnd = { duration, finished in
                capped.duration = duration
                slow.entries.append("answered, finished \(finished)")
            }
            spar_win_post(
                stuckRemote.firstWindow.handle, UInt32(SPAR_WM_ENDSESSION), 1,
                Int(bitPattern: 0x8000_0000))
            await check.waitFor("the answer") { capped.duration != nil }
            let cap = capped.duration ?? .zero
            check.expect(cap >= .milliseconds(1900), "the cap was \(cap)")
            check.expect(cap < .milliseconds(3000), "the cap was \(cap)")
            check.expect(
                slow.entries == ["answered, finished false"], "the quit went \(slow.entries)")
            remote.close()
            stuckRemote.close()
        }

        /// Appends a line to a file.
        private static func append(_ line: String, to path: String) {
            guard let handle = FileHandle(forWritingAtPath: path) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((line + "\n").utf8))
        }

        /// What `SparWin32Scenarios single-instance-app <name> <counter> <forwarded>` runs: a
        /// remote app whose closure counts its runs in the first file, and which notes in the
        /// second each time a later launch asks it to come forward. Doesn't return.
        static func singleInstanceApp(name: String, counter: String, forwarded: String) -> Never {
            Win32ApplicationHost.onSecondLaunch = { append("forward", to: forwarded) }
            Win32ApplicationHost.run(name: name) {
                RemoteWindowGroup(server: { _ in
                    append("started", to: counter)
                    // Nothing answers on port 9, so the window shows the unreachable page.
                    return URL(string: "http://127.0.0.1:9/") ?? URL(fileURLWithPath: "/")
                })
            }
        }

        /// A second launch of a remote app, in the same session, doesn't run the closure again:
        /// it asks the first to come forward and exits 0.
        static func secondLaunchStartsNoSecondServer(_ check: Check) async {
            guard let executable = Bundle.main.executableURL else {
                return check.expect(false, "no executable")
            }
            let folder = FileManager.default.temporaryDirectory
            let id = UUID().uuidString
            let counter = folder.appendingPathComponent("spar-instance-\(id)-counter.txt")
            let forwarded = folder.appendingPathComponent("spar-instance-\(id)-forward.txt")
            for file in [counter, forwarded] {
                _ = FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            defer {
                try? FileManager.default.removeItem(at: counter)
                try? FileManager.default.removeItem(at: forwarded)
            }
            // The app's name is its identity, so this one is the scenario's own.
            let name = "Instance Fixture \(id.prefix(8))"
            let lines = { (file: URL) -> Int in
                ((try? String(contentsOf: file, encoding: .utf8)) ?? "")
                    .split(whereSeparator: \.isNewline).count
            }
            let launch = { () throws -> Process in
                let process = Process()
                process.executableURL = executable
                process.arguments = ["single-instance-app", name, counter.path, forwarded.path]
                try process.run()
                return process
            }
            let first: Process
            do {
                first = try launch()
            } catch {
                return check.expect(false, "the first launch didn't start: \(error)")
            }
            defer { first.terminate() }
            await check.waitFor("the first launch's closure", seconds: 90) { lines(counter) == 1 }

            let second: Process
            do {
                second = try launch()
            } catch {
                return check.expect(false, "the second launch didn't start: \(error)")
            }
            defer { if second.isRunning { second.terminate() } }
            await check.waitFor("the second launch to exit", seconds: 60) { !second.isRunning }
            check.expect(
                second.terminationStatus == 0,
                "the second launch exited \(second.terminationStatus)")
            await check.waitFor("the first launch to come forward") { lines(forwarded) == 1 }
            check.expect(first.isRunning, "the first launch went away")
            check.expect(lines(counter) == 1, "the closure ran \(lines(counter)) times")
        }

        /// The `spar-desktop` cookie, set in the profile every window shares before the first
        /// window loads, goes with the page's request, its fetches and its WebSocket's upgrade to
        /// a loopback server (`Tests/CookieProbe/cookie-probe.py`, which logs each request's
        /// cookies), and is a session cookie that the page's script can't read.
        static func desktopCookieGoesWithThePage(_ check: Check) async {
            guard
                let python =
                    (ProcessInfo.processInfo.environment.first {
                        $0.key.caseInsensitiveCompare("PATH") == .orderedSame
                    }?.value ?? "")
                    .split(separator: ";").map({
                        URL(fileURLWithPath: String($0)).appendingPathComponent("python.exe")
                    })
                    .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
            else {
                return check.expect(false, "Python isn't on PATH to run the cookie probe")
            }
            let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("CookieProbe")
                .appendingPathComponent("cookie-probe.py")
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-cookie-probe-\(UUID().uuidString).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            defer { try? FileManager.default.removeItem(at: log) }
            let probe = Process()
            probe.executableURL = python
            probe.arguments = [script.path, log.path]
            do {
                try probe.run()
            } catch {
                return check.expect(false, "the cookie probe didn't start: \(error)")
            }
            defer { probe.terminate() }
            let records = { () -> [[String: Any]] in
                ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                    .split(whereSeparator: \.isNewline)
                    .compactMap {
                        try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
                    }
            }
            await check.waitFor("the probe's port") { records().first?["port"] is Int }
            guard let port = records().first?["port"] as? Int,
                let server = URL(string: "http://127.0.0.1:\(port)/")
            else { return }

            let app = remoteApp(FixedRemote(server: server), name: "Probe")
            guard let remote = app.remote else {
                return check.expect(false, "the app has no remote group")
            }
            let secret = UUID().uuidString
            guard let cookie = DesktopCookie(secret: secret, for: server) else {
                return check.expect(false, "no cookie for \(server)")
            }
            // Before the web view is ready, as the app sets it.
            _ = app.openInitialWindow()
            remote.setCookie(cookie)
            await check.waitFor("the page's WebSocket", seconds: 90) {
                remote.windowTitle == "Socket open"
            }
            let seen = records()
            for path in ["/", "/probe.txt", "/session"] {
                let request = seen.first { $0["path"] as? String == path }
                check.expect(
                    (request?["cookie"] as? String)?.contains("spar-desktop=\(secret)") == true,
                    "\(path) carried \(String(describing: request?["cookie"])); the probe saw \(seen)"
                )
            }
            check.expect(
                seen.first { $0["path"] as? String == "/session" }?["upgrade"] as? Bool == true,
                "/session wasn't a WebSocket upgrade: \(seen)")
            let stored = await remote.cookies(for: server)
            print("[scenario] the profile has: \(stored)")
            check.expect(
                stored.contains(
                    "spar-desktop=\(secret) domain=127.0.0.1 httponly=1 session=1 samesite=2"),
                "the profile has \(stored)")
            let visible = await withCheckedContinuation { done in
                remote.evaluate("document.cookie") { done.resume(returning: $0 ?? "") }
            }
            check.expect(!visible.contains("spar-desktop"), "the page reads \(visible)")

            // A second window of the group shares the profile, so its first request carries the
            // cookie too.
            let token = "0123456789abcdef0123456789abcdef"
            _ = await withCheckedContinuation { done in
                remote.evaluate(
                    #"window.sparDesktop.post(JSON.stringify({openWindow: {window: "2", group: "notes", title: "Note", session: "\#(token)"}})); 'ok'"#
                ) { done.resume(returning: $0) }
            }
            await check.waitFor("the second window") { remote.windows.windows.count == 2 }
            await check.waitFor("the second window's request", seconds: 60) {
                records().filter { $0["path"] as? String == "/" }.count >= 2
            }
            let roots = records().filter { $0["path"] as? String == "/" }
            for root in roots {
                check.expect(
                    (root["cookie"] as? String)?.contains("spar-desktop=\(secret)") == true,
                    "a window's request carried \(String(describing: root["cookie"]))")
            }
            if remote.windows.windows.count == 2 {
                let second = remote.windows.windows[1]
                check.expect(
                    second.environmentRole == 1
                        && second.userDataFolder == remote.firstWindow.userDataFolder,
                    "the second window isn't in the first's environment")
            }
            remote.removeCookie(cookie)
            await check.waitFor("the cookie to go") {
                !(await remote.cookies(for: server)).contains("spar-desktop")
            }
            remote.close()
        }

        static func extensionRendersAndTellsTheApp(_ check: Check) async {
            // A flat bundle of the real Stamps helper, signed with a key of the scenario's own.
            guard let products = Bundle.main.executableURL?.deletingLastPathComponent() else {
                return check.expect(false, "no executable folder")
            }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "spar-win32-extensions-\(UUID().uuidString)", isDirectory: true)
            let bundle = directory.appendingPathComponent("stamps.sparextension", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let extensions: DesktopExtensions
            do {
                try FileManager.default.createDirectory(
                    at: bundle, withIntermediateDirectories: true)
                try FileManager.default.copyItem(
                    at: products.appendingPathComponent("Stamps.exe"),
                    to: bundle.appendingPathComponent("Stamps.exe"))
                try Data(
                    #"{"id":"stamps","protocol":[5,5],"elements":["card"],"executable":"Stamps.exe"}"#
                        .utf8
                ).write(to: bundle.appendingPathComponent("manifest.json"))
                let key = Curve25519.Signing.PrivateKey()
                _ = try BundleSigning.sign(bundle, with: key)
                extensions = DesktopExtensions(
                    directories: [directory],
                    trust: BundleSignatureTrust(
                        key: try BundlePublicKey(
                            base64: key.publicKey.rawRepresentation.base64EncodedString())),
                    report: { _, message in print("[scenario] extensions: \(message)") })
            } catch {
                return check.expect(false, "couldn't make the signed bundle: \(error)")
            }
            let app = Win32DesktopApplication(
                name: "Test", placements: WindowPlacements(file: nil), userData: userDataFolder,
                extensions: extensions, scene: PassportScene())
            app.quitCoordinator.quit = {}
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(window, "status: ready", check)
            await waitToShow(window, "Passport: Kyoto", check)
            check.expect(extensions.launchCount == 1, "launched \(extensions.launchCount) times")
            // The card's button, inside the instance's own root, tells the app.
            _ = await evaluate(
                window.window.page,
                "[...document.querySelectorAll('[data-spar-extension] button')].find((b) => b.innerText.trim() === 'Stamp').click(); 'ok'"
            )
            await waitToShow(window, "last stamp: Kyoto", check)
            await closeAll(app, check)
        }
    }

    // MARK: Menu bar items

    @MainActor
    @Observable
    final class TrayModel {
        var isInserted = true
        var tall = false
    }

    private struct TrayPage: View {
        let model: TrayModel
        @Environment(\.quit) private var quit

        var body: some View {
            VStack {
                Text("tray page")
                if model.tall {
                    Text("second line")
                    Text("third line")
                    Text("fourth line")
                }
                Button("Quit now") { quit() }
            }
            .frame(width: 240)
        }
    }

    private struct TrayOnly: Scene {
        let model: TrayModel

        var body: some Scene {
            MenuBarExtra("Tray", image: "tray.png", isInserted: Bindable(model).isInserted) {
                TrayPage(model: model)
            }
        }
    }

    private struct WindowAndTray: Scene {
        let model: TrayModel

        var body: some Scene {
            WindowGroup("Main", id: "spar-test-tray-main") { Text("main window") }
            MenuBarExtra("Tray", image: "tray.png", isInserted: Bindable(model).isInserted) {
                TrayPage(model: model)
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

    private struct PanelTrayPage: View {
        @Environment(\.openPanel) private var openPanel
        @Environment(\.savePanel) private var savePanel
        @State private var chosen = "nothing"

        var body: some View {
            VStack {
                Text("chosen: \(chosen)")
                Button("Open") {
                    Task {
                        let paths = await openPanel(types: ["json"])
                        chosen = paths.isEmpty ? "none" : paths.joined(separator: ";")
                    }
                }
                Button("Save") {
                    Task {
                        chosen =
                            await savePanel(suggestedName: "Budget.json", types: ["json"])
                            ?? "cancelled"
                    }
                }
            }
            .frame(width: 240)
        }
    }

    private struct PanelTray: Scene {
        var body: some Scene {
            MenuBarExtra("Tray", image: "tray.png") { PanelTrayPage() }
        }
    }

    private struct PlainTray: Scene {
        var body: some Scene {
            MenuBarExtra("Tray", image: "tray.png") { Text("tray page") }
        }
    }

    /// What the app did that a scenario watches, in order.
    @MainActor
    private final class TrayJournal {
        var entries: [String] = []
    }

    extension Scenarios {
        static let tray: [String: @MainActor (Check) async -> Void] = [
            "a-menu-bar-item-puts-its-icon-in-the-notification-area": trayIconIsAdded,
            "selecting-the-icon-shows-the-popup-and-its-size-follows-the-content": trayPopupShows,
            "isinserted-removes-the-icon-and-adds-it-back": trayIsInserted,
            "an-app-with-only-an-item-stays-and-one-without-an-item-quits": trayLifetime,
            "a-views-quit-runs-the-apps-quit-path": trayQuit,
            "a-menu-bar-image-is-fitted-and-tinted-for-the-taskbar": trayImageIsFittedAndTinted,
            "a-theme-change-gives-the-shell-an-icon-in-the-new-color": trayFollowsTheTheme,
            "the-popup-stays-open-while-a-list-or-dialog-of-its-own-takes-focus":
                trayPopupKeepsOpenForItsOwnWindows,
            "file-panels-work-from-the-popup": trayFilePanels,
        ]

        /// A 16 by 8 PNG: the left half opaque red, the right half green at half alpha.
        private static let wideTrayPNG =
            "iVBORw0KGgoAAAANSUhEUgAAABAAAAAICAYAAADwdn+XAAAAGElEQVR4nGP4z8DwHx8GwgYCeNSAoW8AALhE30GDlvGWAAAAAElFTkSuQmCC"

        /// A 8 by 8 PNG, drawn in red, as an item's image.
        private static let trayPNG =
            "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR42mO4Y2SEFTEMLQkAbRlQAbXtpYcAAAAASUVORK5CYII="

        /// An app with the scene, an `Assets` folder with `tray.png`, and a notification area that
        /// shows nothing; quitting records `quit` instead of ending the message loop.
        private static func trayApp(
            _ scene: any Scene, _ journal: TrayJournal, _ check: Check, png: String = trayPNG,
            light: Bool = false
        ) -> (Win32DesktopApplication, RecordingTrayShell)? {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-tray-\(UUID().uuidString)")
                .appendingPathComponent("Assets")
            guard
                (try? FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)) != nil,
                (try? Data(base64Encoded: png)?.write(
                    to: folder.appendingPathComponent("tray.png"))) != nil,
                let assets = AppAssets(folder: folder)
            else {
                check.expect(false, "couldn't make the Assets folder")
                return nil
            }
            let app = Win32DesktopApplication(
                name: "Test", placements: WindowPlacements(file: nil), userData: userDataFolder,
                appAssets: assets, scene: scene)
            let shell = RecordingTrayShell()
            shell.usesLightTaskbar = light
            app.trayShell = shell
            app.quitCoordinator.quit = { journal.entries.append("quit") }
            return (app, shell)
        }

        /// What the shell hears when the system's colors change.
        private static func settingChanged(_ item: Win32MenuBarExtraItem, _ area: String) {
            area.withCString(encodedAs: UTF16.self) {
                _ = spar_win_send(
                    item.trayHandle, UInt32(SPAR_WM_SETTINGCHANGE), 0, Int(bitPattern: $0))
            }
        }

        /// One pixel of an icon: blue, green, red and alpha.
        private static func pixel(_ pixels: [UInt8], _ size: Int, _ x: Int, _ y: Int)
            -> [Int]
        {
            let start = (y * size + x) * 4
            return pixels[start..<start + 4].map { Int($0) }
        }

        static func trayImageIsFittedAndTinted(_ check: Check) async {
            for light in [false, true] {
                let name = light ? "light" : "dark"
                let journal = TrayJournal()
                guard
                    let (app, shell) = trayApp(
                        PlainTray(), journal, check, png: wideTrayPNG, light: light)
                else { return }
                app.syncMenuBarExtras()
                guard let icon = shell.icon, !icon.isDefault else {
                    check.expect(false, "the \(name) taskbar got no icon from the PNG")
                    app.removeMenuBarItems()
                    return
                }
                let size = icon.size
                let pixels = icon.pixels()
                guard size >= 8, pixels.count == size * size * 4 else {
                    check.expect(false, "couldn't read the \(name) icon's \(size) pixels")
                    app.removeMenuBarItems()
                    return
                }
                // The 2 to 1 picture is as wide as the square and half as tall, in the middle.
                let band = (size - size / 2) / 2
                let middle = size / 2
                for x in [0, size / 2, size - 1] {
                    check.expect(
                        pixel(pixels, size, x, 0)[3] == 0
                            && pixel(pixels, size, x, band - 1)[3] == 0,
                        "the \(name) icon's top band isn't transparent at column \(x)")
                    check.expect(
                        pixel(pixels, size, x, size - 1)[3] == 0
                            && pixel(pixels, size, x, size - band)[3] == 0,
                        "the \(name) icon's bottom band isn't transparent at column \(x)")
                }
                check.expect(
                    pixel(pixels, size, 1, middle)[3] > 240
                        && pixel(pixels, size, size / 4, band)[3] > 240
                        && pixel(pixels, size, size / 4, size - band - 1)[3] > 240,
                    "the \(name) icon's picture doesn't fill the middle rows")

                // Alpha stays, and the color is white on a dark taskbar and black on a light one.
                let opaque = pixel(pixels, size, size / 4, middle)
                let faint = pixel(pixels, size, size * 3 / 4, middle)
                check.expect(opaque[3] > 240, "the opaque half has alpha \(opaque[3])")
                check.expect(
                    abs(faint[3] - 128) <= 3, "the translucent half has alpha \(faint[3])")
                // The pixels are premultiplied, so white is alpha in every channel.
                let wanted = light ? [0, 0, 0] : [opaque[3], opaque[3], opaque[3]]
                check.expect(
                    Array(opaque[0..<3]) == wanted,
                    "the opaque half is \(opaque) on a \(name) taskbar")
                let wantedFaint = light ? [0, 0, 0] : [faint[3], faint[3], faint[3]]
                check.expect(
                    Array(faint[0..<3]) == wantedFaint,
                    "the translucent half is \(faint) on a \(name) taskbar")
                check.expect(icon.isLight == light, "the icon doesn't know it's \(name)")
                app.removeMenuBarItems()
            }
        }

        static func trayFollowsTheTheme(_ check: Check) async {
            let journal = TrayJournal()
            guard
                let (app, shell) = trayApp(
                    PlainTray(), journal, check, png: wideTrayPNG, light: false)
            else { return }
            app.syncMenuBarExtras()
            guard let item = app.menuBarItems[0], let first = shell.icon else {
                return check.expect(false, "no item or icon")
            }
            let center = first.size / 2
            let white = pixel(first.pixels(), first.size, first.size / 4, center)
            check.expect(white[0] == white[3] && white[3] > 240, "the first icon is \(white)")

            // A change to another setting leaves the icon be, and so does a change that keeps
            // the taskbar's color.
            shell.usesLightTaskbar = true
            settingChanged(item, "intl")
            check.expect(shell.modifies == 0, "an unrelated setting changed the icon")
            shell.usesLightTaskbar = false
            settingChanged(item, "ImmersiveColorSet")
            check.expect(shell.modifies == 0, "a change to the same color changed the icon")

            // The taskbar turned light: the icon is made again in black and the shell modifies it.
            shell.usesLightTaskbar = true
            settingChanged(item, "ImmersiveColorSet")
            check.expect(shell.modifies == 1 && shell.adds == 1, "modified \(shell.modifies) times")
            check.expect(item.icon !== first, "the item kept its icon")
            check.expect(
                shell.icon === item.icon && item.icon.isLight, "the shell has another icon")
            let black = pixel(item.icon.pixels(), first.size, first.size / 4, center)
            check.expect(
                black[0..<3].allSatisfy { $0 == 0 } && black[3] > 240, "the icon is \(black)")

            // And dark again.
            shell.usesLightTaskbar = false
            settingChanged(item, "ImmersiveColorSet")
            check.expect(shell.modifies == 2 && !item.icon.isLight, "not dark again")
            let again = pixel(item.icon.pixels(), first.size, first.size / 4, center)
            check.expect(again[0] == again[3] && again[3] > 240, "the icon is \(again) again")

            // A shell that has lost the icon is given it again, in the new color.
            shell.loseIcons()
            shell.usesLightTaskbar = true
            settingChanged(item, "ImmersiveColorSet")
            check.expect(shell.adds == 2 && shell.isAdded, "added \(shell.adds) times")
            check.expect(shell.icon === item.icon && item.icon.isLight, "the new icon isn't light")
            app.removeMenuBarItems()
        }

        /// Selects the item's icon as the shell tells its window, with the mouse.
        private static func select(_ item: Win32MenuBarExtraItem) {
            _ = spar_win_send(
                item.trayHandle, UInt32(SPAR_WM_TRAY), 0,
                Int(SPAR_NIN_SELECT) | (1 << 16))
        }

        /// Waits for the popup's page to show `text`.
        private static func waitToShow(
            _ item: Win32MenuBarExtraItem, _ text: String, _ check: Check, line: Int = #line
        ) async {
            await check.waitFor("the web view", seconds: 90, line: line) {
                item.popup.page.isReady != nil
            }
            check.expect(item.popup.page.isReady == true, "WebView2 couldn't make the web view")
            await check.waitFor("the popup's page to show \(text)", line: line) {
                await evaluate(item.popup.page, "document.body.innerText")?.contains(text) == true
            }
        }

        static func trayIconIsAdded(_ check: Check) async {
            let journal = TrayJournal()
            guard let (app, shell) = trayApp(TrayOnly(model: TrayModel()), journal, check) else {
                return
            }
            check.expect(app.openInitialWindow() == nil, "an app with only an item has no window")
            app.syncMenuBarExtras()
            guard let item = app.menuBarItems[0] else {
                return check.expect(false, "no item")
            }
            check.expect(shell.adds == 1 && shell.isAdded, "added \(shell.adds) times")
            check.expect(item.isIconAdded, "the item thinks its icon isn't added")
            check.expect(shell.tip == "Tray", "the tooltip is \(shell.tip)")
            check.expect(shell.icon != nil, "no icon was added")
            check.expect(shell.icon?.isDefault == false, "the PNG didn't become an icon")
            check.expect(shell.icon?.handle != nil, "the icon has no handle")

            // Explorer restarted: the shell lost the icon, and says its taskbar was created.
            shell.loseIcons()
            _ = spar_win_send(item.trayHandle, spar_tray_created_message(), 0, 0)
            check.expect(shell.adds == 2 && shell.isAdded, "added \(shell.adds) times after it")

            // An image that isn't in the Assets leaves the default icon, and the title as tooltip.
            let missingJournal = TrayJournal()
            if let (missingApp, missingShell) = trayApp(MissingImage(), missingJournal, check) {
                missingApp.syncMenuBarExtras()
                check.expect(missingShell.icon?.isDefault == true, "the missing image has an icon")
                check.expect(missingShell.tip == "Tray", "the tooltip is \(missingShell.tip)")
                missingApp.removeMenuBarItems()
            }

            app.removeMenuBarItems()
            check.expect(shell.removes == 1 && !shell.isAdded, "removed \(shell.removes) times")
        }

        static func trayPopupShows(_ check: Check) async {
            let journal = TrayJournal()
            let model = TrayModel()
            guard let (app, _) = trayApp(TrayOnly(model: model), journal, check) else {
                return
            }
            app.syncMenuBarExtras()
            guard let item = app.menuBarItems[0] else {
                return check.expect(false, "no item")
            }
            check.expect(!item.isOpen && !item.popup.isVisible, "the popup shows before a click")

            // The shell's notification reaches the item through its window's procedure.
            select(item)
            check.expect(item.isOpen, "selecting the icon didn't open the popup")
            check.expect(item.popup.isVisible, "the popup isn't shown")
            await waitToShow(item, "tray page", check)
            await check.waitFor("the content's size") { item.measuredSize != nil }
            guard let first = item.measuredSize else { return }
            check.expect(first.width == 240, "the content is \(first.width) wide")
            // The popup's client area is the content's size at its monitor's scale.
            let scale = item.popup.scale
            await check.waitFor("the popup's width to follow the content") {
                item.popup.clientSize.width == Int((240 * scale).rounded(.up))
            }
            await check.waitFor("the popup's height to follow the content") {
                item.popup.clientSize.height == Int((first.height * scale).rounded(.up))
            }
            check.expect(item.popup.bounds != nil, "the popup has no bounds")

            // More content makes the popup taller, and its width stays.
            model.tall = true
            await check.waitFor("the taller content") {
                (item.measuredSize?.height ?? 0) > first.height
            }
            if let taller = item.measuredSize {
                check.expect(taller.width == 240, "the content is \(taller.width) wide now")
                await check.waitFor("the popup's height to follow the taller content") {
                    item.popup.clientSize.height == Int((taller.height * scale).rounded(.up))
                }
            }
            noReports(item.popup.page, check)

            // A second selection closes it.
            select(item)
            check.expect(!item.isOpen && !item.popup.isVisible, "a second selection left it open")

            // The popup hides when it stops being the active window.
            select(item)
            check.expect(item.popup.isVisible, "the popup didn't open again")
            // Activation that belongs to another process leaves the foreground window to say
            // where the user went; here it's nothing of the popup's.
            item.popup.foregroundWindow = { nil }
            _ = spar_win_send(item.popup.handle, UInt32(SPAR_WM_ACTIVATE), 0, 0)
            await check.waitFor("the popup to close when deactivated") { !item.isOpen }
            check.expect(!item.popup.isVisible, "deactivating left it shown")

            // The keyboard selects too.
            _ = spar_win_send(
                item.trayHandle, UInt32(SPAR_WM_TRAY), 0, Int(SPAR_NIN_KEYSELECT) | (1 << 16))
            check.expect(item.isOpen, "a keyboard selection didn't open the popup")
            app.removeMenuBarItems()
        }

        static func trayPopupKeepsOpenForItsOwnWindows(_ check: Check) async {
            // A real list of a web view's `<select>` can't be opened from a script, so the
            // activation messages it causes are sent: the popup is deactivated to a window it
            // owns, to a window of its web view's process, and to nothing the popup knows.
            let journal = TrayJournal()
            guard let (app, _) = trayApp(TrayOnly(model: TrayModel()), journal, check) else {
                return
            }
            app.syncMenuBarExtras()
            guard let item = app.menuBarItems[0] else {
                return check.expect(false, "no item")
            }
            let popup = item.popup
            let deactivate = { (next: UnsafeMutableRawPointer?) in
                _ = spar_win_send(
                    popup.handle, UInt32(SPAR_WM_ACTIVATE), 0, Int(bitPattern: next))
            }
            let reopen = {
                if !item.isOpen { select(item) }
                check.expect(item.isOpen && popup.isVisible, "the popup didn't open")
            }
            Win32Popup.settleDelay = .milliseconds(50)

            // A window the popup owns, as a list or a dialog it opened is.
            reopen()
            guard let owned = spar_test_owned_window(popup.handle) else {
                return check.expect(false, "no owned window")
            }
            deactivate(owned)
            check.expect(item.isOpen && popup.isVisible, "an owned window closed the popup")

            // A window of the web view's process: the test's own process stands in for it.
            let other = item.trayHandle
            popup.browserProcess = { spar_process_id() }
            deactivate(other)
            check.expect(item.isOpen && popup.isVisible, "a browser window closed the popup")

            // A window that is neither: the user went elsewhere.
            popup.browserProcess = { 0 }
            deactivate(other)
            check.expect(!item.isOpen && !popup.isVisible, "another window left it open")

            // Activation that belongs to another process, looked at once it has settled.
            reopen()
            popup.foregroundWindow = { owned }
            deactivate(nil)
            try? await Task.sleep(for: .milliseconds(400))
            check.expect(item.isOpen && popup.isVisible, "a settled owned window closed it")
            popup.foregroundWindow = { other }
            popup.browserProcess = { spar_process_id() }
            deactivate(nil)
            try? await Task.sleep(for: .milliseconds(400))
            check.expect(item.isOpen && popup.isVisible, "a settled browser window closed it")
            popup.browserProcess = { 0 }
            deactivate(nil)
            await check.waitFor("the popup to close for another process") { !item.isOpen }
            check.expect(!popup.isVisible, "the popup is still shown")

            // A file dialog the popup opened keeps it open, whoever is activated.
            reopen()
            popup.withDialog {
                deactivate(other)
                deactivate(nil)
            }
            check.expect(item.isOpen && popup.isVisible, "a dialog closed the popup")
            check.expect(popup.dialogDepth == 0, "the dialog is still counted")

            spar_win_destroy(owned)
            app.removeMenuBarItems()
        }

        static func trayFilePanels(_ check: Check) async {
            let folderName = "spar-popup-dialogs-\(UUID().uuidString)"
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent(folderName, isDirectory: true)
            let typed = { (url: URL) in url.path.replacingOccurrences(of: "/", with: "\\") }
            let names = { (file: String) in "\\\(folderName)\\\(file)" }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let budget = folder.appendingPathComponent("budget.json")
            try? Data("{}".utf8).write(to: budget)

            let journal = TrayJournal()
            guard let (app, _) = trayApp(PanelTray(), journal, check) else { return }
            app.syncMenuBarExtras()
            guard let item = app.menuBarItems[0] else {
                return check.expect(false, "no item")
            }
            select(item)
            await waitToShow(item, "chosen: nothing", check)

            // Open from the popup: the user types the file's path and presses Open.
            spar_test_answer_file_dialog(typed(budget))
            await click(item.popup.page, "Open")
            await waitToShow(item, names("budget.json"), check)
            check.expect(item.isOpen && item.popup.isVisible, "the dialog closed the popup")
            check.expect(item.popup.dialogDepth == 0, "the dialog is still counted")

            // Cancelling answers with nothing, and the popup stays.
            spar_test_answer_file_dialog(nil)
            await click(item.popup.page, "Open")
            await waitToShow(item, "chosen: none", check)
            check.expect(item.isOpen && item.popup.isVisible, "cancelling closed the popup")

            // Save from the popup.
            let march = folder.appendingPathComponent("March.json")
            spar_test_answer_file_dialog(typed(march))
            await click(item.popup.page, "Save")
            await waitToShow(item, names("March.json"), check)
            check.expect(item.isOpen && item.popup.isVisible, "saving closed the popup")
            app.removeMenuBarItems()
        }

        static func trayIsInserted(_ check: Check) async {
            let journal = TrayJournal()
            let model = TrayModel()
            guard let (app, shell) = trayApp(WindowAndTray(model: model), journal, check) else {
                return
            }
            app.terminate = { journal.entries.append("terminate") }
            guard app.openInitialWindow() != nil else { return check.expect(false, "no window") }
            app.syncMenuBarExtras()
            guard let first = app.menuBarItems[0] else { return check.expect(false, "no item") }
            check.expect(shell.adds == 1 && shell.isAdded, "added \(shell.adds) times")

            model.isInserted = false
            await check.waitFor("the item's removal") { app.menuBarItems.isEmpty }
            check.expect(shell.removes == 1 && !shell.isAdded, "removed \(shell.removes) times")

            model.isInserted = true
            await check.waitFor("the item again") { app.menuBarItems[0] != nil }
            check.expect(app.menuBarItems[0] !== first, "the same item came back")
            check.expect(shell.adds == 2 && shell.isAdded, "added \(shell.adds) times")
            // A window is open throughout, so none of it quits the app.
            check.expect(journal.entries.isEmpty, "the app did \(journal.entries)")
            await closeAll(app, check)
            app.removeMenuBarItems()
        }

        static func trayLifetime(_ check: Check) async {
            // An app with only an item has no window to close, and stays until the item is gone.
            let onlyJournal = TrayJournal()
            let onlyModel = TrayModel()
            if let (only, _) = trayApp(TrayOnly(model: onlyModel), onlyJournal, check) {
                only.terminate = { onlyJournal.entries.append("terminate") }
                check.expect(only.openInitialWindow() == nil, "an item-only app has a window")
                only.syncMenuBarExtras()
                try? await Task.sleep(for: .milliseconds(200))
                check.expect(
                    onlyJournal.entries.isEmpty && only.hasInsertedMenuBarExtra,
                    "an item-only app did \(onlyJournal.entries)")
                // The last item removed with no window open quits it.
                onlyModel.isInserted = false
                await check.waitFor("the quit after the last item") {
                    onlyJournal.entries == ["terminate"]
                }
            }

            // With a window, closing the last one leaves the app running while an item is in.
            let mixedJournal = TrayJournal()
            let mixedModel = TrayModel()
            if let (mixed, _) = trayApp(WindowAndTray(model: mixedModel), mixedJournal, check) {
                mixed.terminate = { mixedJournal.entries.append("terminate") }
                guard mixed.openInitialWindow() != nil else {
                    return check.expect(false, "no window")
                }
                mixed.syncMenuBarExtras()
                await closeAll(mixed, check)
                try? await Task.sleep(for: .milliseconds(200))
                check.expect(
                    mixedJournal.entries.isEmpty,
                    "the app did \(mixedJournal.entries) with an item inserted")
                mixedModel.isInserted = false
                await check.waitFor("the quit once the item left") {
                    mixedJournal.entries == ["terminate"]
                }
            }

            // Without an item, the last window closing quits.
            let plainJournal = TrayJournal()
            if let (plain, _) = trayApp(WindowOnly(), plainJournal, check) {
                plain.terminate = { plainJournal.entries.append("terminate") }
                guard plain.openInitialWindow() != nil else {
                    return check.expect(false, "no window")
                }
                plain.syncMenuBarExtras()
                await closeAll(plain, check)
                check.expect(
                    plainJournal.entries == ["terminate"], "the app did \(plainJournal.entries)")
            }
        }

        static func trayQuit(_ check: Check) async {
            // A page in the popup quits the app through the app's quit path, which also takes the
            // icon out of the notification area.
            let journal = TrayJournal()
            guard let (app, shell) = trayApp(TrayOnly(model: TrayModel()), journal, check) else {
                return
            }
            app.syncMenuBarExtras()
            guard let item = app.menuBarItems[0] else { return check.expect(false, "no item") }
            select(item)
            await waitToShow(item, "Quit now", check)
            await click(item.popup.page, "Quit now")
            await check.waitFor("the quit") { journal.entries == ["quit"] }
            check.expect(app.quitCoordinator.hasFinished, "the quit didn't finish")
            check.expect(app.menuBarItems.isEmpty, "an item is still in")
            check.expect(shell.removes == 1 && !shell.isAdded, "removed \(shell.removes) times")

            // So does a page in a window, once, though closing the last window asks again.
            let windowJournal = TrayJournal()
            guard let (windowApp, _) = trayApp(WindowOnly(), windowJournal, check) else { return }
            guard let window = windowApp.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(window, "Quit from window", check)
            await click(window.window.page, "Quit from window")
            await check.waitFor("the window's quit") { windowJournal.entries == ["quit"] }
            await check.waitFor("the window to close") { windowApp.windows.isEmpty }
            try? await Task.sleep(for: .milliseconds(300))
            check.expect(windowJournal.entries == ["quit"], "the app did \(windowJournal.entries)")
        }
    }

    private struct SettingsMain: View {
        @Environment(\.openSettings) private var openSettings

        var body: some View {
            Button("Open preferences") { openSettings() }
        }
    }

    private struct SettingsApp: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { SettingsMain() }
            Settings { Text("settings page") }
        }
    }

    private struct SizedSettingsApp: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
            Settings { Text("settings page") }
                .defaultSize(width: 640, height: 300)
        }
    }

    private struct NoSettingsApp: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { SettingsMain() }
        }
    }

    private struct HandlersApp: Scene {
        let journal: TrayJournal

        var body: some Scene {
            WindowGroup("Main", id: "spar-test-settings-main") { Text("main") }
                .onQuit {
                    self.journal.entries.append("slow start")
                    try? await Task.sleep(for: .milliseconds(300))
                    self.journal.entries.append("slow end")
                }
                .onQuit {
                    self.journal.entries.append("fast start")
                    try? await Task.sleep(for: .milliseconds(30))
                    self.journal.entries.append("fast end")
                }
        }
    }

    extension Scenarios {
        static let settings: [String: @MainActor (Check) async -> Void] = [
            "the-settings-scene-opens-one-window-from-the-menu-and-the-environment":
                settingsOpensOneWindow,
            "the-settings-window-does-not-keep-the-app-alive": settingsDoesNotKeepTheAppAlive,
            "the-apps-quit-handlers-run-together-and-when-the-session-ends": quitHandlersRun,
        ]

        static func settingsOpensOneWindow(_ check: Check) async {
            let app = makeApp(SettingsApp())
            guard let main = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(main, "Open preferences", check)
            let entry = await item(main, "Settings")
            check.expect(entry?.hasPrefix("Ctrl+") == true, "Settings: \(entry ?? "missing")")
            let file = await evaluate(
                main.window.page,
                "JSON.stringify([...document.querySelectorAll('[role=menuitem]')].map((i) => i.querySelector('.spar-text')?.textContent))"
            )
            let titles =
                (file.flatMap { try? JSONDecoder().decode([String?].self, from: Data($0.utf8)) }
                ?? [])
                .compactMap { $0 }
            if let settings = titles.firstIndex(of: "Settings"),
                let exit = titles.firstIndex(of: "Exit")
            {
                check.expect(settings < exit, "Settings is above Exit: \(titles)")
            } else {
                check.expect(false, "Settings and Exit are in the menu: \(titles)")
            }

            await choose(main, "File", "Settings")
            await check.waitFor("the settings window") { app.settingsWindow != nil }
            guard let settings = app.settingsWindow else { return }
            check.expect(settings.window.title == "Settings", "title \(settings.window.title)")
            await waitToShow(settings, "settings page", check)
            await choose(main, "File", "Settings")
            check.expect(
                app.windows.filter(\.isSettings).count == 1, "a second use opened another")
            // The view's environment reaches the same window.
            await click(main.window.page, "Open preferences")
            try? await Task.sleep(for: .milliseconds(300))
            check.expect(app.windows.filter(\.isSettings).count == 1, "the button opened another")
            check.expect(app.openSettings() === settings, "openSettings opened another")
            await closeAll(app, check)

            // A default size on the scene sizes the window; 640 by 300 points.
            // With nothing saved, which the window above did on closing.
            let sized = Win32DesktopApplication(
                name: "Test", placements: WindowPlacements(file: nil), userData: userDataFolder,
                scene: SizedSettingsApp())
            sized.quitCoordinator.quit = {}
            if let window = sized.openSettings() {
                let placement = window.window.placement
                let expected = SavedWindowPlacement(
                    Size(width: 640, height: 300), scale: spar_win_scale())
                check.expect(
                    placement.width == expected.width && placement.height == expected.height,
                    "the size is \(placement.width) by \(placement.height)")
                await closeAll(sized, check)
            } else {
                check.expect(false, "no settings window")
            }

            // An app without settings has no item, and openSettings opens nothing.
            let plain = makeApp(NoSettingsApp())
            guard let only = plain.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(only, "Open preferences", check)
            check.expect(
                await item(only, "Settings") == nil, "an app without settings has the item")
            OpenSettingsAction.warnedOfMissingSettings = false
            check.expect(plain.openSettings() == nil, "openSettings opened a window")
            check.expect(OpenSettingsAction.warnedOfMissingSettings, "no warning")
            check.expect(plain.windows.count == 1, "windows: \(plain.windows.count)")
            await closeAll(plain, check)
        }

        static func settingsDoesNotKeepTheAppAlive(_ check: Check) async {
            let journal = TrayJournal()
            let app = makeApp(SettingsApp())
            app.terminate = { journal.entries.append("terminate") }
            guard let main = app.openInitialWindow(), let settings = app.openSettings() else {
                return check.expect(false, "no windows")
            }
            await waitToShow(main, "Open preferences", check)
            // Closing only the settings window leaves the app running.
            settings.close()
            await check.waitFor("the settings window to close") { app.settingsWindow == nil }
            try? await Task.sleep(for: .milliseconds(300))
            check.expect(journal.entries.isEmpty, "the app did \(journal.entries)")
            // With the last other window closing, the app quits, and settings isn't what keeps it.
            guard app.openSettings() != nil else { return check.expect(false, "no settings") }
            main.close()
            await check.waitFor("the quit") { journal.entries == ["terminate"] }
            await closeAll(app, check)
        }

        static func quitHandlersRun(_ check: Check) async {
            let journal = TrayJournal()
            let app = makeApp(HandlersApp(journal: journal))
            app.quitCoordinator.quit = { journal.entries.append("quit") }
            guard let main = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(main, "main", check)
            main.close()
            await check.waitFor("the quit") { journal.entries.contains("quit") }
            check.expect(
                journal.entries == ["slow start", "fast start", "fast end", "slow end", "quit"],
                "the quit went \(journal.entries)")

            // The session ending runs them too, before the window answers.
            let ending = TrayJournal()
            let second = makeApp(HandlersApp(journal: ending))
            second.quitCoordinator.quit = { ending.entries.append("quit") }
            guard let window = second.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(window, "main", check)
            let handle = window.window.handle
            check.expect(
                spar_win_send(handle, UInt32(SPAR_WM_QUERYENDSESSION), 0, 0) == 1,
                "the app held the session open")
            check.expect(ending.entries.isEmpty, "the quit started before the session ended")
            var finished: Bool?
            second.didHandleSessionEnd = { _, done in finished = done }
            spar_win_post(handle, UInt32(SPAR_WM_ENDSESSION), 1, Int(bitPattern: 0x8000_0000))
            await check.waitFor("the answer") { finished != nil }
            check.expect(finished == true, "the quit hadn't finished when the window answered")
            check.expect(
                ending.entries == ["slow start", "fast start", "fast end", "slow end", "quit"],
                "by the answer, the quit went \(ending.entries)")
        }
    }
#endif
