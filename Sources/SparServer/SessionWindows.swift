// A session's windows: the browser tab's one, or a desktop app's several, each with the scene it
// shows; and, for a desktop app, its menu bar and which window is key (docs/server.md, "Desktop
// apps on a server").

#if !os(WASI) && !os(Windows)
    import Foundation
    import SparApp
    import SparMenus
    import SparRuntime

    /// What a desktop app showing the session says it can do, in its first window's
    /// `{"desktop":{"hello":…}}`.
    struct DesktopClient: Equatable {
        /// The desktop app's platform, whose menu conventions it follows.
        let platform: MenuPlatform
        /// Whether it draws a native menu bar from the menus the session sends; otherwise, as on
        /// Windows, the page draws the bar.
        let hasNativeMenus: Bool
        /// Whether it opens more windows when the session asks.
        let opensWindows: Bool
        /// Whether, on Windows, it merges the session's menus with its own and hands the bar
        /// back for the page to draw: the session sends it its menus, as to a native bar.
        let drawsBar: Bool

        /// Whether the session sends it its menus.
        var receivesMenus: Bool { hasNativeMenus || drawsBar }

        init(
            platform: MenuPlatform, hasNativeMenus: Bool, opensWindows: Bool,
            drawsBar: Bool = false
        ) {
            self.platform = platform
            self.hasNativeMenus = hasNativeMenus
            self.opensWindows = opensWindows
            self.drawsBar = drawsBar
        }
    }

    /// A message from a desktop app's page about the desktop app, in `{"desktop":…}`.
    enum DesktopMessage: Equatable {
        case hello(DesktopClient)
        /// Whether the page's window is now the frontmost one.
        case key(Bool)
        /// A menu command the user chose, by the id the session gave it.
        case command(String)
        /// The menu bar the desktop app merged from the session's menus and its own, which the
        /// page draws.
        case bar(RemoteMenuBar)

        init?(_ object: Any?) {
            guard let object = object as? [String: Any], object.count == 1 else { return nil }
            if let hello = object["hello"] as? [String: Any] {
                guard hello["version"] as? Int == 1, let name = hello["platform"] as? String
                else { return nil }
                let platform: MenuPlatform
                switch name {
                case "macOS": platform = .macOS
                case "linux": platform = .linux
                case "windows": platform = .windows
                default: return nil
                }
                let menus = hello["menus"] as? Bool ?? false
                self = .hello(
                    DesktopClient(
                        platform: platform, hasNativeMenus: menus && platform != .windows,
                        opensWindows: hello["windows"] as? Bool ?? false,
                        // Only Windows draws the bar in the page; any other client's is native.
                        drawsBar: platform == .windows && (hello["drawsBar"] as? Bool ?? false)))
            } else if let isKey = object["key"] as? Bool {
                self = .key(isKey)
            } else if let id = object["command"] as? String {
                self = .command(id)
            } else if let bar = object["bar"], JSONSerialization.isValidJSONObject(bar),
                let data = try? JSONSerialization.data(withJSONObject: bar),
                let decoded = try? JSONDecoder().decode(RemoteMenuBar.self, from: data)
            {
                self = .bar(decoded)
            } else {
                return nil
            }
        }
    }

    /// A session's windows, and what a desktop app showing them needs: the scene each window
    /// shows, the window actions in its environment, and the menu bar.
    ///
    /// Window `1` is the one every client starts with, showing the app's first group without a
    /// value type. A desktop app that opens windows gets more: `openWindow` picks the next id,
    /// tells the supervisor to expect it, and asks the desktop app, through the page that asked,
    /// to open a window whose page joins the session as that window.
    @MainActor
    final class SessionWindows {
        /// How many windows a session may have open at once, so a server can't flood a desktop
        /// with them; the supervisor expects no more.
        static let limit = windowsPerSession

        private struct Window {
            let group: any WindowGroupProtocol
            let value: AnyHashable?
            var runtime: Runtime?
            /// Whether its page has said it's in a desktop app.
            var isDesktop = false
        }

        private let app: AppScenes
        private var windows: [String: Window] = [:]
        private var nextWindow = 2
        private(set) var client: DesktopClient?
        private let keyWindow = KeyWindowValues()
        private var key: String?
        private var menus: RemoteMenus?
        /// The merged bar a Windows desktop app sent, which every window's page draws.
        private let drawn: DrawnMenuModel
        /// Sends a page a text message of the session's own.
        private let send: @MainActor ([String: Any], String) -> Void
        /// Tells the supervisor to expect a window.
        private let expect: @MainActor (String) -> Void
        private let report: @MainActor (String) -> Void

        /// `nil`, having reported why, if the app has no group to show first.
        init?(
            app: AppScenes, send: @escaping @MainActor ([String: Any], String) -> Void,
            expect: @escaping @MainActor (String) -> Void,
            report: @escaping @MainActor (String) -> Void
        ) {
            guard let first = app.scenes.windowGroups.first(where: { $0.groupValueType == nil })
            else {
                report("\(app.name) has no WindowGroup without a value type to show")
                return nil
            }
            self.app = app
            drawn = DrawnMenuModel(report: { report("menu bar: \($0)") })
            self.send = send
            self.expect = expect
            self.report = report
            windows["1"] = Window(group: first, value: nil)
        }

        /// The merged menu bar the pages draw, once a Windows desktop app has sent one.
        var drawnBar: RemoteMenuBar? { drawn.bar }

        /// The version of the session's menu bar last sent, or `nil` before one was.
        var menusVersion: Int? { menus?.bar.version }

        /// Whether the session has this window.
        func has(_ window: String) -> Bool { windows[window] != nil }

        // MARK: Roots

        /// What a window shows, mounted when its page says hello: its group's content, with the
        /// window actions, and the app's menu bar in the page when the client draws none.
        func root(for window: String, runtime: Runtime) -> (any View)? {
            guard var state = windows[window],
                let content = state.group.makeView(for: state.value)
            else { return nil }
            state.runtime = runtime
            windows[window] = state
            if key == window {
                keyWindow.follow(runtime)
            }
            let withActions = withWindowActions(content, window: window)
            guard !app.scenes.commandSources.isEmpty else { return withActions }
            if let client, client.hasNativeMenus {
                // The desktop app's own menu bar has the commands, and their shortcuts.
                return withActions
            }
            let page = KeyWindowValues()
            page.follow(runtime)
            let bar: CommandsMenuBar
            if let client, client.platform == .windows {
                let performStandard: @MainActor (StandardCommand) -> Void = {
                    [weak self] command in
                    self?.send(["desktop": ["perform": command.rawValue]], window)
                }
                bar = CommandsMenuBar(
                    appName: app.name, commandSources: app.scenes.commandSources,
                    platform: .windows, keyWindow: page, performStandard: performStandard)
                if client.drawsBar {
                    // The desktop app's merged bar, once it sends one; until then the session's
                    // own, so a slow or older desktop app still has a bar.
                    return withMenuBar(
                        SessionDrawnMenuBar(
                            model: drawn, fallback: bar,
                            choose: { [weak self] id in self?.choose(id, in: window) },
                            performStandard: performStandard),
                        withActions)
                }
            } else {
                bar = CommandsMenuBar(
                    appName: app.name, commandSources: app.scenes.commandSources, platform: .web,
                    keyWindow: page, isShown: app.scenes.browserMenuBar == .visible)
            }
            return withMenuBar(bar, withActions)
        }

        /// The content with `openWindow` and `dismissWindow` that ask the desktop app, when the
        /// client opens windows; a browser tab keeps the defaults, which report a warning.
        private func withWindowActions(_ content: any View, window: String) -> any View {
            guard let client, client.opensWindows else { return content }
            let open = OpenWindowAction { [weak self] id, value in
                self?.open(id: id, value: value, from: window)
            }
            let dismiss = DismissWindowAction { [weak self] in
                self?.send(["desktop": ["closeWindow": window]], window)
            }
            func wrap<Content: View>(_ content: Content) -> any View {
                content
                    .environment(\.openWindow, open)
                    .environment(\.dismissWindow, dismiss)
            }
            return wrap(content)
        }

        // MARK: Messages from the desktop app

        /// A message from a window's page about its desktop app.
        func receive(_ message: DesktopMessage, from window: String) {
            guard windows[window] != nil else { return }
            switch message {
            case .hello(let said):
                windows[window]?.isDesktop = true
                if client == nil {
                    client = said
                    if said.receivesMenus {
                        menus = RemoteMenus(
                            appName: app.name, commandSources: app.scenes.commandSources,
                            keyWindow: keyWindow, platform: said.platform
                        ) { [weak self] bar in
                            self?.sendMenus(bar, to: nil)
                        }
                    }
                } else if let menus {
                    // A window that joins gets the menu bar the others have.
                    sendMenus(menus.bar, to: window)
                }
            case .key(let isKey):
                if isKey {
                    key = window
                    keyWindow.follow(windows[window]?.runtime)
                } else if key == window {
                    key = nil
                    keyWindow.follow(nil)
                }
            case .command(let id):
                if menus?.perform(id) != true {
                    report("ignoring a menu command that isn't in the menu bar: \(id)")
                }
            case .bar(let bar):
                guard client?.drawsBar == true, let menus else {
                    report("ignoring a menu bar from a desktop app that doesn't draw one")
                    return
                }
                // A bar merged from older menus than the session's latest is dropped: the
                // desktop app sends a newer one.
                drawn.draw(bar, session: menus.bar.version)
            }
        }

        /// The user chose an item of the drawn bar: the session's runs here, and the desktop
        /// app's is asked of the page.
        func choose(_ id: String, in window: String) {
            if DrawnMenuModel.isApp(id) {
                send(["desktop": ["appCommand": id]], window)
            } else if menus?.perform(id) != true {
                report("ignoring a menu command that isn't in the menu bar: \(id)")
            }
        }

        /// Sends the menu bar to one window's page, or to every page in a desktop app.
        private func sendMenus(_ bar: RemoteMenuBar, to window: String?) {
            guard let data = try? JSONEncoder().encode(bar),
                let object = try? JSONSerialization.jsonObject(with: data)
            else { return }
            let targets =
                window.map { [$0] } ?? windows.filter(\.value.isDesktop).keys.sorted()
            for target in targets {
                send(["desktop": ["menus": object]], target)
            }
        }

        // MARK: Opening and closing windows

        /// Opens a window of a group, by its id or the type of value it shows, asking the desktop
        /// app through the page of the window that asked; a window already showing the same value
        /// is asked for again, which brings it to the front.
        func open(id: String?, value: AnyHashable?, from window: String) {
            guard let group = app.scenes.group(id: id, value: value) else {
                report(
                    "no WindowGroup for \(id.map { "id \($0)" } ?? value.map { "a value of \(type(of: $0.base))" } ?? "no value")"
                )
                return
            }
            let target: String
            if value != nil,
                let existing = windows.first(where: {
                    $0.value.group.groupID == group.groupID && $0.value.value == value
                })?.key
            {
                target = existing
            } else {
                guard windows.count < Self.limit else {
                    report("not opening another window: a session has at most \(Self.limit)")
                    return
                }
                guard group.makeView(for: value) != nil else {
                    report(
                        "WindowGroup \(group.groupID) can't show \(String(describing: value))")
                    return
                }
                target = String(nextWindow)
                nextWindow += 1
                windows[target] = Window(group: group, value: value)
                expect(target)
            }
            send(
                [
                    "desktop": [
                        "openWindow": [
                            "window": target, "group": group.groupID, "title": group.groupTitle,
                        ]
                    ]
                ], window)
        }

        /// The supervisor says a window's page has gone for good.
        func closed(_ window: String) {
            guard windows.removeValue(forKey: window) != nil else { return }
            if key == window {
                key = nil
                keyWindow.follow(nil)
            }
        }
    }
#endif
