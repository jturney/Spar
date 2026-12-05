#if os(Linux)
    import CGtk
    import Foundation
    import SparCore
    import SparRuntime
    import Testing

    @testable import SparHostGTK
    @testable import SparNative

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

    private struct Records: Scene {
        var body: some Scene {
            WindowGroup("Main", id: "spar-test-main") { MainView() }
            WindowGroup("Record", id: "spar-test-record", for: Int.self) { id in
                RecordView(id: id)
            }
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

    private struct PlacesScene: Scene {
        var body: some Scene {
            WindowGroup("Atlas", id: "spar-test-places") { Places() }
        }
    }

    private struct SizedScene: Scene {
        var body: some Scene {
            WindowGroup("Sized", id: "spar-test-sized") { Text("sized") }
                .defaultSize(width: 1280, height: 800)
        }
    }

    /// An app's windows on GTK: groups, values, the window environment, titles, and sizes.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(2)))
    struct GtkWindowTests {
        private let application: UnsafeMutableRawPointer
        private let placementsFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("spar-windows-\(UUID().uuidString).json")

        init() throws {
            GtkMainThread.start()
            application = try #require(
                spar_application_new("dev.spar.tests.windows\(UInt32.random(in: 0...UInt32.max))"))
            #expect(spar_application_register(application) != 0, "the session bus is missing")
        }

        private func app(_ scene: any Scene) -> GtkDesktopApplication {
            GtkDesktopApplication(
                name: "Test", application: application,
                placements: WindowPlacements(file: placementsFile),
                scene: scene)
        }

        /// Runs GTK's events until `condition` holds, or fails after `seconds`.
        private func pump(
            _ what: String, seconds: Double = 30, sourceLocation: SourceLocation = #_sourceLocation,
            until condition: () async -> Bool
        ) async {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                GtkMainThread.iterate("waiting for \(what.prefix(100))")
                if await condition() {
                    return
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        private func evaluate(_ page: GtkPage, _ script: String) async -> String? {
            var result: String??
            page.evaluate(script) { result = .some($0) }
            await pump("the script \(script)", seconds: 10) { result != nil }
            return result ?? nil
        }

        private func waitFor(
            _ window: GtkDesktopWindow, toShow text: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async {
            await pump("the page to show \(text)", sourceLocation: sourceLocation) {
                await evaluate(window.window.page, "document.body.innerText")?.contains(text)
                    == true
            }
        }

        private func click(_ window: GtkDesktopWindow, _ title: String) async {
            _ = await evaluate(
                window.window.page,
                "[...document.querySelectorAll('button, a')].find((b) => b.innerText.trim() === '\(title)').click(); 'ok'"
            )
        }

        /// The titles of the menus the window's menu bar shows, which the application's menu bar
        /// is a section of.
        private func shownMenus(_ window: GtkDesktopWindow) -> [String] {
            guard let model = spar_window_shown_menubar(window.window.widget) else { return [] }
            var titles: [String] = []
            func collect(_ model: UnsafeMutableRawPointer) {
                for index in 0..<spar_menu_model_count(model) {
                    if let section = spar_menu_model_link(model, index, "section") {
                        collect(section)
                        spar_object_unref(section)
                    } else if let label = spar_menu_model_string(model, index, "label") {
                        titles.append(String(cString: label))
                        g_free(label)
                    }
                }
            }
            collect(model)
            return titles
        }

        private func closeAll(_ app: GtkDesktopApplication) async {
            for window in app.windows {
                window.window.close()
            }
            await pump("every window to close") { app.windows.isEmpty }
        }

        @Test func groupsOpenWindowsAndValuesFindTheirWindow() async throws {
            let app = app(Records())
            let main = try #require(app.openInitialWindow())
            #expect(main.window.title == "Main")
            await waitFor(main, toShow: "main")

            let five = try #require(app.open(id: nil, value: 5))
            #expect(five.window.title == "Record")
            await waitFor(five, toShow: "record 5")
            #expect(app.open(id: nil, value: 5) === five, "the same value finds the same window")
            #expect(app.windows.count == 2)
            five.close()
            await pump("the record's window to close") { app.windows.count == 1 }
            #expect(app.windows.first === main)
            await closeAll(app)
        }

        @Test func viewsOpenAndCloseWindowsThroughTheirEnvironment() async throws {
            let app = app(Records())
            let main = try #require(app.openInitialWindow())
            await waitFor(main, toShow: "Open 9")
            await click(main, "Open 9")
            await pump("the record's window") { app.windows.count == 2 }
            let nine = try #require(app.windows.first { $0.value == AnyHashable(9) })
            await waitFor(nine, toShow: "record 9")
            await click(nine, "Close")
            await pump("the record's window to close") { app.windows.count == 1 }
            #expect(app.windows.map(\.groupID) == ["spar-test-main"])
            await closeAll(app)
        }

        @Test func aWindowOpensAtItsGroupsDefaultSizeUntilOneIsSaved() async throws {
            defer { try? FileManager.default.removeItem(at: placementsFile) }
            let first = app(SizedScene())
            let window = try #require(first.openInitialWindow())
            #expect(window.window.savedPlacement == SavedWindowPlacement(width: 1280, height: 800))
            window.window.resize(width: 900, height: 600)
            window.close()
            await pump("the window to close") { first.windows.isEmpty }

            // The size the user left it at wins over the default.
            let second = app(SizedScene())
            let reopened = try #require(second.openInitialWindow())
            #expect(reopened.window.savedPlacement == SavedWindowPlacement(width: 900, height: 600))
            await closeAll(second)
        }

        @Test func aGroupsFirstWindowReopensAtItsSize() async throws {
            defer { try? FileManager.default.removeItem(at: placementsFile) }
            let first = app(Records())
            let window = try #require(first.openInitialWindow())
            #expect(window.window.savedPlacement == GtkAppWindow.defaultSize, "nothing saved yet")
            window.window.resize(width: 700, height: 500)
            let five = try #require(first.open(id: nil, value: 5))
            five.window.resize(width: 300, height: 200)
            five.close()
            window.close()
            await pump("the windows to close") { first.windows.isEmpty }
            #expect(
                WindowPlacements(file: placementsFile)["spar-test-main"]
                    == SavedWindowPlacement(width: 700, height: 500))
            #expect(
                WindowPlacements(file: placementsFile)["spar-test-record"]
                    == SavedWindowPlacement(width: 300, height: 200),
                "a value group's first window saves its size too")

            let second = app(Records())
            let reopened = try #require(second.openInitialWindow())
            #expect(reopened.window.savedPlacement == SavedWindowPlacement(width: 700, height: 500))
            let other = try #require(second.open(id: "spar-test-main", value: nil))
            #expect(
                other.window.savedPlacement == GtkAppWindow.defaultSize, "only the first restores")
            await closeAll(second)
        }

        private func take(_ raw: UnsafeMutablePointer<CChar>?) -> String? {
            guard let raw else { return nil }
            defer { g_free(raw) }
            return String(cString: raw)
        }

        /// The file chooser a dialog shows, once it's on screen.
        private func chooser() async throws -> UnsafeMutableRawPointer {
            var found: UnsafeMutableRawPointer?
            await pump("the file chooser") {
                found = spar_test_file_chooser()
                return found != nil
            }
            return try #require(found)
        }

        @Test func openAndSaveDialogsAnswerTheViewThatAsked() async throws {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-dialogs-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let budget = folder.appendingPathComponent("budget.json")
            try Data("{}".utf8).write(to: budget)

            let app = app(FilesScene())
            let window = try #require(app.openInitialWindow())
            await waitFor(window, toShow: "chosen: nothing")

            // Open: the chooser allows only the asked types, and answers with the chosen file.
            await click(window, "Open")
            var open = try await chooser()
            #expect(take(spar_test_chooser_filter_name(open)) == "*.json")
            spar_test_chooser_select(open, budget.path)
            await pump("the chooser to select the file") {
                take(spar_test_chooser_path(open)) == budget.path
            }
            spar_test_chooser_respond(open, 1)
            await waitFor(window, toShow: "chosen: \(budget.path)")

            // Cancelling answers with nothing.
            await click(window, "Open")
            open = try await chooser()
            spar_test_chooser_respond(open, 0)
            await waitFor(window, toShow: "chosen: none")

            // Save: the chooser suggests the name, and answers with where the user chose.
            await click(window, "Save")
            let save = try await chooser()
            #expect(take(spar_test_chooser_current_name(save)) == "Budget.json")
            spar_test_chooser_save_as(save, folder.path, "March.json")
            spar_test_chooser_respond(save, 1)
            await waitFor(
                window, toShow: "chosen: \(folder.appendingPathComponent("March.json").path)")

            // The files themselves: the chosen file's contents, and a file written in pieces.
            await click(window, "Read")
            let read = try await chooser()
            spar_test_chooser_select(read, budget.path)
            await pump("the chooser to select the file") {
                take(spar_test_chooser_path(read)) == budget.path
            }
            spar_test_chooser_respond(read, 1)
            await waitFor(window, toShow: "chosen: read budget.json: {}")
            await click(window, "Write")
            let write = try await chooser()
            spar_test_chooser_save_as(write, folder.path, "April.json")
            spar_test_chooser_respond(write, 1)
            await waitFor(window, toShow: "chosen: wrote April.json")
            #expect(
                try Data(contentsOf: folder.appendingPathComponent("April.json"))
                    == Data(#"{"a":1}"#.utf8))
            await closeAll(app)
        }

        @Test func theEditMenuWorksInTextFieldsAndTheBindingFollows() async throws {
            let app = app(NameScene())
            let window = try #require(app.openInitialWindow())
            await waitFor(window, toShow: "name: []")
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
            await waitFor(window, toShow: "name: [Ada]")
            let value = { await evaluate(page, "\(field).value") }

            // The menu's actions, as choosing them or pressing their shortcuts runs them.
            spar_application_activate_action(application, "select-all")
            await pump("Select All") {
                await evaluate(page, "String(\(field).selectionEnd - \(field).selectionStart)")
                    == "3"
            }
            spar_application_activate_action(application, "cut")
            await pump("Cut to empty the field") { await value() == "" }
            await waitFor(window, toShow: "name: []")
            spar_application_activate_action(application, "paste")
            await pump("Paste to put the name back") { await value() == "Ada" }
            await waitFor(window, toShow: "name: [Ada]")
            spar_application_activate_action(application, "undo")
            await pump("Undo to take the paste back") { await value() == "" }
            await waitFor(window, toShow: "name: []")
            spar_application_activate_action(application, "redo")
            await pump("Redo to paste again") { await value() == "Ada" }
            await waitFor(window, toShow: "name: [Ada]")
            await closeAll(app)
        }

        @Test func theTitleAndTheGoMenuFollowTheStack() async throws {
            let app = app(PlacesScene())
            let window = try #require(app.openInitialWindow())
            await pump("the root's title") { window.window.title == "Places" }
            #expect(app.keyWindow.store === window.window.focusedValues)
            // The title comes from the view graph, which can be ready before the page shows the
            // link; clicking before then would find nothing.
            await waitFor(window, toShow: "Open 4")
            // The window's bar, not only the application's model, has Go, and Debug in a debug
            // build: the window shows a bar made before it was key.
            #if DEBUG
                let expected = ["File", "Edit", "Go", "Debug", "Help"]
            #else
                let expected = ["File", "Edit", "Go", "Help"]
            #endif
            await pump("the window's menu bar to have Go") { shownMenus(window) == expected }
            #expect(shownMenus(window) == expected)
            await click(window, "Open 4")
            await pump("the pushed screen's title") { window.window.title == "Detail 4" }
            await pump("Back to be enabled") {
                app.keyWindow.history?.canGoBack == true
            }
            app.keyWindow.history?.back()
            await pump("Back to show the root") { window.window.title == "Places" }
            await closeAll(app)
            #expect(app.keyWindow.store == nil, "no window, no key window")
        }
    }
#endif
