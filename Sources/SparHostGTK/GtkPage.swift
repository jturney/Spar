// SparHostGTK: the Linux host. Swift runs as a normal process and drives a WebKitGTK web view in
// a GTK 4 window; SparNative serves the page from app://, as on macOS.

#if os(Linux)
    import CGtk
    import Foundation
    import SparNative

    /// A WebKitGTK web view showing a ``PageServer``'s page.
    ///
    /// The web view loads only what the server answers for `app://`; it refuses every other
    /// navigation, and any link that would open a new window. Every such page shares the default web
    /// context, where `app://` is registered once and each request is routed to its web view's
    /// page; the web views of a remote window group are on a context of their own, with no such
    /// scheme.
    ///
    /// GTK and WebKitGTK are reached through `CGtk`'s shim, which takes plain pointers, so this
    /// code doesn't depend on how each GObject type imports into Swift.
    @MainActor
    package final class GtkPage: PageView {
        /// The `WebKitWebView`, also the GTK widget to put in a window.
        package let webView: UnsafeMutableRawPointer
        package let server: PageServer

        /// Each live page, by its web view, for the scheme handler and signals.
        private static var pages: [UnsafeMutableRawPointer: GtkPage] = [:]

        package init(server: PageServer) {
            Self.registerScheme()
            self.server = server
            #if DEBUG
                let inspectable: gboolean = 1
            #else
                let inspectable: gboolean = 0
            #endif
            guard let view = spar_web_view_new(inspectable) else {
                fatalError("WebKitGTK couldn't make a web view")
            }
            webView = view
            Self.pages[view] = self
            spar_signal_connect(
                spar_web_view_content_manager(view), "script-message-received::spar",
                unsafeBitCast(GtkPage.messageReceived, to: GCallback.self), view)
            spar_signal_connect(
                view, "decide-policy", unsafeBitCast(GtkPage.decidePolicy, to: GCallback.self),
                view)
            // A window the page asks for comes here when "decide-policy" doesn't decide it.
            spar_signal_connect(
                view, "create", unsafeBitCast(GtkPage.create, to: GCallback.self), view)
            if PageServer.traces {
                spar_signal_connect(
                    view, "load-changed", unsafeBitCast(GtkPage.loadChanged, to: GCallback.self),
                    nil)
                spar_signal_connect(
                    view, "load-failed", unsafeBitCast(GtkPage.loadFailed, to: GCallback.self),
                    nil)
                spar_signal_connect(
                    view, "web-process-terminated",
                    unsafeBitCast(GtkPage.webProcessTerminated, to: GCallback.self), nil)
            }
            server.attach(self)
        }

        /// Loads the page; the app mounts when the renderer says `hello`.
        package func load() {
            if let url = PageServer.pageURL?.absoluteString {
                PageServer.trace("load \(url)")
                spar_web_view_load(webView, url)
            }
        }

        /// Runs a WebKit editing command, such as `Cut` or `Undo`, in the page.
        package func edit(_ command: String) {
            spar_web_view_edit(webView, command)
        }

        /// Stops serving the page, as its window closes.
        package func close() {
            Self.pages[webView] = nil
            server.detachExtensions()
        }

        package func setPageScripts(_ scripts: [String], runningNow latest: String?) {
            withCStrings(scripts) { pointers in
                spar_web_view_set_scripts(webView, pointers, Int32(scripts.count))
            }
            if let latest {
                evaluate(latest) { _ in }
            }
        }

        /// Runs a script in the page, and hands its result to `done` as text, or `nil` when it
        /// throws or has none.
        package func evaluate(_ script: String, done: @escaping @MainActor (String?) -> Void) {
            let box = Unmanaged.passRetained(EvaluationBox(done))
            spar_evaluate(
                webView, script,
                { source, result, data in
                    guard let data else { return }
                    let raw = spar_evaluate_finish(
                        UnsafeMutableRawPointer(source), UnsafeMutableRawPointer(result))
                    let text = raw.map { String(cString: $0) }
                    g_free(raw)
                    let address = UInt(bitPattern: data)
                    MainActor.assumeIsolated {
                        guard let data = UnsafeRawPointer(bitPattern: address) else { return }
                        Unmanaged<EvaluationBox>.fromOpaque(data).takeRetainedValue().done(text)
                    }
                }, box.toOpaque())
        }

        // MARK: The app:// scheme

        private static var schemeRegistered = false

        /// Registers `app://` with the default web context, once.
        private static func registerScheme() {
            guard !schemeRegistered else { return }
            schemeRegistered = true
            spar_register_scheme { request, _ in
                guard let request else { return }
                let address = UInt(bitPattern: UnsafeMutableRawPointer(request))
                MainActor.assumeIsolated {
                    if let request = UnsafeMutableRawPointer(bitPattern: address) {
                        GtkPage.start(request)
                    }
                }
            }
        }

        /// How many requests of the `app://` scheme the host has been asked to answer, whichever
        /// web view made them; tests read it to see that a remote page's request never arrives.
        package private(set) static var schemeRequests = 0

        private static func start(_ request: UnsafeMutableRawPointer) {
            schemeRequests += 1
            guard let view = spar_request_web_view(request), let page = pages[view] else {
                GtkRequest(request).respond(status: 404, headers: [:], body: Data())
                return
            }
            page.server.start(GtkRequest(request))
        }

        // MARK: Signals

        // GTK calls these on the main thread. Their pointers cross into the main actor as
        // addresses, which are Sendable, and C strings become Swift strings before the hop.

        private static let messageReceived:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> Void = { _, value, view in
                guard let value, let view else { return }
                // The app's session posts its messages as they are; an extension instance's
                // session posts each with its session id.
                let text = take(spar_js_string(value))
                let session = take(spar_js_string_property(value, "session"))
                let message = take(spar_js_string_property(value, "message"))
                let address = UInt(bitPattern: view)
                MainActor.assumeIsolated {
                    guard let key = UnsafeMutableRawPointer(bitPattern: address),
                        let page = pages[key]
                    else { return }
                    if let text {
                        page.server.receive(text)
                    } else if let session, let message {
                        page.server.receive(message, session: session)
                    }
                }
            }

        private static let decidePolicy:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, UnsafeMutableRawPointer?
            ) -> gboolean = { _, decision, type, view in
                guard let decision, let view, let raw = spar_decision_uri(decision, type) else {
                    return 0
                }
                let url = URL(string: String(cString: raw))
                let address = UInt(bitPattern: view)
                // A link the user followed to a new window opens in the default browser.
                if spar_decision_is_link_window(decision, type) != 0 {
                    MainActor.assumeIsolated {
                        UnsafeMutableRawPointer(bitPattern: address).flatMap { pages[$0] }?.server
                            .openLink(url)
                    }
                    spar_decide(decision, 0)
                    return 1
                }
                // Refused and reported unless it stays within app://spar/; links that would open
                // a new window are refused too.
                let allowed = MainActor.assumeIsolated {
                    UnsafeMutableRawPointer(bitPattern: address).flatMap { pages[$0] }?.server
                        .allows(url) == true
                }
                spar_decide(decision, allowed && spar_decision_is_navigation(type) != 0 ? 1 : 0)
                return 1
            }

        /// A new window the page asked for: none is made. A link the user followed opens in the
        /// default browser, and anything else is refused and reported.
        private static let create:
            @convention(c) (
                UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
            ) -> UnsafeMutableRawPointer? = { _, action, view in
                guard let action, let view, let raw = spar_navigation_action_uri(action) else {
                    return nil
                }
                let url = URL(string: String(cString: raw))
                let isLink = spar_navigation_action_is_link(action) != 0
                let address = UInt(bitPattern: view)
                MainActor.assumeIsolated {
                    guard
                        let server = UnsafeMutableRawPointer(bitPattern: address)
                            .flatMap({ pages[$0] })?.server
                    else { return }
                    if isLink {
                        server.openLink(url)
                    } else {
                        _ = server.allows(url)
                    }
                }
                return nil
            }

        private static let loadChanged:
            @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafeMutableRawPointer?) -> Void = {
                _, event, _ in
                let name = String(cString: spar_load_event_name(event))
                MainActor.assumeIsolated { PageServer.trace("load \(name)") }
            }

        private static let webProcessTerminated:
            @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafeMutableRawPointer?) -> Void = {
                _, reason, _ in
                let text = String(cString: spar_termination_reason(reason))
                MainActor.assumeIsolated { PageServer.trace("web process \(text)") }
            }

        private static let loadFailed:
            @convention(c) (
                UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?, UnsafeMutableRawPointer?,
                UnsafeMutableRawPointer?
            ) -> gboolean = { _, _, uri, error, _ in
                let address = uri.map { String(cString: $0) } ?? "?"
                let message = String(cString: spar_error_message(error))
                MainActor.assumeIsolated {
                    PageServer.trace("load failed for \(address): \(message)")
                }
                return 0
            }

        /// The text of a C string the caller must free, freed.
        private nonisolated static func take(_ raw: UnsafeMutablePointer<CChar>?) -> String? {
            guard let raw else { return nil }
            defer { g_free(raw) }
            return String(cString: raw)
        }
    }

    /// A WebKitGTK scheme request as the server sees it, kept alive until it's answered.
    @MainActor
    private final class GtkRequest: SchemeRequest {
        private var request: UnsafeMutableRawPointer?

        init(_ request: UnsafeMutableRawPointer) {
            g_object_ref(request)
            self.request = request
        }

        var url: URL? {
            guard let request, let raw = spar_request_uri(request) else { return nil }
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
                        spar_finish_request(
                            request, Int32(status), namePointers, valuePointers,
                            Int32(names.count), bytes.baseAddress, gsize(bytes.count))
                    }
                }
            }
            g_object_unref(request)
        }
    }

    /// Calls `body` with the strings as a C array of C strings.
    func withCStrings<Result>(
        _ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>?) -> Result
    ) -> Result {
        let copies = strings.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        let pointers = copies.map { UnsafePointer($0) }
        return pointers.withUnsafeBufferPointer { body($0.baseAddress) }
    }

    /// A script's completion, kept until WebKit calls back.
    private final class EvaluationBox {
        let done: @MainActor (String?) -> Void

        init(_ done: @escaping @MainActor (String?) -> Void) {
            self.done = done
        }
    }
#endif
