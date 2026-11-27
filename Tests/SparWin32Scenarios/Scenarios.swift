#if os(Windows)
    import CWebView2
    import Foundation
    import Observation
    import SparCore
    import SparForms
    import SparHostWin32
    import SparNative
    import SparRuntime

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
        ].merging(more) { first, _ in first }

        static let userDataFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-win32-scenarios", isDirectory: true)

        /// Opens a window showing `root`, waits for its first render, and returns it.
        private static func open(
            _ root: any View, plugins: [any FrameworkPlugin.Type] = [], showing text: String,
            _ check: Check
        ) async -> Win32AppWindow? {
            let window = Win32AppWindow(
                title: "Test", plugins: plugins, userData: userDataFolder, root: root)
            await check.waitFor("the web view") { window.page.isReady != nil }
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

    private struct Counter: View {
        @State private var count = 0

        var body: some View {
            VStack {
                Text("Count: \(count)")
                Button("Increment") { count += 1 }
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
                CurrencyField("Monthly savings", value: $amount, currency: "USD")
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
        ]

        private static let placementsFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-scenario-windows-\(UUID().uuidString).json")

        fileprivate static func makeApp(_ scene: any Scene) -> Win32DesktopApplication {
            Win32DesktopApplication(
                name: "Test", placements: WindowPlacements(file: placementsFile),
                userData: userDataFolder, scene: scene)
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
            let first = makeApp(Records())
            guard let window = first.openInitialWindow() else {
                return check.expect(false, "no window")
            }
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
            check.expect(app.keyWindow.store === window.window.focusedValues, "the window is key")
            // The title comes from the view graph, which can be ready before the page shows the
            // link; clicking before then would find nothing.
            await waitToShow(window, "Open 4", check)
            await click(window.window.page, "Open 4")
            await check.waitFor("the pushed screen's title") { window.window.title == "Detail 4" }
            await check.waitFor("the Go menu") {
                menu(window).contains("Go") && !line(menu(window), "Back").contains("(off)")
            }
            // Back, chosen from the Go menu, as Windows reports it.
            if let back = identifier(menu(window), "Back") {
                spar_win_command(window.window.handle, back)
            }
            await check.waitFor("Back to show the root") { window.window.title == "Places" }
            await closeAll(app, check)
            check.expect(app.keyWindow.store == nil, "no window, no key window")
        }

        /// A window's menu bar, as text.
        private static func menu(_ window: Win32DesktopWindow) -> String {
            guard let raw = spar_win_describe_menu(window.window.handle) else { return "" }
            defer { spar_free(raw) }
            return String(cString: raw)
        }

        /// The menu line whose item is titled `title`.
        private static func line(_ menu: String, _ title: String) -> String {
            menu.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .first { $0.hasPrefix(title + "\t") || $0.hasPrefix(title + " ") } ?? ""
        }

        /// The command identifier of the item titled `title`.
        private static func identifier(_ menu: String, _ title: String) -> UInt32? {
            line(menu, title).split(separator: "#").last.flatMap { UInt32($0) }
        }

        static func menusFollowTheModel(_ check: Check) async {
            let mailbox = Mailbox()
            let app = makeApp(MailScene(mailbox: mailbox))
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            await waitToShow(window, "inbox", check)
            let shown = menu(window)
            let titles = shown.split(separator: "\n").filter { !$0.hasPrefix(" ") }.map {
                String($0.split(separator: " ").first ?? "")
            }
            // A debug build adds the Debug menu, with the layout overlay and the graph inspector.
            #if DEBUG
                let expected = ["File", "Edit", "Mail", "Debug", "Help"]
            #else
                let expected = ["File", "Edit", "Mail", "Help"]
            #endif
            check.expect(titles == expected, "menus: \(titles)")
            check.expect(
                line(shown, "Exit").hasPrefix("Exit #"),
                "Exit has no shortcut: \(line(shown, "Exit"))")
            check.expect(line(shown, "Copy").hasPrefix("Copy\tCtrl+C"), "\(line(shown, "Copy"))")
            check.expect(line(shown, "About Test") != "", "About is in Help")
            check.expect(
                line(shown, "Send").hasPrefix("Send\tCtrl+Shift+D"), "\(line(shown, "Send"))")
            check.expect(line(shown, "Send").contains("(off)"), "nothing is selected")

            mailbox.selected = 3
            await check.waitFor("Send to be enabled") {
                !line(menu(window), "Send").contains("(off)")
            }
            if let send = identifier(menu(window), "Send") {
                spar_win_command(window.window.handle, send)
            }
            check.expect(mailbox.sent == 1, "choosing Send sent \(mailbox.sent)")

            // The shortcut, as WebView2 offers the key before handling it.
            let page = window.window.page
            let d = Win32MenuBar.virtualKey("d")
            let control = UInt32(SPAR_KEY_CONTROL)
            let shift = UInt32(SPAR_KEY_SHIFT)
            check.expect(page.onAccelerator?(d, control | shift) == true, "Ctrl+Shift+D is Send's")
            check.expect(mailbox.sent == 2, "the shortcut sent \(mailbox.sent)")
            check.expect(page.onAccelerator?(d, control) != true, "Ctrl+D is no command's")
            check.expect(
                page.onAccelerator?(Win32MenuBar.virtualKey("c"), control) != true,
                "the page handles Ctrl+C itself")

            if let hidden = identifier(menu(window), "Show Hidden") {
                spar_win_command(window.window.handle, hidden)
            }
            check.expect(mailbox.showsHidden, "the toggle flipped the model")
            await check.waitFor("the checkmark") {
                line(menu(window), "Show Hidden").contains("[x]")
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
            let choose = { (title: String) in
                if let item = identifier(menu(window), title) {
                    spar_win_command(window.window.handle, item)
                } else {
                    check.expect(false, "no \(title) item")
                }
            }

            choose("Select All")
            await check.waitFor("Select All") {
                await evaluate(page, "String(\(field).selectionEnd - \(field).selectionStart)")
                    == "3"
            }
            choose("Cut")
            await check.waitFor("Cut to empty the field") { await value() == "" }
            await waitToShow(window, "name: []", check)
            choose("Paste")
            await check.waitFor("Paste to put the name back") { await value() == "Ada" }
            await waitToShow(window, "name: [Ada]", check)
            choose("Undo")
            await check.waitFor("Undo to take the paste back") { await value() == "" }
            await waitToShow(window, "name: []", check)
            choose("Redo")
            await check.waitFor("Redo to paste again") { await value() == "Ada" }
            await waitToShow(window, "name: [Ada]", check)
            await closeAll(app, check)
        }
    }

    private struct Files: View {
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
            await closeAll(app, check)
        }
    }
#endif
