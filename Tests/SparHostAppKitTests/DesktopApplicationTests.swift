#if os(macOS)
    import AppKit
    import Observation
    import SparCore
    import Testing
    import WebKit

    @testable import SparHostAppKit
    @testable import SparNative

    @MainActor
    @Observable final class Library {
        var selection: Int?
        var archived: [Int] = []
        var showsHidden = false
        var created = 0
        var name = "Ada"
    }

    private struct LibraryCommands: Commands {
        let library: Library

        var body: some Commands {
            CommandMenu("Record") {
                Button("Archive\(library.selection.map { " \($0)" } ?? "")") {
                    if let selection = library.selection {
                        library.archived.append(selection)
                    }
                }
                .keyboardShortcut("e")
                .disabled(library.selection == nil)
                Divider()
                Toggle("Show Hidden", isOn: Bindable(library).showsHidden)
            }
            CommandGroup(after: .newItem) {
                Button("New Record") { library.created += 1 }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
        }
    }

    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)))
    struct MenuBarTests {
        private func submenu(_ bar: MenuBar, _ title: String) throws -> NSMenu {
            try #require(bar.menu.item(withTitle: title)?.submenu)
        }

        /// Waits for the menu bar to be built again after a model change.
        private func rebuilt(_ bar: MenuBar, after builds: Int) async throws {
            for _ in 0..<200 where bar.builds == builds {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(bar.builds > builds, "the menu bar was built again")
        }

        @Test func commandsAppearAmongTheStandardMenus() throws {
            let library = Library()
            let bar = MenuBar(
                appName: "Test", commandSources: [{ LibraryCommands(library: library) }])
            #expect(
                bar.menu.items.map(\.title) == ["Test", "File", "Edit", "Record", "Window"])

            let record = try submenu(bar, "Record")
            let archive = try #require(record.items.first)
            #expect(archive.title == "Archive")
            #expect(!archive.isEnabled, "nothing is selected")
            #expect(archive.keyEquivalent == "e")
            #expect(archive.keyEquivalentModifierMask == .command)
            #expect(record.items[1].isSeparatorItem)
            #expect(record.items[2].title == "Show Hidden")
            #expect(record.items[2].state == .off)

            let file = try submenu(bar, "File")
            #expect(file.items.map(\.title) == ["New Record", "", "Close"])
            #expect(file.items[0].keyEquivalentModifierMask == [.command, .shift])
            #expect(try submenu(bar, "Edit").items.map(\.title).contains("Paste"))
        }

        @Test func titlesAndEnabledStatesFollowTheModel() async throws {
            let library = Library()
            let bar = MenuBar(
                appName: "Test", commandSources: [{ LibraryCommands(library: library) }])
            let builds = bar.builds
            library.selection = 7
            try await rebuilt(bar, after: builds)
            let archive = try #require(try submenu(bar, "Record").items.first)
            #expect(archive.title == "Archive 7")
            #expect(archive.isEnabled)
        }

        @Test func performingAnItemRunsItsAction() async throws {
            // Menus dispatch through NSApp, which a real app always has.
            _ = NSApplication.shared
            let library = Library()
            library.selection = 3
            let bar = MenuBar(
                appName: "Test", commandSources: [{ LibraryCommands(library: library) }])
            let record = try submenu(bar, "Record")
            record.performActionForItem(at: 0)
            #expect(library.archived == [3])

            let builds = bar.builds
            record.performActionForItem(at: 2)
            #expect(library.showsHidden)
            try await rebuilt(bar, after: builds)
            #expect(try submenu(bar, "Record").items[2].state == .on, "the checkmark follows")

            try submenu(bar, "File").performActionForItem(at: 0)
            #expect(library.created == 1)
        }
    }

    // MARK: Windows

    private struct MainView: View {
        @Environment(\.openWindow) private var openWindow

        var body: some View {
            VStack {
                Text("main")
                Button("Open 9") { openWindow(value: 9) }
            }
        }
    }

    private struct LinksView: View {
        @Environment(\.openURL) private var openURL
        @State private var result = "none"

        var body: some View {
            VStack {
                Text("links \(result)")
                Button("Open help") { open("https://docs.example/help") }
                Button("Open mail") { open("mailto:help@docs.example") }
                Button("Open custom") { open("slack://open") }
                Button("Open missing file") {
                    open("file:///spar-no-such-file-\(UUID().uuidString)")
                }
                Link("Help link", destination: URL(string: "https://docs.example/help")!)
                Link("Custom link", destination: URL(string: "slack://open")!)
                Text(Self.link("Guide text link", "https://docs.example/guide"))
                (Text(Self.link("Note text link", "app://note/7")) + Text(" or ")
                    + Text(Self.link("Help text link", "app://help")))
                    .environment(
                        \.openURL,
                        OpenURLAction { url in
                            guard url.host == "help" else {
                                result = "handled \(url.absoluteString)"
                                return .handled
                            }
                            result = "passed on \(url.absoluteString)"
                            return .systemAction(URL(string: "https://docs.example/help")!)
                        })
            }
        }

        private static func link(_ title: String, _ address: String) -> AttributedString {
            var string = AttributedString(title)
            string.link = URL(string: address)
            return string
        }

        private func open(_ address: String) {
            Task { result = "\(await openURL(URL(string: address)!))" }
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
            WindowGroup("Record", id: "spar-test-record", for: Int.self) { id in RecordView(id: id)
            }
        }
    }

    private struct LinksScene: Scene {
        var body: some Scene {
            WindowGroup("Links", id: "spar-test-links") { LinksView() }
        }
    }

    private struct SplitScene: Scene {
        var body: some Scene {
            WindowGroup("Split", id: "spar-test-split") {
                NavigationSplitView {
                    Text("sidebar")
                } detail: {
                    Text("detail")
                }
            }
        }
    }

    private struct ReaderScene: Scene {
        var body: some Scene {
            WindowGroup("Reader", id: "spar-test-reader") {
                SizeReader { size in
                    Text("\(Int(size.width))×\(Int(size.height))")
                }
            }
        }
    }

    private struct SheetView: View {
        @State private var isPresented = false

        var body: some View {
            Button("Edit") { isPresented = true }
                .sheet(isPresented: $isPresented) {
                    Button("Inside") {}
                }
        }
    }

    private struct SheetScene: Scene {
        var body: some Scene {
            WindowGroup("Sheet", id: "spar-test-sheet") { SheetView() }
        }
    }

    private struct SizedScene: Scene {
        var body: some Scene {
            WindowGroup("Sized", id: "spar-test-sized") { Text("sized") }
                .defaultSize(width: 1280, height: 800)
            WindowGroup("Plain", id: "spar-test-plain") { Text("plain") }
        }
    }

    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)))
    struct DesktopWindowTests {
        private func run(_ host: DesktopHost, _ body: String) async throws -> Any? {
            try await host.webView.callAsyncJavaScriptBounded(
                body, arguments: [:], in: nil, contentWorld: .page)
        }

        private func waitFor(
            _ host: DesktopHost, _ expression: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            for _ in 0..<400 {
                let check = "try { return Boolean(\(expression)); } catch { return false; }"
                if try await run(host, check) as? Bool == true {
                    return
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out waiting for \(expression)", sourceLocation: sourceLocation)
        }

        private func shows(_ text: String) -> String {
            "document.getElementById('app').innerText.includes('\(text)')"
        }

        private func click(_ host: DesktopHost, _ title: String) async throws {
            _ = try await run(
                host,
                """
                [...document.querySelectorAll('button')].find((b) => b.textContent.trim() === '\(title)').click();
                """)
        }

        @Test func groupsOpenWindowsAndValuesFindTheirWindow() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: Records())
            let main = try #require(app.openInitialWindow())
            #expect(main.window.title == "Main")
            try await waitFor(main.host, shows("main"))

            let five = try #require(app.open(id: nil, value: 5))
            #expect(five.window.title == "Record")
            try await waitFor(five.host, shows("record 5"))
            #expect(app.open(id: nil, value: 5) === five, "the same value finds the same window")
            #expect(app.windows.count == 2)
            five.close()
            #expect(app.windows.count == 1)
        }

        @Test func viewsOpenAndCloseWindowsThroughTheirEnvironment() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: Records())
            let main = try #require(app.openInitialWindow())
            try await waitFor(main.host, shows("Open 9"))
            try await click(main.host, "Open 9")
            let nine = try #require(app.windows.first { $0.value == AnyHashable(9) })
            try await waitFor(nine.host, shows("record 9"))
            try await click(nine.host, "Close")
            for _ in 0..<100 where app.windows.count > 1 {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(app.windows.map(\.groupID) == ["spar-test-main"])
        }

        @Test func viewsOpenURLsThroughTheSystemUnderTheSchemePolicy() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: LinksScene())
            var opened: [URL] = []
            app.openURL.launch = {
                opened.append($0)
                return true
            }
            let main = try #require(app.openInitialWindow())
            try await waitFor(main.host, shows("links none"))
            try await click(main.host, "Open help")
            try await waitFor(main.host, shows("links true"))
            try await click(main.host, "Open custom")
            try await waitFor(main.host, shows("links false"))
            try await click(main.host, "Open mail")
            try await waitFor(main.host, shows("links true"))
            try await click(main.host, "Open missing file")
            try await waitFor(main.host, shows("links false"))
            #expect(
                opened.map(\.absoluteString) == [
                    "https://docs.example/help", "mailto:help@docs.example",
                ])
        }

        @Test func aLinkOpensInTheBrowserThroughTheSystemAndTheWindowStays() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: LinksScene())
            var opened: [URL] = []
            app.openURL.launch = {
                opened.append($0)
                return true
            }
            let main = try #require(app.openInitialWindow())
            try await waitFor(main.host, shows("links none"))
            let anchor = "[...document.querySelectorAll('a')].find((a) => a.textContent.trim() === "
            // A plain click, then a Command click on the same link.
            _ = try await run(main.host, "\(anchor)'Help link').click();")
            for _ in 0..<400 where opened.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            _ = try await run(
                main.host,
                """
                \(anchor)'Help link').dispatchEvent(new MouseEvent('click', {
                  bubbles: true, cancelable: true, metaKey: true, view: window }));
                """)
            for _ in 0..<400 where opened.count < 2 {
                try await Task.sleep(for: .milliseconds(10))
            }
            // A link to a scheme the page can't open has no address, so a click does nothing.
            _ = try await run(main.host, "\(anchor)'Custom link').click();")
            try await Task.sleep(for: .milliseconds(300))
            #expect(
                opened.map(\.absoluteString) == [
                    "https://docs.example/help", "https://docs.example/help",
                ])
            #expect(main.host.blockedNavigations.isEmpty)
            #expect(main.host.webView.url?.scheme == "app")
            try await waitFor(main.host, shows("links none"))
        }

        @Test func linksInTextOpenNativelyOrGoToTheAppsActionAndTheWindowStays() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: LinksScene())
            var opened: [URL] = []
            app.openURL.launch = {
                opened.append($0)
                return true
            }
            let main = try #require(app.openInitialWindow())
            try await waitFor(main.host, shows("links none"))
            let anchor = "[...document.querySelectorAll('a')].find((a) => a.textContent.trim() === "
            // Under the platform's action, a web link opens as a Link does.
            _ = try await run(main.host, "\(anchor)'Guide text link').click();")
            for _ in 0..<400 where opened.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            // Under the app's own, the app decides: it opens one itself and passes one on.
            _ = try await run(main.host, "\(anchor)'Note text link').click();")
            try await waitFor(main.host, shows("links handled app://note/7"))
            _ = try await run(main.host, "\(anchor)'Help text link').click();")
            try await waitFor(main.host, shows("links passed on app://help"))
            for _ in 0..<400 where opened.count < 2 {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(
                opened.map(\.absoluteString) == [
                    "https://docs.example/guide", "https://docs.example/help",
                ])
            #expect(main.host.blockedNavigations.isEmpty)
            #expect(main.host.webView.url?.scheme == "app")
        }

        @Test func aGroupsWindowReopensWhereItWas() throws {
            let name = DesktopWindow.autosaveName(for: "spar-test-main")
            defer { UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(name)") }
            let first = DesktopApplication(name: "Test", showsWindows: false, scene: Records())
            let window = try #require(first.openInitialWindow())
            #expect(window.window.frameAutosaveName == name)
            let frame = NSRect(x: 120, y: 140, width: 700, height: 500)
            window.window.setFrame(frame, display: false)
            window.close()

            let second = DesktopApplication(name: "Test", showsWindows: false, scene: Records())
            let reopened = try #require(second.openInitialWindow())
            #expect(reopened.window.frame == frame)
        }

        @Test func theTitleBarIsUnifiedAndThePageStartsBelowIt() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: Records())
            let main = try #require(app.openInitialWindow())
            #expect(main.window.styleMask.contains(.fullSizeContentView))
            #expect(main.window.titlebarAppearsTransparent)
            #expect(main.window.toolbarStyle == .unified)
            let titleBar = main.window.frame.height - main.window.contentLayoutRect.height
            #expect(titleBar > 0)
            try await waitFor(main.host, shows("main"))
            let inset =
                try await run(
                    main.host,
                    "return getComputedStyle(document.getElementById('app')).paddingTop;")
                as? String
            #expect(inset == "\(Int(titleBar))px")
        }

        @Test func aWindowOpensAtItsGroupsDefaultSizeOrTheStandardOne() throws {
            // Nothing saved from an earlier run, so each opens at its default size.
            for id in ["spar-test-sized", "spar-test-plain"] {
                NSWindow.removeFrame(usingName: DesktopWindow.autosaveName(for: id))
            }
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: SizedScene())
            let sized = try #require(app.open(id: "spar-test-sized", value: nil))
            #expect(sized.window.contentView?.frame.size == NSSize(width: 1280, height: 800))
            let plain = try #require(app.open(id: "spar-test-plain", value: nil))
            #expect(plain.window.contentView?.frame.size == NSSize(width: 1000, height: 720))
        }

        @Test func theTitleBarMovesTheWindowAndThePageBelowItTakesClicks() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: Records())
            let main = try #require(app.openInitialWindow())
            try await waitFor(main.host, shows("main"))
            let content = try #require(main.window.contentView)
            let titleBar = main.window.frame.height - main.window.contentLayoutRect.height
            // The page runs under the title bar; a press in the bar's strip must reach a view
            // that lets AppKit move the window, as a title bar does, not the web view.
            let inBar = NSPoint(x: content.bounds.midX, y: content.bounds.maxY - titleBar / 2)
            let barView = try #require(content.hitTest(inBar))
            #expect(barView.mouseDownCanMoveWindow, "\(type(of: barView)) takes the title bar")
            #expect(!(barView is WKWebView))
            // Below the bar, the page takes the press.
            let inPage = NSPoint(x: content.bounds.midX, y: content.bounds.maxY - titleBar - 20)
            let pageView = try #require(content.hitTest(inPage))
            #expect(pageView === main.host.webView || pageView.isDescendant(of: main.host.webView))
        }

        @Test func aSheetIsAModalDialogThatEscapeCloses() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: SheetScene())
            let main = try #require(app.openInitialWindow())
            try await waitFor(main.host, shows("Edit"))
            try await click(main.host, "Edit")
            try await waitFor(main.host, "document.querySelector('dialog:modal')")
            try await waitFor(main.host, "document.activeElement?.textContent.trim() === 'Inside'")
            let titleBar = Int(main.window.frame.height - main.window.contentLayoutRect.height)
            let top =
                try await run(
                    main.host,
                    "return getComputedStyle(document.querySelector('dialog')).marginTop;")
                as? String
            #expect(top == "\(titleBar)px", "the sheet comes down from below the title bar")

            _ = try await run(
                main.host,
                """
                document.activeElement.dispatchEvent(
                  new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));
                """)
            try await waitFor(main.host, "document.querySelector('dialog') === null")
            try await waitFor(main.host, "document.activeElement?.textContent.trim() === 'Edit'")
        }

        @Test func aSplitViewsSidebarShowsTheWindowsVibrancy() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: SplitScene())
            let main = try #require(app.openInitialWindow())
            let vibrancy = try #require(main.window.contentView as? NSVisualEffectView)
            #expect(vibrancy.material == .sidebar)
            #expect(vibrancy.blendingMode == .behindWindow)
            #expect(main.host.webView.superview === vibrancy)
            #expect(
                main.window.frame.size.width == 1000, "installing the views kept the window's size")
            #expect(main.host.webView.frame.size == vibrancy.bounds.size)
            #expect(main.host.webView.value(forKey: "drawsBackground") as? Bool == false)
            #expect(!main.host.reports.contains { $0.level == .warning })

            try await waitFor(main.host, shows("detail"))
            let titleBar = Int(main.window.frame.height - main.window.contentLayoutRect.height)
            let styles =
                try await run(
                    main.host,
                    """
                    const read = (element) => {
                      const style = getComputedStyle(element);
                      return style.backgroundColor + "|" + style.borderTopWidth;
                    };
                    return [
                      read(document.documentElement), read(document.body),
                      read(document.getElementById('app')),
                      read(document.querySelector('.spar-split-sidebar')),
                      read(document.querySelector('.spar-split-detail')),
                    ];
                    """) as? [String]
            let clear = "rgba(0, 0, 0, 0)"
            #expect(styles?[0] == "\(clear)|0px", "the page is clear")
            #expect(styles?[1] == "\(clear)|0px")
            #expect(styles?[2] == "\(clear)|0px", "the app runs up under the title bar")
            #expect(styles?[3] == "\(clear)|\(titleBar)px", "the sidebar is clear")
            let detail = try #require(styles?[4].split(separator: "|"))
            #expect(detail.first.map(String.init) != clear, "the detail is opaque")
            #expect(detail.last.map(String.init) == "\(titleBar)px")
        }
    }

    // MARK: Editing commands

    private struct NameField: View {
        let library: Library

        var body: some View {
            TextField("Name", text: Bindable(library).name)
        }
    }

    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)))
    struct EditingCommandTests {
        private func run(_ host: DesktopHost, _ body: String) async throws -> Any? {
            try await host.webView.callAsyncJavaScriptBounded(
                body, arguments: [:], in: nil, contentWorld: .page)
        }

        private func value(_ host: DesktopHost) async throws -> String? {
            try await run(host, "return document.querySelector('input')?.value ?? null;") as? String
        }

        private func send(_ action: String, to host: DesktopHost) {
            NSApplication.shared.sendAction(Selector(action), to: host.webView, from: nil)
        }

        /// Whether `condition` holds within five seconds. An editing command reaches the page,
        /// the pasteboard and Swift asynchronously, and on a busy machine slowly.
        private func eventually(_ condition: () async throws -> Bool) async throws -> Bool {
            for _ in 0..<500 {
                if try await condition() {
                    return true
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            return false
        }

        @Test func theEditMenusCommandsWorkInTextFields() async throws {
            let pasteboard = NSPasteboard.general
            let saved = pasteboard.pasteboardItems?.map { item in
                item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) {
                    $0[$1] = item.data(forType: $1)
                }
            }
            defer {
                pasteboard.clearContents()
                for item in saved ?? [] {
                    let restored = NSPasteboardItem()
                    for (type, data) in item {
                        restored.setData(data, forType: type)
                    }
                    pasteboard.writeObjects([restored])
                }
            }

            let library = Library()
            let host = DesktopHost { NameField(library: library) }
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host.webView
            host.load()
            try #require(try await eventually { try await value(host) == "Ada" }, "the field")
            window.makeFirstResponder(host.webView)
            _ = try await run(host, "document.querySelector('input').focus();")

            pasteboard.clearContents()
            send("selectAll:", to: host)
            send("copy:", to: host)
            #expect(try await eventually { pasteboard.string(forType: .string) == "Ada" }, "copy")

            send("selectAll:", to: host)
            send("cut:", to: host)
            #expect(try await eventually { try await value(host) == "" }, "cut")
            #expect(try await eventually { library.name == "" }, "the binding follows a cut")

            pasteboard.clearContents()
            pasteboard.setString("Grace", forType: .string)
            send("paste:", to: host)
            #expect(try await eventually { try await value(host) == "Grace" }, "paste")
            #expect(try await eventually { library.name == "Grace" }, "the binding follows a paste")

            // Undo isn't the web view's: the responder chain carries it up to the window, which
            // holds the undo manager WebKit registers its edits with.
            NSApplication.shared.sendAction(Selector(("undo:")), to: window, from: nil)
            #expect(try await eventually { try await value(host) == "" }, "undo")
            #expect(try await eventually { library.name == "" }, "the binding follows an undo")
            window.close()
        }
    }
#endif

#if os(macOS)
    // MARK: Focused values

    private struct DocumentNameKey: FocusedValueKey { typealias Value = String }

    extension FocusedValues {
        fileprivate var documentName: String? {
            get { self[DocumentNameKey.self] }
            set { self[DocumentNameKey.self] = newValue }
        }
    }

    private struct DocumentView: View {
        let name: String
        @State private var isOpen = true

        var body: some View {
            VStack {
                if isOpen {
                    Text("editing \(name)").focusedSceneValue(\.documentName, name)
                }
                Button("Close document") { isOpen = false }
            }
        }
    }

    private struct DocumentCommands: Commands {
        @FocusedValue(\.documentName) var name

        var body: some Commands {
            CommandMenu("Document") {
                Button("Save\(name.map { " \($0)" } ?? "")") {}.disabled(name == nil)
            }
        }
    }

    private struct Documents: Scene {
        var body: some Scene {
            WindowGroup("Document", id: "spar-test-document", for: String.self) { name in
                DocumentView(name: name)
            }
            .commands { DocumentCommands() }
        }
    }

    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)))
    struct FocusedValueMenuTests {
        private func save(_ app: DesktopApplication) -> NSMenuItem? {
            app.menuBar.menu.item(withTitle: "Document")?.submenu?.items.first
        }

        /// Waits for the Save command to read `title`, enabled or not.
        private func waitForSave(
            _ app: DesktopApplication, _ title: String, enabled: Bool,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            for _ in 0..<400 {
                if save(app)?.title == title, save(app)?.isEnabled == enabled {
                    return
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record(
                "Save reads \(save(app)?.title ?? "nothing"), enabled: \(save(app)?.isEnabled ?? false)",
                sourceLocation: sourceLocation)
        }

        private func becomeKey(_ window: DesktopWindow) {
            window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        }

        private func resignKey(_ window: DesktopWindow) {
            window.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        }

        @Test func commandsFollowTheKeyWindowsValues() async throws {
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: Documents())
            try await waitForSave(app, "Save", enabled: false)
            let first = try #require(app.open(id: nil, value: "Budget"))
            let second = try #require(app.open(id: nil, value: "Plan"))

            becomeKey(first)
            try await waitForSave(app, "Save Budget", enabled: true)

            resignKey(first)
            becomeKey(second)
            try await waitForSave(app, "Save Plan", enabled: true)

            // The view publishing the value goes, and its value with it.
            _ = try await second.host.webView.callAsyncJavaScriptBounded(
                """
                for (let i = 0; i < 200 && !document.querySelector('button'); i++) {
                  await new Promise((resolve) => setTimeout(resolve, 10));
                }
                document.querySelector('button').click();
                """, arguments: [:], in: nil, contentWorld: .page)
            try await waitForSave(app, "Save", enabled: false)

            resignKey(second)
            becomeKey(first)
            try await waitForSave(app, "Save Budget", enabled: true)
            first.close()
            try await waitForSave(app, "Save", enabled: false)
        }
    }
#endif

#if os(macOS)
    // MARK: Navigation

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

    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)))
    struct NavigationMenuTests {
        private func goItem(_ app: DesktopApplication, _ title: String) -> NSMenuItem? {
            app.menuBar.menu.item(withTitle: "Go")?.submenu?.item(withTitle: title)
        }

        private func waitUntil(
            _ condition: () -> Bool, _ what: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            for _ in 0..<400 where !condition() {
                try await Task.sleep(for: .milliseconds(10))
            }
            if !condition() {
                Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
            }
        }

        @Test func aSizeReaderGetsItsSizeAndTheDebugMenuShowsTheLayoutOverlay() async throws {
            _ = NSApplication.shared
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: ReaderScene())
            let window = try #require(app.openInitialWindow())
            window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
            let run = { (script: String) in
                try await window.host.webView.callAsyncJavaScriptBounded(
                    script, arguments: [:], in: nil, contentWorld: .page)
            }
            // The reader fills the window's content, so its width is the window's.
            let width = Int(window.window.contentLayoutRect.width)
            var shown = ""
            for _ in 0..<400 where !shown.hasPrefix("\(width)×") {
                shown =
                    try await run("return document.getElementById('app')?.innerText ?? '';")
                    as? String
                    ?? ""
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(shown.hasPrefix("\(width)×"))

            let debug = try #require(app.menuBar.menu.item(withTitle: "Debug")?.submenu)
            let item = try #require(debug.item(withTitle: "Show Layout"))
            #expect(item.keyEquivalent == "l")
            #expect(item.keyEquivalentModifierMask == [.control, .option, .command])
            #expect(item.state == .off)
            debug.performActionForItem(at: 0)
            try await waitUntil({ window.host.layoutOverlay?.isShown == true }, "the overlay")
            var overlays = 0
            for _ in 0..<400 where overlays == 0 {
                overlays =
                    try await run(
                        "return document.querySelectorAll('.spar-layout-overlay').length;")
                    as? Int ?? 0
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(overlays == 1)
            try await waitUntil(
                { app.menuBar.menu.item(withTitle: "Debug")?.submenu?.items.first?.state == .on },
                "the checkmark")

            #if DEBUG
                // The graph inspector, from the same menu, built again since the checkmark changed:
                // its panel loads its plugin renderer.
                let rebuilt = try #require(app.menuBar.menu.item(withTitle: "Debug")?.submenu)
                let inspector = try #require(rebuilt.item(withTitle: "Show Graph Inspector"))
                #expect(inspector.keyEquivalent == "i")
                #expect(inspector.keyEquivalentModifierMask == [.control, .option, .command])
                rebuilt.performActionForItem(at: 1)
                try await waitUntil(
                    { window.host.graphInspector?.isShown == true }, "the inspector")
                var heading = ""
                for _ in 0..<400 where heading.isEmpty {
                    heading =
                        try await run(
                            "return document.querySelector('spar-devtools-inspector h2')?.textContent ?? '';"
                        ) as? String ?? ""
                    try await Task.sleep(for: .milliseconds(10))
                }
                #expect(heading == "Graph inspector")
            #endif
            window.close()
        }

        @Test func theGoMenuAndTheWindowTitleFollowTheStack() async throws {
            _ = NSApplication.shared
            let app = DesktopApplication(name: "Test", showsWindows: false, scene: PlacesScene())
            let window = try #require(app.openInitialWindow())
            window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
            try await waitUntil({ goItem(app, "Back") != nil }, "the Go menu")
            #expect(goItem(app, "Back")?.isEnabled == false)
            #expect(goItem(app, "Back")?.keyEquivalent == "[")
            try await waitUntil({ window.window.title == "Places" }, "the root's title")

            // The title comes from the view graph, which can be ready before the page shows the
            // link; clicking before then would find nothing.
            var shown = false
            for _ in 0..<400 where !shown {
                shown =
                    try await window.host.webView.callAsyncJavaScriptBounded(
                        "return [...document.querySelectorAll('button')].some((b) => b.textContent.trim() === 'Open 4');",
                        arguments: [:], in: nil, contentWorld: .page) as? Bool == true
                if !shown {
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
            #expect(shown, "the page shows the link")
            _ = try await window.host.webView.callAsyncJavaScriptBounded(
                "[...document.querySelectorAll('button')].find((b) => b.textContent.trim() === 'Open 4').click();",
                arguments: [:], in: nil, contentWorld: .page)
            try await waitUntil({ goItem(app, "Back")?.isEnabled == true }, "Back to be enabled")
            try await waitUntil({ window.window.title == "Detail 4" }, "the pushed screen's title")

            let go = try #require(app.menuBar.menu.item(withTitle: "Go")?.submenu)
            go.performActionForItem(at: 0)
            try await waitUntil({ window.window.title == "Places" }, "Back to show the root")
            try await waitUntil(
                { goItem(app, "Forward")?.isEnabled == true }, "Forward to be enabled")
            window.close()
        }
    }
#endif
