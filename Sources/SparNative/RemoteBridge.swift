// What a desktop app showing a server's app does alike on every platform: the bridge it gives the
// server's page, what the page passes it, and the windows it opens and closes for the session
// (docs/server.md, "Desktop apps on a server").

#if !os(WASI)
    import Foundation
    import SparMenus

    /// Which of a session's windows a desktop app's window is. The first window learns its
    /// session's token when its page first asks for another window.
    package struct RemoteWindowIdentity: Equatable, Sendable {
        package var session: String?
        package var window: String

        package init(session: String?, window: String) {
            self.session = session
            self.window = window
        }

        /// The window every desktop app starts with.
        package static let first = RemoteWindowIdentity(session: nil, window: "1")
    }

    /// What a server's page passes its desktop app (`docs/server.md`, "Desktop apps on a
    /// server"): the session's menus and requests to open, close and carry out, or the page's own
    /// news.
    package enum RemoteBridgeMessage: Equatable, Sendable {
        /// The page is listening for the desktop app's messages.
        case ready
        case menus(RemoteMenuBar)
        case openWindow(RemoteWindowIdentity, group: String, title: String)
        case closeWindow(String)
        /// A standard command chosen in a menu bar the page draws, as on Windows.
        case perform(StandardCommand)
        /// One of the desktop app's own items, chosen in the merged menu bar the page draws, by
        /// the id the desktop app gave it.
        case appCommand(String)
        /// The page's session has gone.
        case ended
        /// One of the app's file calls, which the desktop app runs with its own panels.
        case files(RemoteFileCall)
        /// A request to open a URL in the user's default app, which the desktop app answers.
        case openURL(id: Int, url: URL)
        /// The server's sign-in page asks to sign in through the system's browser, from the page
        /// at this path.
        case signIn(path: String)

        package init?(json: String) {
            guard
                let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8)))
                    as? [String: Any], object.count == 1, let (key, value) = object.first
            else { return nil }
            switch key {
            case "ready" where value as? Bool == true:
                self = .ready
            case "ended" where value as? Bool == true:
                self = .ended
            case "menus":
                guard JSONSerialization.isValidJSONObject(value),
                    let data = try? JSONSerialization.data(withJSONObject: value),
                    let bar = try? JSONDecoder().decode(RemoteMenuBar.self, from: data)
                else { return nil }
                self = .menus(bar)
            case "openWindow":
                guard let fields = value as? [String: Any],
                    let window = fields["window"] as? String, Self.isWindow(window),
                    let session = fields["session"] as? String, Self.isToken(session),
                    let group = fields["group"] as? String,
                    let title = fields["title"] as? String
                else { return nil }
                self = .openWindow(
                    RemoteWindowIdentity(session: session, window: window), group: group,
                    title: title)
            case "closeWindow":
                guard let window = value as? String, Self.isWindow(window) else { return nil }
                self = .closeWindow(window)
            case "files":
                guard JSONSerialization.isValidJSONObject(value),
                    let data = try? JSONSerialization.data(withJSONObject: value),
                    let call = try? JSONDecoder().decode(RemoteFileCall.self, from: data),
                    call.isValid
                else { return nil }
                self = .files(call)
            case "openURL":
                struct Request: Decodable {
                    var id: Int
                    var url: String
                }
                guard let fields = value as? [String: Any],
                    let data = try? JSONSerialization.data(withJSONObject: fields),
                    let request = try? JSONDecoder().decode(Request.self, from: data),
                    let url = URL(string: request.url)
                else { return nil }
                self = .openURL(id: request.id, url: url)
            case "perform":
                guard let name = value as? String, let command = StandardCommand(rawValue: name)
                else { return nil }
                self = .perform(command)
            case "appCommand":
                guard let id = value as? String, id.hasPrefix(MergedMenuBar.idPrefix) else {
                    return nil
                }
                self = .appCommand(id)
            case "desktop":
                guard let fields = value as? [String: Any], fields.count == 1,
                    let path = fields["signIn"] as? String, RemoteSignInAttempt.isSignInPath(path)
                else { return nil }
                self = .signIn(path: path)
            default:
                return nil
            }
        }

        private static func isWindow(_ id: String) -> Bool {
            !id.isEmpty && id.utf8.count <= 6 && id.utf8.allSatisfy { (0x30...0x39).contains($0) }
        }

        private static func isToken(_ token: String) -> Bool {
            token.utf8.count == 32
                && token.utf8.allSatisfy {
                    (0x30...0x39).contains($0) || (0x61...0x66).contains($0)
                }
        }
    }

    extension RemotePolicy {
        /// The server's origin, as `http://host[:port]`, which only the bridge's pages have.
        package var serverOrigin: String? { Self.origin(of: server) }

        /// Whether a page at `url` is the server's own, and so gets the bridge.
        package func isServerPage(_ url: URL?) -> Bool {
            guard let url, let origin = Self.origin(of: url) else { return false }
            return origin == serverOrigin
        }

        /// The script a desktop app runs before each page's own, in the top frame only, that
        /// gives the server's pages `window.sparDesktop`; any other page, such as a sign-in
        /// provider's, gets nothing. `post` is the expression that sends a string to the desktop
        /// app, such as `window.webkit.messageHandlers.sparDesktop.postMessage`.
        package func bridgeScript(
            platform: String, nativeMenus: Bool, drawsBar: Bool = false,
            join: RemoteWindowIdentity?, post: String
        ) -> String {
            let joining =
                join.flatMap { join in
                    join.session.map { #"{"session":"\#($0)","window":"\#(join.window)"}"# }
                } ?? "undefined"
            let origin = serverOrigin ?? ""
            return """
                (() => {
                  if (window.top !== window || location.origin !== \(Self.jsonString(origin))) return;
                  const post = \(post);
                  const bridge = {
                    version: 1, platform: \(Self.jsonString(platform)), menus: \(nativeMenus),
                    \(drawsBar ? "drawsBar: true, " : "")windows: true, files: true, openURL: true, join: \(joining),
                    post: (message) => post(String(message)),
                    signIn: () => post(JSON.stringify({ desktop: { signIn: location.pathname } })),
                    receive: undefined,
                  };
                  Object.defineProperty(window, "sparDesktop", { value: bridge, enumerable: false });
                })();
                """
        }

        /// The script that hands the page a message from its desktop app, if it's listening.
        package static func deliverScript(_ message: [String: Any]) -> String? {
            guard let data = try? JSONSerialization.data(withJSONObject: message) else {
                return nil
            }
            let json = String(decoding: data, as: UTF8.self)
            return
                "window.sparDesktop && window.sparDesktop.receive && window.sparDesktop.receive(\(json));"
        }

        private static func jsonString(_ text: String) -> String {
            let data =
                (try? JSONSerialization.data(
                    withJSONObject: [text], options: .withoutEscapingSlashes))
                ?? Data("[\"\"]".utf8)
            return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
        }
    }

    /// A window of a desktop app showing a server's app, as ``RemoteWindows`` sees it.
    @MainActor
    package protocol RemoteShellWindow: AnyObject {
        /// Which of the session's windows it is.
        var identity: RemoteWindowIdentity { get set }
        /// Hands its page a message from the desktop app.
        func deliver(_ message: [String: Any])
        func bringToFront()
        /// Closes it: its page is told it's leaving, so its session lets it go at once.
        func close()
        /// Shows a page the app made itself, such as the one that waits for a sign-in.
        func showShellPage(_ html: String)
        /// Loads an address of the server's in it.
        func load(_ url: URL)
        /// Asks for files to open, over it; none when the user cancels.
        func openPanel(types: [String], allowsMultiple: Bool) async -> [String]
        /// Asks where to save, over it; `nil` when the user cancels.
        func savePanel(name: String, types: [String]) async -> String?
    }

    /// The windows of a desktop app showing a server's app, and what their pages pass it: the
    /// menus the session sends, the windows it opens and closes, and where the desktop app's
    /// own news goes, such as a menu command or which window is key. Each platform's shell
    /// makes and shows the windows, and draws the menus.
    @MainActor
    package final class RemoteWindows<Window: RemoteShellWindow> {
        package private(set) var windows: [Window] = []
        /// The menu bar last sent, which every window of the session shares.
        package private(set) var menus: RemoteMenuBar?
        /// The window that's key, if one of the app's is.
        package private(set) var key: Window?
        /// The files each window's page opened and is saving, made when it first asks.
        private var files: [ObjectIdentifier: RemoteFiles] = [:]
        /// Opens the URLs a page asks the desktop app to.
        private let openURL: OpenURLService

        /// Makes and shows a window that joins the session as `identity`.
        private let makeWindow:
            @MainActor (RemoteWindowIdentity, _ group: String, _ title: String)
                -> Window?
        /// Draws a menu bar.
        private let showMenus: @MainActor (RemoteMenuBar) -> Void
        /// Carries out a standard command a window's page asks for.
        private let perform: @MainActor (StandardCommand, Window) -> Void
        /// Runs one of the app's own menu items, which the merged bar's drawing page asks for.
        private let appCommand: @MainActor (String, Window) -> Void
        /// Signs a window in through the system's browser, from the server's sign-in page at the
        /// path its page named.
        private let signIn: @MainActor (String, Window) -> Void

        package init(
            openURL: OpenURLService = OpenURLService { _ in false },
            makeWindow: @escaping @MainActor (RemoteWindowIdentity, String, String) -> Window?,
            showMenus: @escaping @MainActor (RemoteMenuBar) -> Void,
            perform: @escaping @MainActor (StandardCommand, Window) -> Void,
            signIn: @escaping @MainActor (String, Window) -> Void = { _, _ in },
            appCommand: @escaping @MainActor (String, Window) -> Void = { _, _ in }
        ) {
            self.openURL = openURL
            self.makeWindow = makeWindow
            self.showMenus = showMenus
            self.perform = perform
            self.signIn = signIn
            self.appCommand = appCommand
        }

        /// A window the shell made; the first is the one it starts with.
        package func add(_ window: Window) {
            windows.append(window)
        }

        /// A window closed.
        package func remove(_ window: Window) {
            windows.removeAll { $0 === window }
            files[ObjectIdentifier(window)] = nil
            if key === window {
                key = nil
            }
        }

        /// A window became key, or stopped being; its page tells the session.
        package func keyChanged(_ window: Window, isKey: Bool) {
            if isKey {
                if let previous = key, previous !== window {
                    previous.deliver(["key": false])
                }
                key = window
            } else if key === window {
                key = nil
            }
            window.deliver(["key": isKey])
        }

        /// The user chose a command in the menu bar: the key window's page tells the session, or,
        /// with none key, any of the session's.
        package func choose(_ command: String) {
            (key ?? windows.first)?.deliver(["command": command])
        }

        /// A message a window's page passed.
        package func received(_ message: RemoteBridgeMessage, from window: Window) {
            switch message {
            case .ready:
                // The page listens now: it learns whether it's key, which it may have become
                // before it was.
                if key === window {
                    window.deliver(["key": true])
                }
            case .menus(let bar):
                // Every window's page passes the same menus; only a newer bar is drawn.
                guard bar.version > (menus?.version ?? 0) else { return }
                menus = bar
                showMenus(bar)
            case .openWindow(let identity, let group, let title):
                if window.identity.window == RemoteWindowIdentity.first.window,
                    window.identity.session == nil
                {
                    window.identity.session = identity.session
                }
                if let open = windows.first(where: { $0.identity == identity }) {
                    open.bringToFront()
                } else if let made = makeWindow(identity, group, title) {
                    windows.append(made)
                }
            case .closeWindow(let id):
                let session = window.identity.session
                for open in windows
                where open.identity.window == id
                    && (open === window || (session != nil && open.identity.session == session))
                {
                    open.close()
                }
            case .perform(let command):
                perform(command, window)
            case .signIn(let path):
                signIn(path, window)
            case .appCommand(let id):
                appCommand(id, window)
            case .files(let call):
                self.files(for: window).run(call)
            case .openURL(let id, let url):
                // A server's app names files on the server's machine, not this one's.
                let service = openURL
                Task { [weak window] in
                    let opened = await service.open(url, allowsFiles: false)
                    window?.deliver(["urlAnswer": ["id": id, "opened": opened]])
                }
            case .ended:
                // The session has gone: the windows it opened close, and the first starts
                // afresh, as its page reloads.
                let session = window.identity.session
                for open in windows where open !== windows.first {
                    if open === window || (session != nil && open.identity.session == session) {
                        open.close()
                    }
                }
                if window === windows.first {
                    window.identity = .first
                    menus = nil
                }
                // The page starts afresh, and its files with it.
                files[ObjectIdentifier(window)] = nil
            }
        }

        /// A window's files, which answer its page.
        private func files(for window: Window) -> RemoteFiles {
            if let files = files[ObjectIdentifier(window)] { return files }
            let files = RemoteFiles(
                openPanel: { [weak window] types, multiple in
                    await window?.openPanel(types: types, allowsMultiple: multiple) ?? []
                },
                savePanel: { [weak window] name, types in
                    await window?.savePanel(name: name, types: types)
                },
                answer: { [weak window] answer in window?.deliver(["fileAnswer": answer]) })
            self.files[ObjectIdentifier(window)] = files
            return files
        }
    }
#endif
