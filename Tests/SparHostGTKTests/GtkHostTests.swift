#if os(Linux)
    import CGtk
    import Foundation
    import SparCore
    import SparForms
    import SparRuntime
    import Testing

    @testable import SparHostGTK
    @testable import SparNative

    private struct Counter: View {
        @State private var count = 0

        var body: some View {
            VStack {
                Text("Count: \(count)")
                Button("Increment") { count += 1 }
            }
        }
    }

    /// FormDemo's pieces, in a view of the test's own: linking an example's executable target
    /// into the tests would bring its `@main` too, which on Linux starts GTK's main loop.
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

    /// Drives a real WebKitGTK web view in a GTK window, under a virtual display in CI. The test
    /// runner owns the main thread's loop here, so the tests pump GTK's events while they wait.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(2)))
    struct GtkHostTests {
        init() {
            GtkMainThread.start()
        }

        /// Runs GTK's events until `condition` holds, or fails after `seconds`.
        private func pump(
            _ what: String, seconds: Double = 30, sourceLocation: SourceLocation = #_sourceLocation,
            until condition: () async -> Bool
        ) async {
            let deadline = Date().addingTimeInterval(seconds)
            HangWatch.beat("waiting for \(what.prefix(120))")
            while Date() < deadline {
                HangWatch.beat()
                // A bounded number of events per pass: while the page animates, GTK always has
                // another, and an unbounded loop would never get back to the condition.
                GtkMainThread.iterate("waiting for \(what.prefix(100))")
                if await condition() {
                    return
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        /// Runs a script in the page and returns its result as text.
        private func evaluate(_ page: GtkPage, _ script: String) async -> String? {
            var result: String??
            page.evaluate(script) { result = .some($0) }
            await pump("the script \(script)", seconds: 10) { result != nil }
            return result ?? nil
        }

        @Test func aPageRendersItsViewAndAnswersClicks() async throws {
            let window = GtkAppWindow(
                application: nil, title: "Counter", plugins: [], root: Counter())
            defer { window.close() }
            let page = window.page
            await pump("the first render") {
                await evaluate(page, "document.body.innerText")?.contains("Count: 0") == true
            }
            _ = await evaluate(
                page,
                "[...document.querySelectorAll('button')].find((b) => b.innerText.trim() === 'Increment').click(); 'ok'"
            )
            await pump("the click's update") {
                await evaluate(page, "document.body.innerText")?.contains("Count: 1") == true
            }
            #expect(
                page.server.reports.filter { $0.level != .debug }.isEmpty, "\(page.server.reports)")
        }

        /// Opens a window showing `root`, waits for its first render, and returns it.
        private func open(
            _ root: any View, plugins: [any FrameworkPlugin.Type] = [], showing text: String
        ) async -> GtkAppWindow {
            HangWatch.start()
            HangWatch.beat("opening a window")
            let window = GtkAppWindow(application: nil, title: "Test", plugins: plugins, root: root)
            HangWatch.beat("the window is open")
            await pump("the first render") {
                await evaluate(window.page, "document.body.innerText")?.contains(text) == true
            }
            return window
        }

        @Test func aFormTakesTypingTogglesListsSheetsAndItsPluginsFields() async throws {
            let window = await open(Profile(), plugins: [FormsPlugin.self], showing: "Profile")
            defer {
                HangWatch.beat("closing the window")
                window.close()
                HangWatch.beat("the window is closed")
            }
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
            await pump("the greeting") { await text().contains("Hello, Ada!") }

            _ = await evaluate(page, "document.querySelector('[role=switch]').click(); 'ok'")
            await pump("the toggle's content") {
                await text().contains("You'll get a summary every month.")
            }

            let click = { (label: String) in
                _ = await evaluate(
                    page,
                    "[...document.querySelectorAll('button')].find((b) => b.innerText.trim() === '\(label)').click(); 'ok'"
                )
            }
            await click("Add item")
            await click("Add item")
            await pump("two items") {
                let shown = await text()
                return shown.contains("Item 1") && shown.contains("Item 2")
            }

            // The Forms plugin's renderer loads from app://spar/plugins/ and defines its fields.
            await pump("the Forms plugin's fields") {
                await evaluate(
                    page, "String(customElements.get('spar-forms-number') !== undefined)")
                    == "true"
            }

            await click("Edit name…")
            await pump("the sheet") {
                await evaluate(page, "String(document.querySelector('dialog[open]') !== null)")
                    == "true"
            }
            #expect(
                page.server.reports.filter { $0.level != .debug }.isEmpty, "\(page.server.reports)")
        }

        @Test func aDragMovesAnItemBetweenListsByPointerAndByKeyboard() async throws {
            let window = await open(TwoLists(), showing: "Item C")
            defer { window.close() }
            let page = window.page
            _ = await evaluate(page, DragScript.drag(item: "Item A", to: "Right"))
            await pump("the drop") {
                await evaluate(page, DragScript.items(in: "Right")) == "Item C,Item A"
            }
            _ = await evaluate(
                page, DragScript.keyboard(item: "Item C", keys: ["Enter", "ArrowDown", "Enter"]))
            await pump("the keyboard's drop") {
                await evaluate(page, DragScript.items(in: "Left")) == "Item B,Item C"
            }
            #expect(
                await evaluate(
                    page,
                    "String(document.querySelectorAll('.spar-drop-targeted, .spar-drag-preview').length)"
                ) == "0")
            #expect(
                page.server.reports.filter { $0.level != .debug }.isEmpty, "\(page.server.reports)")
        }

        /// Runs the real Counter app, whose GTK main loop runs Swift's main actor, and waits for
        /// the page to report it fetched its first frames.
        @Test func theCounterAppRunsOnGTKsMainLoop() async throws {
            let directory = URL(fileURLWithPath: CommandLine.arguments[0])
                .deletingLastPathComponent()
            let executable = directory.appendingPathComponent("Counter")
            try #require(
                FileManager.default.isExecutableFile(atPath: executable.path),
                "Counter isn't built next to the tests: swift build")
            let process = Process()
            process.executableURL = executable
            var environment = ProcessInfo.processInfo.environment
            environment["SPAR_REPORT_READY"] = "1"
            environment["SPAR_TRACE"] = "1"
            process.environment = environment
            // Standard error goes to a file the test reads: on Linux, a pipe's readability handler
            // can stop after its first chunk, which lost the app's later lines.
            let log = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-counter-\(UUID().uuidString).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            let errors = try FileHandle(forWritingTo: log)
            process.standardError = errors
            let output = OutputLog(log)
            try process.run()
            try errors.close()
            defer {
                // Asked to quit, then killed if it hasn't within five seconds: a hung app must
                // not hang the tests.
                process.terminate()
                let quitBy = Date().addingTimeInterval(5)
                while process.isRunning, Date() < quitBy {
                    usleep(50_000)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
                try? FileManager.default.removeItem(at: log)
            }
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline, process.isRunning, !output.text.contains("[Spar] ready") {
                try await Task.sleep(for: .milliseconds(50))
            }
            if !output.text.contains("[Spar] ready") {
                print(
                    "[test] the Counter app never became ready; it said:\n\(output.text)"
                )
            }
            #expect(output.text.contains("[Spar] ready"), "the app said: \(output.text)")
            #expect(process.isRunning, "the app quit: \(output.text)")
            #expect(!output.text.contains("[Spar] error"), "\(output.text)")

            // Counter's two pictures come from its Assets folder, which its debug build finds
            // from its source file: both are asked for at the app's own path, and neither is
            // missing.
            let pictures = [
                "request app://spar/assets/counter-mark.png",
                "request app://spar/assets/counter-divider.svg",
            ]
            let askedBy = Date().addingTimeInterval(15)
            while Date() < askedBy, process.isRunning,
                !pictures.allSatisfy({ output.text.contains($0) })
            {
                try await Task.sleep(for: .milliseconds(50))
            }
            for picture in pictures {
                #expect(output.text.contains(picture), "the app said: \(output.text)")
            }
            #expect(!output.text.contains("[Spar] error"), "\(output.text)")

            // Asked to quit, as a desktop session ending asks, it quits cleanly and promptly.
            process.terminate()
            let quitBy = Date().addingTimeInterval(3)
            while process.isRunning, Date() < quitBy {
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(!process.isRunning, "the app ignored SIGTERM")
            if !process.isRunning {
                #expect(process.terminationReason == .exit && process.terminationStatus == 0)
            }
        }

        @Test func thePageNavigatesNowhereElse() async throws {
            let window = GtkAppWindow(
                application: nil, title: "Counter", plugins: [], root: Counter())
            defer { window.close() }
            let page = window.page
            await pump("the first render") {
                await evaluate(page, "document.body.innerText")?.contains("Count: 0") == true
            }
            _ = await evaluate(page, "location.href = 'https://example.com/'; 'ok'")
            await pump("the refusal") {
                page.server.blockedNavigations.map(\.absoluteString) == ["https://example.com/"]
            }
            #expect(await evaluate(page, "location.href") == "app://spar/index.html")
        }

        @Test func iconsDrawFromTheSpritePageInWebKitGtk() async throws {
            let window = await open(
                HStack {
                    Label("Settings", icon: .gear)
                    Icon(.warning, label: "Warning")
                }, showing: "Settings")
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
            #expect(drawn == "true,true,true,true")
            #expect(
                window.page.server.reports.filter { $0.level != .debug }.isEmpty,
                "\(window.page.server.reports)")
        }

        @Test func dataImagesDrawUnderThePageSecurityPolicyInWebKitGtk() async throws {
            let png =
                "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR42mO4Y2SEFTEMLQkAbRlQAbXtpYcAAAAASUVORK5CYII="
            // An SVG that tries to run script; drawn as an image, it must not.
            let svg =
                #"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" onload="window.__sparSvgRan = true"><script>window.__sparSvgRan = true</script><rect width="16" height="16" fill="blue"/></svg>"#
            let window = await open(
                VStack {
                    Text("Pictures")
                    Image(data: Data(base64Encoded: png) ?? Data(), type: .png, label: "Red square")
                    Image(decorative: Data(svg.utf8), type: .svg)
                }, showing: "Pictures")
            defer { window.close() }
            // Both decode and draw: an image the policy blocks is complete with no width.
            var drawn: String?
            await pump("the images to decode") {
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
                return drawn != "loading"
            }
            #expect(drawn == "8,8,16,true,Red square")
            #expect(
                window.page.server.reports.filter { $0.level != .debug }.isEmpty,
                "\(window.page.server.reports)")
        }
    }
    /// What a launched app has written to standard error so far, read from its log file.
    private struct OutputLog {
        let file: URL

        init(_ file: URL) {
            self.file = file
        }

        var text: String {
            (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        }
    }
#endif
