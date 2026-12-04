#if os(macOS)
    import Foundation
    import SparCore
    import SparRuntime
    import Testing
    import WebKit

    @testable import SparHostAppKit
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

    /// A field whose binding uppercases what's typed, so Swift answers every edit with a value
    /// that differs from the page's: the case where a late answer could overwrite newer typing.
    private struct Shouting: View {
        @State private var text = ""

        var body: some View {
            TextField("Name", text: Binding(get: { text }, set: { text = $0.uppercased() }))
        }
    }

    /// A slider whose binding rounds to tenths, so Swift answers most reports with a value that
    /// differs from the page's, and that tells how a drag began and ended.
    private struct Tenths: View {
        @State private var value = 0.0
        @State private var editing: [String] = []

        var body: some View {
            VStack {
                Slider(
                    "Level",
                    value: Binding(get: { value }, set: { value = ($0 * 10).rounded() / 10 }),
                    in: 0...1, onEditingChanged: { editing.append($0 ? "begin" : "end") })
                Text("level \(value) editing \(editing.joined(separator: ","))")
            }
        }
    }

    /// A debounced search field whose binding uppercases what's typed, so Swift answers every
    /// report with a value that differs from the page's, and that counts how often it is written.
    private struct DebouncedShouting: View {
        @State private var text = ""
        @State private var writes = 0

        var body: some View {
            VStack {
                SearchField(
                    "Find",
                    text: Binding(
                        get: { text },
                        set: {
                            text = $0.uppercased()
                            writes += 1
                        }), debounce: .milliseconds(80))
                Text("writes \(writes)")
            }
        }
    }

    private struct Keyboard: View {
        @State private var marks = 0
        @FocusState private var searching: Bool

        var body: some View {
            VStack {
                Text("marks \(marks)")
                TextField("Search", text: .constant("")).focused($searching)
                Button("Mark") { marks += 1 }.keyboardShortcut("k")
                Button("Find") { searching = true }
            }
        }
    }

    private struct Choosing: View {
        @State private var order = "name"

        var body: some View {
            VStack {
                Text("Sorted by \(order)")
                Picker("Sort by", selection: $order, options: ["name", "date", "size"]) {
                    PickerOption($0.capitalized)
                }
            }
        }
    }

    private struct ContextMenus: View {
        @State private var last = "none"

        var body: some View {
            VStack {
                Text("Last \(last)")
                Text("Area").contextMenu {
                    Button("Rename") { last = "rename" }
                }
                Text("Plain")
                TextField("Name", text: .constant("")).contextMenu {
                    Button("Rename") { last = "field" }
                }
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

    private struct Badge: PluginElement {
        static let kind = "test/badge"
        let label: String
        func describe(into element: inout PluginElementDescription) {
            element.attributes["label"] = .string(label)
        }
    }

    private enum TestPlugin: FrameworkPlugin {
        static let id = "test"
        static let protocolVersions = 2...5
        static func register(in registry: inout PluginRegistry) {
            registry.addElement(Badge.self)
        }
    }

    private struct Badges: View {
        @State private var shown = false

        var body: some View {
            VStack {
                Button("Show") { shown = true }
                if shown {
                    Badge(label: "one")
                    Badge(label: "two")
                }
            }
        }
    }

    /// A plugin renderer, as a plugin module would ship it: it counts its loads and defines its
    /// element, which shows its label once upgraded.
    private let testPluginModule = """
        globalThis.__testLoads = (globalThis.__testLoads ?? 0) + 1;
        customElements.define("spar-test-badge", class extends HTMLElement {
          connectedCallback() { this.textContent = "badge " + this.getAttribute("label"); }
        });
        """

    /// Integration tests: a real WKWebView, offscreen, with real IPC between Swift and the page.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(1)))
    struct DesktopHostTests {
        /// Evaluates a JavaScript function body in the page and returns its result.
        private func run(_ host: DesktopHost, _ body: String) async throws -> Any? {
            try await host.webView.callAsyncJavaScriptBounded(
                body, arguments: [:], in: nil, contentWorld: .page)
        }

        /// Waits until a JavaScript expression is true, or fails after `seconds`.
        private func waitFor(
            _ host: DesktopHost, _ expression: String, seconds: Double = 10,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                // Before the page loads, the expression may throw; that counts as not yet.
                let check = "try { return Boolean(\(expression)); } catch { return false; }"
                if try await run(host, check) as? Bool == true {
                    return
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            Issue.record("timed out waiting for \(expression)", sourceLocation: sourceLocation)
        }

        private func text(_ host: DesktopHost) async throws -> String {
            try await run(host, "return document.getElementById('app').textContent;") as? String
                ?? ""
        }

        @Test func aPluginsRendererLoadsOverAppTheFirstTimeItsElementAppears() async throws {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-plugins-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try Data(testPluginModule.utf8).write(to: folder.appendingPathComponent("test.js"))

            let host = DesktopHost(
                focusedValues: nil, plugins: [TestPlugin.self], pluginDirectory: folder
            ) { Badges() }
            host.load()
            try await waitFor(host, "document.querySelector('button')")
            #expect(try await run(host, "return globalThis.__testLoads ?? 0;") as? Int == 0)
            _ = try await run(host, "document.querySelector('button').click();")
            try await waitFor(
                host,
                "[...document.querySelectorAll('spar-test-badge')].map((b) => b.textContent).join() === 'badge one,badge two'"
            )
            #expect(try await run(host, "return globalThis.__testLoads;") as? Int == 1)
            #expect(!host.reports.contains { $0.level == .error })
        }

        @Test func choosingFromAPickerMenuReachesTheBinding() async throws {
            let host = DesktopHost { Choosing() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Sorted by name')")
            _ = try await run(host, "document.querySelector('.spar-picker-button').click();")
            try await waitFor(host, "document.querySelector('.spar-menu').matches(':popover-open')")
            // The menu opens with the focus on the checked item.
            try await waitFor(
                host,
                "document.activeElement?.getAttribute('role') === 'menuitemradio' && document.activeElement.textContent === 'Name'"
            )
            _ = try await run(
                host,
                "[...document.querySelectorAll('[role=menuitemradio]')].find((item) => item.textContent === 'Size').click();"
            )
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Sorted by size')")
            try await waitFor(
                host,
                "document.querySelector('.spar-picker-button').getAttribute('aria-label') === 'Sort by: Size'"
            )
            #expect(!host.reports.contains { $0.level == .error })
        }

        @Test func extensionSessionsHaveTheirOwnMessagesAndFrameStreams() async throws {
            let host = DesktopHost { Counter() }
            var received: [(session: String, message: String)] = []
            host.onInstanceMessage = { session, message in received.append((session, message)) }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Count: 0')")

            // Two sessions post tagged messages and hold their own fetches, as the page does.
            _ = try await run(
                host,
                """
                const post = (session, t) => webkit.messageHandlers.spar.postMessage(
                  { session, message: JSON.stringify({ t }) });
                const read = (session) => fetch("app://spar/frames/" + session, { cache: "no-store" })
                  .then((response) => response.arrayBuffer()).then((body) => [...new Uint8Array(body)]);
                window.streams = {};
                for (const session of ["x1", "x2"]) {
                  post(session, "hello");
                  read(session).then((bytes) => { window.streams[session] = bytes; });
                }
                """)
            let deadline = Date().addingTimeInterval(5)
            while received.count < 2, Date() < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(received.map(\.session).sorted() == ["x1", "x2"])
            #expect(received.allSatisfy { $0.message == #"{"t":"hello"}"# })

            host.send([2, 2], toSession: "x2")
            host.send([1], toSession: "x1")
            try await waitFor(
                host, "JSON.stringify(window.streams) === JSON.stringify({ x2: [2, 2], x1: [1] })")

            // The app's own session is untouched.
            _ = try await run(host, "document.querySelector('button').click();")
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Count: 1')")

            // Ending a session answers its open fetch, and every later one, with no frames.
            _ = try await run(
                host,
                """
                window.ended = null;
                fetch("app://spar/frames/x1", { cache: "no-store" })
                  .then((response) => response.arrayBuffer()).then((body) => { window.ended = body.byteLength; });
                """)
            try await Task.sleep(for: .milliseconds(100))
            #expect(try await run(host, "return window.ended;") is NSNull)
            host.closeSession("x1")
            host.send([9], toSession: "x1")
            try await waitFor(host, "window.ended === 0")
            let later = try await run(
                host,
                """
                const response = await fetch("app://spar/frames/x1", { cache: "no-store" });
                return (await response.arrayBuffer()).byteLength;
                """)
            #expect(later as? Int == 0)
            let badID = try await run(
                host,
                "return (await fetch('app://spar/frames/..%2Fx', { cache: 'no-store' })).status;")
            #expect(badID as? Int == 404)
            #expect(host.reports.filter { $0.level != .debug }.map(\.message) == [])
        }

        @Test func aMessageForASessionThatHasntSaidHelloIsReported() async throws {
            let host = DesktopHost { Counter() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Count: 0')")
            _ = try await run(
                host,
                "webkit.messageHandlers.spar.postMessage({ session: 'x1', message: '{\"t\":\"hello\"}' });"
            )
            let deadline = Date().addingTimeInterval(5)
            while host.reports.isEmpty, Date() < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(
                host.reports.map(\.message) == [
                    "ignoring a message for session x1, which hasn't said hello"
                ])
        }

        @Test func iconsDrawFromTheSpriteInWKWebView() async throws {
            let host = DesktopHost {
                HStack {
                    Label("Settings", icon: .gear)
                    Icon(.warning, label: "Warning")
                }
            }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Settings')")
            // The sprite is in the page, outside the root, and the icon's `use` finds its symbol.
            let drawn = try await run(
                host,
                """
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
                """)
            #expect(drawn as? String == "true,true,true,true")
            #expect(!host.reports.contains { $0.level == .error })
        }

        @Test func dataImagesDrawUnderThePageSecurityPolicyInWKWebView() async throws {
            let png =
                "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR42mO4Y2SEFTEMLQkAbRlQAbXtpYcAAAAASUVORK5CYII="
            // An SVG that tries to run script; drawn as an image, it must not.
            let svg =
                #"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" onload="window.__sparSvgRan = true"><script>window.__sparSvgRan = true</script><rect width="16" height="16" fill="blue"/></svg>"#
            let host = DesktopHost {
                VStack {
                    Image(data: Data(base64Encoded: png) ?? Data(), type: .png, label: "Red square")
                    Image(decorative: Data(svg.utf8), type: .svg)
                }
            }
            host.load()
            try await waitFor(host, "document.querySelectorAll('img.spar-image').length === 2")
            // Both decode and draw: an image the policy blocks is complete with no width.
            let drawn = try await run(
                host,
                """
                const images = [...document.querySelectorAll('img.spar-image')];
                await Promise.all(images.map((image) => image.decode().catch(() => null)));
                return [
                  images[0].naturalWidth, images[0].naturalHeight, images[1].naturalWidth,
                  window.__sparSvgRan === undefined, images[0].getAttribute('alt'),
                ].join(',');
                """)
            #expect(drawn as? String == "8,8,16,true,Red square")
            #expect(!host.reports.contains { $0.level == .error })
        }

        @Test(.ownsImageCatalog)
        func assetImagesAreServedFromTheAppsFolderAndNothingElse() async throws {
            let png =
                "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR42mO4Y2SEFTEMLQkAbRlQAbXtpYcAAAAASUVORK5CYII="
            let svg =
                #"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="10" viewBox="0 0 16 10"><rect width="16" height="10" fill="blue"/></svg>"#
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-assets-\(UUID().uuidString)")
            let folder = root.appendingPathComponent("Assets")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try Data(base64Encoded: png)!.write(to: folder.appendingPathComponent("red.png"))
            try Data(svg.utf8).write(to: folder.appendingPathComponent("bar.svg"))
            // A link out of the folder, to a file that is not an image the app ships.
            let secret = root.appendingPathComponent("secret.png")
            try Data("not for the page".utf8).write(to: secret)
            try FileManager.default.createSymbolicLink(
                at: folder.appendingPathComponent("escape.png"), withDestinationURL: secret)

            let host = DesktopHost(focusedValues: nil, appAssets: AppAssets(folder: folder)) {
                VStack {
                    Image("red.png", label: "Red square")
                    Image(decorative: "bar.svg")
                }
            }
            host.load()
            try await waitFor(host, "document.querySelectorAll('img.spar-image').length === 2")
            let drawn = try await run(
                host,
                """
                const images = [...document.querySelectorAll('img.spar-image')];
                await Promise.all(images.map((image) => image.decode().catch(() => null)));
                const status = async (path) => (await fetch(path)).status;
                return [
                  images[0].naturalWidth, images[1].naturalWidth,
                  images[0].getAttribute('width'), images[1].getAttribute('height'),
                  images[0].src, images[0].getAttribute('alt'),
                  await status('assets/escape.png'), await status('assets/..%2fsecret.png'),
                  await status('assets/missing.png'),
                  (await fetch('assets/red.png')).headers.get('content-type'),
                ].join(',');
                """)
            #expect(
                drawn as? String
                    == "8,16,8,10,app://spar/assets/red.png,Red square,404,404,404,image/png")
            // Only the requests for what the folder doesn't serve are reported.
            let errors = host.reports.filter { $0.level == .error }.map { $0.message }
            #expect(errors.count == 3)
            #expect(errors.allSatisfy { $0.contains("Assets don't have") })
        }

        /// Dispatches a `contextmenu` event on the first element matching `selector` and says
        /// whether the page prevented its default, which is what keeps the web view's own menu
        /// from showing.
        private func rightClick(_ host: DesktopHost, _ selector: String) async throws -> Bool {
            let script = """
                const target = document.querySelector('\(selector)');
                const event = new MouseEvent('contextmenu', {
                    bubbles: true, cancelable: true, clientX: 30, clientY: 30 });
                target.dispatchEvent(event);
                return event.defaultPrevented;
                """
            return try await run(host, script) as? Bool ?? false
        }

        @Test func aContextMenuAreaOpensItsMenuAndKeepsTheWebViewsMenuAway() async throws {
            let host = DesktopHost { ContextMenus() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Last none')")
            #expect(try await rightClick(host, "[data-spar-contextmenu] .spar-text"))
            try await waitFor(
                host,
                "document.querySelector('[data-spar-contextmenu] [role=menu]').matches(':popover-open')"
            )
            _ = try await run(
                host,
                "[...document.querySelectorAll('[role=menuitem]')].find((item) => item.textContent === 'Rename').click();"
            )
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Last rename')")
            #expect(!host.reports.contains { $0.level == .error })
        }

        @Test func plainContentKeepsTheWebViewsMenuOnlyInADebugBuild() async throws {
            let host = DesktopHost { ContextMenus() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Last none')")
            let plain =
                "[...document.querySelectorAll('.spar-text')].find((t) => t.textContent === 'Plain')"
            func prevented() async throws -> Bool {
                let script = """
                    const event = new MouseEvent('contextmenu', { bubbles: true, cancelable: true });
                    \(plain).dispatchEvent(event);
                    return event.defaultPrevented;
                    """
                return try await run(host, script) as? Bool ?? false
            }
            #if DEBUG
                let marked = try await run(
                    host, "return document.documentElement.hasAttribute('data-spar-debug');")
                #expect(marked as? Bool == true)
                #expect(try await prevented() == false, "Inspect Element stays in a debug build")
                _ = try await run(
                    host, "document.documentElement.removeAttribute('data-spar-debug');")
            #endif
            #expect(try await prevented(), "a release window shows no web view menu")
        }

        @Test func editableTextKeepsTheNativeEditingMenuInsideAContextMenuArea() async throws {
            let host = DesktopHost { ContextMenus() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Last none')")
            _ = try await run(host, "document.documentElement.removeAttribute('data-spar-debug');")
            #expect(try await rightClick(host, "input") == false)
        }

        @Test func thePageKnowsTheSystemsLocale() async throws {
            let host = DesktopHost { Counter() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Count: 0')")
            let locale = try await run(
                host, "return document.documentElement.getAttribute('data-spar-locale');")
            #expect(locale as? String == Locale.current.identifier(.bcp47))
        }

        @Test func aToolbarSitsBelowTheSafeAreaAndItsButtonsReachSwift() async throws {
            let host = DesktopHost { Toolbarred() }
            host.setSafeAreaTop(28)
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Taps 0')")
            let top = try await run(
                host,
                """
                const bar = document.querySelector('[role=toolbar]');
                return bar === null ? -1 : Math.round(bar.getBoundingClientRect().top);
                """)
            #expect(
                (top as? NSNumber)?.intValue == 28, "the bar's top is \(String(describing: top))")
            _ = try await run(
                host,
                """
                [...document.querySelectorAll('[role=toolbar] button')]
                    .find((button) => button.textContent.trim() === 'Add').click();
                """)
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Taps 1')")
            #expect(!host.reports.contains { $0.level == .error })
        }

        @Test func anAppMountsAndAnswersClicks() async throws {
            let host = DesktopHost { Counter() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Count: 0')")
            _ = try await run(host, "document.querySelector('button').click();")
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Count: 1')")
            #expect(host.reports.filter { $0.level != .debug }.map(\.message) == [])
        }

        @Test func fastTypingOverRealIPCKeepsEveryKeystroke() async throws {
            let host = DesktopHost { Shouting() }
            // Each answer to the renderer's fetch for frames waits, so Swift's echoes of earlier
            // edits arrive while the user is still typing.
            host.frameDelay = .milliseconds(8)
            host.load()
            try await waitFor(host, "document.querySelector('input') !== null")
            let typed = String(repeating: "spar keeps every keystroke ", count: 3).prefix(80)
            // Types a character about every 2 ms, as the DOM would: the value changes, then
            // `input`. Between keystrokes the page yields through a MessageChannel, which an
            // offscreen web view doesn't throttle the way it does timers, so frames from Swift
            // are applied mid-typing.
            let overwrites =
                try await run(
                    host,
                    """
                    const field = document.querySelector('input');
                    const overwrites = [];
                    let typed = '';
                    const yieldToEvents = () => new Promise((resolve) => {
                      const channel = new MessageChannel();
                      channel.port1.onmessage = resolve;
                      channel.port2.postMessage(0);
                    });
                    field.focus();
                    for (const character of \(String(reflecting: String(typed)))) {
                      // Whatever Swift sent meanwhile, the field must still hold all that was typed.
                      if (field.value.toLowerCase() !== typed) {
                        overwrites.push(field.value);
                      }
                      typed += character;
                      field.value += character;
                      field.setSelectionRange(field.value.length, field.value.length);
                      field.dispatchEvent(new InputEvent('input', { bubbles: true, data: character }));
                      const next = performance.now() + 2;
                      while (performance.now() < next) await yieldToEvents();
                    }
                    return overwrites;
                    """) as? [String]
            #expect(overwrites == [], "a late echo overwrote newer typing")
            let expected = typed.uppercased()
            try await waitFor(host, "document.querySelector('input').value === '\(expected)'")
            let state =
                try await run(
                    host,
                    """
                    const field = document.querySelector('input');
                    return [field.value, field.selectionStart, field.selectionEnd];
                    """) as? [Any]
            #expect(state?.first as? String == expected)
            #expect(
                state?.dropFirst().compactMap { $0 as? Int } == [expected.count, expected.count])
        }

        @Test func fastTypingIntoADebouncedSearchFieldOverRealIPCLosesNothingAndSendsFew()
            async throws
        {
            let host = DesktopHost { DebouncedShouting() }
            // Each answer to the renderer's fetch for frames waits, so Swift's echoes arrive
            // while the user is still typing.
            host.frameDelay = .milliseconds(8)
            host.load()
            try await waitFor(host, "document.querySelector('input[type=search]') !== null")
            let typed = String(repeating: "spar keeps every keystroke ", count: 3).prefix(80)
            // Types a character about every 4 ms, as the DOM would: the value changes, then
            // `input`, with the caret at the end.
            let problems =
                try await run(
                    host,
                    """
                    const field = document.querySelector('input[type=search]');
                    const problems = [];
                    let typed = '';
                    const yieldToEvents = () => new Promise((resolve) => {
                      const channel = new MessageChannel();
                      channel.port1.onmessage = resolve;
                      channel.port2.postMessage(0);
                    });
                    field.focus();
                    for (const character of \(String(reflecting: String(typed)))) {
                      // Whatever Swift sent meanwhile, the field holds all that was typed, and
                      // the caret is still at its end.
                      if (field.value.toLowerCase() !== typed) {
                        problems.push('value ' + field.value);
                      }
                      if (field.selectionStart !== field.value.length || field.selectionEnd !== field.value.length) {
                        problems.push('caret ' + field.selectionStart + ' of ' + field.value.length);
                      }
                      typed += character;
                      field.value += character;
                      field.setSelectionRange(field.value.length, field.value.length);
                      field.dispatchEvent(new InputEvent('input', { bubbles: true, data: character }));
                      const next = performance.now() + 4;
                      while (performance.now() < next) await yieldToEvents();
                    }
                    return problems;
                    """) as? [String]
            #expect(problems == [], "typing was overwritten or the caret moved")
            let expected = typed.uppercased()
            try await waitFor(
                host, "document.querySelector('input[type=search]').value === '\(expected)'")
            // The last report is answered, so the writes stop counting up.
            try await waitFor(
                host,
                """
                [...document.querySelectorAll('#app *')].some(
                  (element) => /^writes [1-9]/.test(element.textContent.trim()))
                """)
            try await Task.sleep(for: .milliseconds(400))
            let state =
                try await run(
                    host,
                    """
                    const field = document.querySelector('input[type=search]');
                    const label = [...document.querySelectorAll('#app *')]
                      .map((element) => element.textContent.trim())
                      .find((text) => /^writes \\d+$/.test(text));
                    return [field.value, field.selectionStart, field.selectionEnd, label];
                    """) as? [Any]
            #expect(state?[0] as? String == expected)
            #expect(state?[1] as? Int == expected.count)
            #expect(state?[2] as? Int == expected.count)
            let writes = (state?[3] as? String).flatMap { Int($0.dropFirst("writes ".count)) } ?? -1
            #expect(
                writes >= 1 && writes <= 8,
                "\(writes) reports for \(typed.count) keystrokes; the debounce should send far fewer"
            )
        }

        @Test func aSliderDragOverRealIPCNeverLosesItsPlace() async throws {
            let host = DesktopHost { Tenths() }
            // Each answer to the renderer's fetch for frames waits, so Swift's answers to earlier
            // reports arrive while the user is still dragging.
            host.frameDelay = .milliseconds(8)
            host.load()
            try await waitFor(host, "document.querySelector('input[type=range]') !== null")
            // Moves the thumb every 3 ms, as the DOM would: the value changes, then `input`.
            let backwards =
                try await run(
                    host,
                    """
                    const slider = document.querySelector('input[type=range]');
                    const backwards = [];
                    const yieldToEvents = () => new Promise((resolve) => {
                      const channel = new MessageChannel();
                      channel.port1.onmessage = resolve;
                      channel.port2.postMessage(0);
                    });
                    slider.focus();
                    slider.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0 }));
                    for (let step = 1; step <= 100; step++) {
                      // Whatever Swift answered meanwhile, the thumb is where the user left it.
                      if (step > 1 && slider.value !== String((step - 1) / 100)) {
                        backwards.push(slider.value);
                      }
                      slider.value = String(step / 100);
                      slider.dispatchEvent(new Event('input', { bubbles: true }));
                      const next = performance.now() + 3;
                      while (performance.now() < next) await yieldToEvents();
                    }
                    document.dispatchEvent(new PointerEvent('pointerup', { bubbles: true }));
                    return backwards;
                    """) as? [String]
            #expect(backwards == [], "an answer pulled the thumb from where the user held it")
            try await waitFor(
                host,
                "document.getElementById('app').innerText.includes('level 1.0 editing begin,end')")
            let value = try await run(
                host, "return document.querySelector('input[type=range]').value;")
            #expect(value as? String == "1")
        }

        @Test func shortcutsAndFocusWorkInTheDesktopPage() async throws {
            let host = DesktopHost { Keyboard() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('marks 0')")
            let prevented =
                try await run(
                    host,
                    """
                    const event = new KeyboardEvent('keydown', { key: 'k', metaKey: true, bubbles: true, cancelable: true });
                    document.body.dispatchEvent(event);
                    return event.defaultPrevented;
                    """) as? Bool
            #expect(prevented == true, "the page's default for Command-K is taken")
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('marks 1')")

            _ = try await run(
                host,
                "[...document.querySelectorAll('button')].find((b) => b.textContent.trim() === 'Find').click();"
            )
            try await waitFor(host, "document.activeElement === document.querySelector('input')")
        }

        @Test func navigationOutsideTheAppIsBlocked() async throws {
            let host = DesktopHost { Counter() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Count: 0')")
            _ = try await run(host, "location.href = 'https://example.com/';")
            _ = try await run(host, "window.open('https://example.com/other');")
            let deadline = Date().addingTimeInterval(5)
            while host.blockedNavigations.count < 2, Date() < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(
                host.blockedNavigations.map(\.absoluteString) == [
                    "https://example.com/", "https://example.com/other",
                ])
            #expect(try await text(host).contains("Count: 0"), "the app is still loaded")
        }

        @Test func thePageRunsUnderTheContentSecurityPolicy() async throws {
            let host = DesktopHost { Counter() }
            host.load()
            try await waitFor(
                host, "document.getElementById('app').textContent.includes('Count: 0')")
            let outcomes =
                try await run(
                    host,
                    """
                    const results = {};
                    try { eval('1'); results.eval = 'allowed'; } catch { results.eval = 'blocked'; }
                    const outside = await fetch('https://example.com/').then(() => 'allowed', () => 'blocked');
                    results.network = outside;
                    const escape = await fetch('app://spar/..%2FPackage.swift');
                    results.escape = escape.status;
                    const missing = await fetch('app://spar/nothing.js');
                    results.missing = missing.status;
                    return results;
                    """) as? [String: Any]
            #expect(outcomes?["eval"] as? String == "blocked")
            #expect(outcomes?["network"] as? String == "blocked")
            #expect(outcomes?["escape"] as? Int == 404)
            #expect(outcomes?["missing"] as? Int == 404)
        }
    }
#endif
