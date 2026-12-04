#if os(macOS)
    import AppKit
    import SparCore
    import Testing
    import WebKit

    @testable import SparHostAppKit
    @testable import SparNative
    @testable import WorkspaceCore

    /// Walks the Workspace example as a native app: a real window and web view, the Station menu
    /// and the Go menu, with the user's clicks made in the page.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(2)))
    struct WorkspaceDesktopTests {
        private let app: DesktopApplication
        private let window: DesktopWindow

        init() throws {
            _ = NSApplication.shared
            app = DesktopApplication(
                name: "Field Stations", showsWindows: false, plugins: WorkspaceApp.plugins,
                scene: WorkspaceApp().body)
            window = try #require(app.openInitialWindow())
            window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        }

        /// Runs a script in the page and returns its result.
        @discardableResult
        private func page(_ script: String) async throws -> Any? {
            try await window.host.webView.callAsyncJavaScriptBounded(
                script, arguments: [:], in: nil, contentWorld: .page)
        }

        /// Waits until a script in the page returns `true`.
        private func waitForPage(
            _ condition: String, _ what: String, sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            for _ in 0..<500 {
                if try await page("return Boolean(\(condition));") as? Bool == true {
                    return
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
        }

        private func waitUntil(
            _ condition: () -> Bool, _ what: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            for _ in 0..<500 where !condition() {
                try await Task.sleep(for: .milliseconds(10))
            }
            if !condition() {
                Issue.record("timed out waiting for \(what)", sourceLocation: sourceLocation)
            }
        }

        private func click(button text: String) async throws {
            try await page(
                """
                const button = [...document.querySelectorAll('button')]
                  .find((each) => each.innerText.trim() === \(quoted(text)));
                button.click();
                """)
        }

        private func click(row text: String) async throws {
            try await page(
                """
                const row = [...document.querySelectorAll('[role=option]')]
                  .find((each) => each.textContent.trim() === \(quoted(text)));
                row.click();
                """)
        }

        private func quoted(_ text: String) -> String {
            "'" + text.replacingOccurrences(of: "'", with: "\\'") + "'"
        }

        private func menuItem(_ menu: String, _ prefix: String) -> NSMenuItem? {
            app.menuBar.menu.item(withTitle: menu)?.submenu?.items.first {
                $0.title.hasPrefix(prefix)
            }
        }

        private func perform(_ menu: String, _ prefix: String) throws {
            let submenu = try #require(app.menuBar.menu.item(withTitle: menu)?.submenu)
            let index = try #require(submenu.items.firstIndex { $0.title.hasPrefix(prefix) })
            submenu.performActionForItem(at: index)
        }

        private var text: String {
            get async throws { try await page("return document.body.innerText;") as? String ?? "" }
        }

        @Test func theWholeExampleWorksAsANativeApp() async throws {
            defer { window.close() }
            try await waitForPage(
                "document.body.innerText.includes('Choose a station')", "the first render")
            #expect(menuItem("Station", "New Station")?.keyEquivalent == "n")
            #expect(menuItem("Station", "Edit")?.isEnabled == false, "no station is selected")

            // Navigate: a station's screen, its title, and the menu following the selection.
            try await click(row: "Basalt Gap")
            try await waitForPage(
                "document.body.innerText.includes('1440 hourly readings')", "the station")
            try await waitUntil({ window.window.title == "Basalt Gap" }, "the window title")
            try await waitUntil(
                { menuItem("Station", "Edit Basalt Gap")?.isEnabled == true }, "the Edit command")

            // Edit in a sheet, from the menu.
            try perform("Station", "Edit Basalt Gap")
            try await waitForPage("document.querySelector('dialog[open]')", "the sheet")
            try await page(
                """
                const field = [...document.querySelectorAll('dialog[open] input')][0];
                field.focus();
                field.value = 'Basalt Gap North';
                field.dispatchEvent(new Event('input', { bubbles: true }));
                """)
            try await waitUntil({ workspace.isEditing }, "the sheet to stay open")
            try await click(button: "Save")
            try await waitUntil({ window.window.title == "Basalt Gap North" }, "the new title")
            try await waitForPage("!document.querySelector('dialog[open]')", "the sheet to close")

            // Sort the table by temperature.
            try await page(
                """
                [...document.querySelectorAll('[role=columnheader]')]
                  .find((each) => each.innerText.includes('Temperature')).click();
                """)
            try await waitForPage(
                "[...document.querySelectorAll('[role=columnheader]')].some((each) => each.getAttribute('aria-sort') === 'ascending')",
                "the sort")
            let temperatures =
                try await page(
                    """
                    return [...document.querySelectorAll('[role=grid] [role=row]')].slice(1, 12)
                      .map((row) => parseFloat(row.querySelectorAll('[role=gridcell]')[1].innerText));
                    """) as? [Double] ?? []
            #expect(temperatures.count > 5)
            #expect(temperatures == temperatures.sorted())

            // Read the chart: an accessible figure with a table of its 60 days.
            let rows =
                try await page(
                    """
                    const figure = document.querySelector('[role=figure][aria-label="Daily high and low, °C"]');
                    return figure ? figure.querySelectorAll('table tbody tr').length : -1;
                    """) as? Int
            #expect(rows == 60)

            // Another screen, and back with the Go menu.
            try await click(button: "Rainfall")
            try await waitUntil(
                { window.window.title == "Rainfall at Basalt Gap North" }, "the rainfall screen")
            try await waitUntil(
                { menuItem("Go", "Back")?.isEnabled == true }, "Back to be enabled")
            try perform("Go", "Back")
            try await waitUntil({ window.window.title == "Basalt Gap North" }, "going back")

            // Remove the station after confirming.
            try perform("Station", "Remove Basalt Gap North")
            try await waitForPage(
                "document.querySelector('dialog[open]')?.innerText.includes('Remove Basalt Gap North?')",
                "the confirmation")
            try await page(
                """
                [...document.querySelectorAll('dialog[open] button')]
                  .find((each) => each.innerText.trim() === 'Remove').click();
                """)
            try await waitForPage(
                "document.body.innerText.includes('Choose a station')", "the station to go")
            // Its sidebar row plays its exit first, then the page reports it left.
            try await waitForPage(
                "!document.body.innerText.includes('Basalt Gap North')", "the row to leave")
            try await waitUntil(
                { menuItem("Station", "Edit")?.isEnabled == false }, "the menu to follow")
        }

        /// The pieces of the field kit in a place, as the page shows them.
        private func kit(_ place: String) async throws -> [String] {
            try await page(
                """
                const place = document.querySelector('[aria-label="\(place)"]');
                return [...place.querySelectorAll('[data-spar-drag]')].map((each) => each.innerText.trim());
                """) as? [String] ?? []
        }

        @Test func theFieldKitMovesBetweenPlacesByPointerAndByKeyboard() async throws {
            defer { window.close() }
            try await waitForPage(
                "document.body.innerText.includes('Choose a station')", "the first render")
            try await page(
                """
                [...document.querySelectorAll('a, button')]
                  .find((each) => each.innerText.trim() === 'Field kit').click();
                """)
            try await waitForPage(
                "document.querySelector('[aria-label=\"In the van\"]')", "the kit")
            #expect(try await kit("In the van") == ["Rain gauge", "Anemometer", "Spare battery"])

            // A mouse drag, as the page's pointer events: the page matches the place and
            // highlights it, and Swift moves the piece.
            try await page(DragScript.drag(item: "Rain gauge", to: "At the depot"))
            try await waitForPage(
                "document.querySelector('[aria-label=\"At the depot\"]').innerText.includes('Rain gauge')",
                "the drop")
            #expect(try await kit("At the depot") == ["Solar panel", "Data logger", "Rain gauge"])
            #expect(try await kit("In the van") == ["Anemometer", "Spare battery"])

            // The keyboard: pick up, choose the first place, drop.
            try await page(
                DragScript.keyboard(item: "Data logger", keys: ["Enter", "ArrowDown", "Enter"]))
            try await waitForPage(
                "document.querySelector('[aria-label=\"In the van\"]').innerText.includes('Data logger')",
                "the keyboard's drop")
            #expect(try await kit("In the van") == ["Anemometer", "Spare battery", "Data logger"])
            #expect(
                try await page(
                    "return document.querySelectorAll('.spar-drop-targeted, .spar-drag-preview').length;"
                )
                    as? Int == 0)
        }
    }

    /// Drags in the page as a user's input would arrive there: a mouse's pointer events, and
    /// key presses on the focused element.
    private enum DragScript {
        static func quoted(_ text: String) -> String {
            "'" + text.replacingOccurrences(of: "'", with: "\\'") + "'"
        }

        /// Presses `item`, moves past the threshold onto `place`, and releases there.
        static func drag(item: String, to place: String) -> String {
            """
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
            """
        }

        /// Focuses `item` and presses `keys` on it, one after another.
        static func keyboard(item: String, keys: [String]) -> String {
            """
            const item = [...document.querySelectorAll('[data-spar-drag]')]
              .find((each) => each.innerText.trim() === \(quoted(item)));
            item.focus();
            for (const key of [\(keys.map(quoted).joined(separator: ", "))]) {
              item.dispatchEvent(
                new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, composed: true }));
            }
            """
        }
    }
#endif
