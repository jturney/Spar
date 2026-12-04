// SparHostWin32: the Windows host. Swift runs as a normal process and drives a WebView2 web view
// in a Win32 window; SparNative serves the page from app://, as on macOS and Linux.

#if os(Windows)
    import CWebView2
    import Foundation
    import SparNative

    /// A WebView2 web view showing a ``PageServer``'s page.
    ///
    /// The web view loads only what the server answers for `app://`, a scheme registered as
    /// secure with `spar` as its host; it refuses every other navigation, and any link that would
    /// open a new window. WebView2 is reached through `CWebView2`'s shim, so Swift never imports
    /// the SDK's header.
    @MainActor
    package final class Win32Page: PageView {
        package let server: PageServer
        /// The shim's page.
        private var page: UnsafeMutableRawPointer?
        private let number: Int
        /// Whether WebView2 made the web view; `nil` until it answers.
        package private(set) var isReady: Bool?
        /// How many requests for the `app` scheme the host has been asked to answer, across every
        /// page; a server's pages are on an environment with no handler for it, so none of theirs
        /// count. Tests watch it.
        package private(set) static var schemeRequests = 0

        /// Each live page, by the number its callbacks carry.
        private static var pages: [Int: Win32Page] = [:]
        private static var nextNumber = 1

        /// Makes the page's web view in `window`, which it fills.
        ///
        /// - Parameters:
        ///   - userData: The folder WebView2 keeps its profile in; the first page's is the
        ///     process's.
        package init(server: PageServer, window: UnsafeMutableRawPointer, userData: URL) {
            self.server = server
            number = Self.nextNumber
            Self.nextNumber += 1
            Self.pages[number] = self
            if !Self.loadWebView2() {
                isReady = false
                server.attach(self)
                return
            }
            var callbacks = spar_wv2_callbacks()
            callbacks.context = UnsafeMutableRawPointer(bitPattern: number)
            callbacks.ready = Self.ready
            callbacks.request = Self.request
            callbacks.message = Self.message
            callbacks.allows = Self.allows
            callbacks.link_window = Self.linkWindow
            callbacks.process_failed = Self.processFailed
            page = spar_wv2_page_new(window, userData.path, &callbacks)
            server.attach(self)
        }

        /// Loads the page; the app mounts when the renderer says `hello`.
        package func load() {
            guard let page, let url = PageServer.pageURL?.absoluteString else { return }
            PageServer.trace("load \(url)")
            spar_wv2_navigate(page, url)
        }

        /// Fits the web view to its window, after the window changes size.
        package func fit() {
            if let page { spar_wv2_fit(page) }
        }

        /// Gives the web view the keyboard focus.
        package func focus() {
            if let page { spar_wv2_focus(page) }
        }

        /// Which WebView2 environment the page is in: 0 for the app's own pages, 1 for a server's;
        /// -1 without a web view.
        package var environmentRole: Int32 {
            page.map { spar_wv2_page_role($0) } ?? -1
        }

        /// The folder the page's environment keeps its profile in.
        package var userDataFolder: String? {
            guard let page, let raw = spar_wv2_page_user_data(page) else { return nil }
            defer { spar_free(raw) }
            return String(cString: raw)
        }

        /// The id of the page's WebView2 browser process; 0 until the web view is ready.
        package var browserProcess: UInt32 {
            page.map { spar_wv2_browser_process($0) } ?? 0
        }

        /// Stops serving the page and closes its web view, as its window closes.
        package func close() {
            Self.pages[number] = nil
            server.detachExtensions()
            if let page {
                spar_wv2_close(page)
            }
            page = nil
        }

        package func setPageScripts(_ scripts: [String], runningNow latest: String?) {
            if let page {
                withCStrings(scripts) { pointers in
                    spar_wv2_set_scripts(page, pointers, Int32(scripts.count))
                }
            }
            if let latest {
                evaluate(latest) { _ in }
            }
        }

        /// Runs a script in the page, and hands its result to `done` as text: a string as itself,
        /// anything else as JSON, and `nil` when it throws or has none.
        package func evaluate(_ script: String, done: @escaping @MainActor (String?) -> Void) {
            guard let page else {
                done(nil)
                return
            }
            let box = Unmanaged.passRetained(CompletionBox(done))
            spar_wv2_evaluate(page, script, Self.completed, box.toOpaque())
        }

        /// Calls a DevTools protocol method, and hands its JSON result to `done`, or `nil` when
        /// it fails.
        package func devTools(
            _ method: String, _ parameters: String,
            done: @escaping @MainActor (String?) -> Void = { _ in }
        ) {
            guard let page else {
                done(nil)
                return
            }
            let box = Unmanaged.passRetained(CompletionBox(done, decodesStrings: false))
            spar_wv2_devtools(page, method, parameters, Self.completed, box.toOpaque())
        }

        // MARK: Loading WebView2

        private static var loaded: Bool?

        /// Loads WebView2Loader.dll once: from beside the executable, where a packaged app keeps
        /// it, or from the SDK that scripts/fetch-webview2.ps1 fetched, for development.
        static func loadWebView2() -> Bool {
            if let loaded { return loaded }
            #if arch(arm64)
                let architecture = "arm64"
            #else
                let architecture = "x64"
            #endif
            var candidates: [String] = []
            if let executable = Bundle.main.executableURL {
                candidates.append(
                    executable.deletingLastPathComponent().appendingPathComponent(
                        "WebView2Loader.dll"
                    ).path)
            }
            let package = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
            candidates.append(
                package.appendingPathComponent("Vendor/WebView2/\(architecture)/WebView2Loader.dll")
                    .path)
            let ok = withCStrings(candidates) { spar_wv2_load($0, Int32(candidates.count)) } != 0
            if !ok {
                let reason = String(cString: spar_wv2_error())
                let advice =
                    reason.contains("wasn't found")
                    ? "; run scripts/fetch-webview2.ps1, or put WebView2Loader.dll beside the app"
                    : ""
                StandardError.write(
                    "[Spar] error: WebView2 couldn't load: \(reason)\(advice)\n")
            }
            loaded = ok
            return ok
        }

        // MARK: Callbacks

        // WebView2 calls these on the thread that made the page, the main thread. Their pointers
        // cross into the main actor as numbers, and C strings become Swift strings before the hop.

        private static func page(_ context: UnsafeMutableRawPointer?) -> Win32Page? {
            pages[Int(bitPattern: context)]
        }

        private static let ready: @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void =
            {
                context, ok, result in
                let number = Int(bitPattern: context)
                MainActor.assumeIsolated {
                    guard let page = pages[number] else { return }
                    page.isReady = ok != 0
                    if ok == 0 {
                        let reason = String(cString: spar_wv2_error())
                        StandardError.write(
                            "[Spar] error: WebView2 couldn't make the web view (0x\(String(UInt32(bitPattern: result), radix: 16))): \(reason)\n"
                        )
                    }
                    PageServer.trace("web view ready: \(ok != 0)")
                }
            }

        private static let request:
            @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = {
                context, request in
                guard let request else { return }
                let number = Int(bitPattern: context)
                let address = UInt(bitPattern: request)
                MainActor.assumeIsolated {
                    schemeRequests += 1
                    guard let request = UnsafeMutableRawPointer(bitPattern: address) else { return }
                    let answer = Win32Request(request)
                    guard let page = pages[number] else {
                        answer.respond(status: 404, headers: [:], body: Data())
                        return
                    }
                    page.server.start(answer)
                }
            }

        private static let message:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?
            ) -> Void = { context, text, json in
                // The app's session posts its messages as strings; an extension instance's
                // session posts each with its session id, as an object.
                let number = Int(bitPattern: context)
                let text = text.map { String(cString: $0) }
                let json = json.map { String(cString: $0) }
                MainActor.assumeIsolated {
                    guard let page = pages[number] else { return }
                    if let text {
                        page.server.receive(text)
                    } else if let json, let posted = SessionMessage.decode(json) {
                        page.server.receive(posted.message, session: posted.session)
                    }
                }
            }

        private static let allows:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Int32 = {
                context, uri in
                let number = Int(bitPattern: context)
                let url = uri.flatMap { URL(string: String(cString: $0)) }
                // Refused and reported unless it stays within app://spar/.
                return MainActor.assumeIsolated {
                    pages[number]?.server.allows(url) == true ? 1 : 0
                }
            }

        /// A link the user followed to a new window opens in the default browser.
        private static let linkWindow:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void = {
                context, uri in
                let number = Int(bitPattern: context)
                let url = uri.flatMap { URL(string: String(cString: $0)) }
                MainActor.assumeIsolated { pages[number]?.server.openLink(url) }
            }

        /// Runs an editing command, such as `copy` or `undo`, in the page, as its keys would:
        /// WebView2 has no editing API, so it goes through DevTools as a key event that carries
        /// the command.
        package func edit(_ command: String) {
            let event = #"{"type":"rawKeyDown","commands":["\#(command)"]}"#
            devTools("Input.dispatchKeyEvent", event)
            devTools("Input.dispatchKeyEvent", #"{"type":"keyUp"}"#)
        }

        private static let processFailed: @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void =
            { _, kind in
                MainActor.assumeIsolated {
                    StandardError.write("[Spar] error: a WebView2 process failed (kind \(kind))\n")
                }
            }

        private static let completed:
            @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void = {
                context, json in
                guard let context else { return }
                let json = json.map { String(cString: $0) }
                let address = UInt(bitPattern: context)
                MainActor.assumeIsolated {
                    guard let raw = UnsafeRawPointer(bitPattern: address) else { return }
                    let box = Unmanaged<CompletionBox>.fromOpaque(raw).takeRetainedValue()
                    box.done(box.decodesStrings ? json.flatMap(CompletionBox.text) : json)
                }
            }
    }

    /// A script's or DevTools method's completion, kept until WebView2 calls back.
    final class CompletionBox {
        let done: @MainActor (String?) -> Void
        let decodesStrings: Bool

        init(_ done: @escaping @MainActor (String?) -> Void, decodesStrings: Bool = true) {
            self.done = done
            self.decodesStrings = decodesStrings
        }

        /// A script's JSON result as text: a string as itself, `null` as `nil`, anything else as
        /// its JSON.
        static func text(_ json: String) -> String? {
            if json == "null" { return nil }
            if json.hasPrefix("\""),
                let string = try? JSONDecoder().decode(String.self, from: Data(json.utf8))
            {
                return string
            }
            return json
        }
    }

    /// An extension instance's message, as its session posts it.
    private struct SessionMessage: Decodable {
        let session: String
        let message: String

        static func decode(_ json: String) -> SessionMessage? {
            try? JSONDecoder().decode(SessionMessage.self, from: Data(json.utf8))
        }
    }

    /// A WebView2 request for app:// as the server sees it; answering it frees it.
    @MainActor
    private final class Win32Request: SchemeRequest {
        private var request: UnsafeMutableRawPointer?

        init(_ request: UnsafeMutableRawPointer) {
            self.request = request
        }

        var url: URL? {
            guard let request, let raw = spar_wv2_request_uri(request) else { return nil }
            return URL(string: String(cString: raw))
        }

        func respond(status: Int, headers: [String: String], body: Data) {
            guard let request else { return }
            self.request = nil
            let names = headers.keys.sorted()
            let values = names.compactMap { headers[$0] }
            withCStrings(names) { namePointers in
                withCStrings(values) { valuePointers in
                    body.withUnsafeBytes { bytes in
                        spar_wv2_request_finish(
                            request, Int32(status), namePointers, valuePointers,
                            Int32(names.count), bytes.baseAddress, bytes.count)
                    }
                }
            }
        }
    }

    /// Calls `body` with the strings as a C array of C strings.
    func withCStrings<Result>(
        _ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>?) -> Result
    ) -> Result {
        let copies = strings.map { _strdup($0) }
        defer { copies.forEach { free($0) } }
        let pointers = copies.map { UnsafePointer($0) }
        return pointers.withUnsafeBufferPointer { body($0.baseAddress) }
    }
#endif
