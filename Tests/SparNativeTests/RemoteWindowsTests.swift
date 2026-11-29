#if !os(WASI)
    import Foundation
    import SparMenus
    import Testing

    @testable import SparNative

    @MainActor
    private final class FakeWindow: RemoteShellWindow {
        var identity: RemoteWindowIdentity
        var delivered: [[String: Any]] = []
        var broughtToFront = 0
        var isClosed = false

        init(_ identity: RemoteWindowIdentity) {
            self.identity = identity
        }

        func deliver(_ message: [String: Any]) { delivered.append(message) }
        func bringToFront() { broughtToFront += 1 }
        func close() { isClosed = true }

        /// What the window's page was told, as JSON text, for comparing.
        var told: [String] {
            delivered.map {
                String(
                    decoding: (try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys))
                        ?? Data(), as: UTF8.self)
            }
        }
    }

    @MainActor
    @Suite struct RemoteWindowsTests {
        private static let token = "0123456789abcdef0123456789abcdef"

        @MainActor
        private final class Shell {
            var made: [FakeWindow] = []
            var drawn: [RemoteMenuBar] = []
            var performed: [StandardCommand] = []
            var windows: RemoteWindows<FakeWindow>!
            let first = FakeWindow(.first)

            init() {
                windows = RemoteWindows(
                    makeWindow: { [unowned self] identity, _, _ in
                        let window = FakeWindow(identity)
                        made.append(window)
                        return window
                    },
                    showMenus: { [unowned self] in drawn.append($0) },
                    perform: { [unowned self] command, _ in performed.append(command) })
                windows.add(first)
            }
        }

        private func message(_ json: String) throws -> RemoteBridgeMessage {
            try #require(RemoteBridgeMessage(json: json))
        }

        @Test func thePagesMessagesParseAndAnythingElseDoesnt() throws {
            #expect(try message(#"{"ready":true}"#) == .ready)
            #expect(try message(#"{"ended":true}"#) == .ended)
            #expect(try message(#"{"closeWindow":"3"}"#) == .closeWindow("3"))
            #expect(try message(#"{"perform":"cut"}"#) == .perform(.cut))
            #expect(
                try message(
                    #"{"openWindow":{"window":"2","group":"Int","title":"Note","session":"\#(Self.token)"}}"#
                )
                    == .openWindow(
                        RemoteWindowIdentity(session: Self.token, window: "2"), group: "Int",
                        title: "Note"))
            #expect(
                try message(#"{"menus":{"version":2,"menus":[{"title":"File","items":[]}]}}"#)
                    == .menus(RemoteMenuBar(version: 2, menus: [.init(title: "File", items: [])])))
            for json in [
                "not json", "[]", #"{"ready":false}"#, #"{"perform":"launch"}"#,
                #"{"closeWindow":"../1"}"#,
                #"{"openWindow":{"window":"2","group":"g","title":"t","session":"short"}}"#,
                #"{"openWindow":{"window":"x","group":"g","title":"t","session":"\#(Self.token)"}}"#,
                #"{"ready":true,"ended":true}"#,
            ] {
                #expect(RemoteBridgeMessage(json: json) == nil, "\(json)")
            }
        }

        @Test func aWindowTheSessionOpensIsMadeOnceAndBroughtToTheFrontAfter() throws {
            let shell = Shell()
            let note = RemoteBridgeMessage.openWindow(
                RemoteWindowIdentity(session: Self.token, window: "2"), group: "Int", title: "Note")
            shell.windows.received(note, from: shell.first)
            shell.windows.received(note, from: shell.first)
            #expect(shell.made.count == 1)
            #expect(shell.made.first?.broughtToFront == 1)
            // The first window learns its session from it.
            #expect(shell.first.identity == RemoteWindowIdentity(session: Self.token, window: "1"))
        }

        @Test func aWindowClosesOnlyForItsOwnSession() throws {
            let shell = Shell()
            shell.windows.received(
                .openWindow(
                    RemoteWindowIdentity(session: Self.token, window: "2"), group: "g", title: "t"),
                from: shell.first)
            let note = try #require(shell.made.first)
            // A page of another session can't close it.
            let stranger = FakeWindow(
                RemoteWindowIdentity(session: "f" + String(Self.token.dropFirst()), window: "5"))
            shell.windows.add(stranger)
            shell.windows.received(.closeWindow("2"), from: stranger)
            #expect(!note.isClosed)
            shell.windows.received(.closeWindow("2"), from: note)
            #expect(note.isClosed)
        }

        @Test func menusAreDrawnOnlyWhenNewer() {
            let shell = Shell()
            let second = RemoteMenuBar(version: 2, menus: [])
            shell.windows.received(.menus(second), from: shell.first)
            shell.windows.received(.menus(RemoteMenuBar(version: 1, menus: [])), from: shell.first)
            shell.windows.received(.menus(second), from: shell.first)
            #expect(shell.drawn == [second])
        }

        @Test func theKeyWindowsPageHearsOfCommandsAndKeyChanges() throws {
            let shell = Shell()
            shell.windows.received(
                .openWindow(
                    RemoteWindowIdentity(session: Self.token, window: "2"), group: "g", title: "t"),
                from: shell.first)
            let note = try #require(shell.made.first)
            shell.windows.keyChanged(shell.first, isKey: true)
            shell.windows.keyChanged(note, isKey: true)
            #expect(shell.first.told == [#"{"key":true}"#, #"{"key":false}"#])
            shell.windows.choose("4.1")
            #expect(note.told == [#"{"key":true}"#, #"{"command":"4.1"}"#])
            // A page that starts listening late learns it's key.
            shell.windows.received(.ready, from: note)
            #expect(note.told.last == #"{"key":true}"#)
        }

        @Test func whenTheSessionEndsItsWindowsCloseAndTheFirstStartsAfresh() throws {
            let shell = Shell()
            shell.windows.received(
                .openWindow(
                    RemoteWindowIdentity(session: Self.token, window: "2"), group: "g", title: "t"),
                from: shell.first)
            shell.windows.received(.menus(RemoteMenuBar(version: 5, menus: [])), from: shell.first)
            let note = try #require(shell.made.first)
            shell.windows.received(.ended, from: shell.first)
            #expect(note.isClosed)
            #expect(!shell.first.isClosed)
            #expect(shell.first.identity == .first)
            // The new session's menus start again from its first version.
            shell.windows.received(.menus(RemoteMenuBar(version: 1, menus: [])), from: shell.first)
            #expect(shell.drawn.map(\.version) == [5, 1])
        }

        @Test func theBridgeIsOnlyForTheServersOwnTopFrame() {
            let policy = RemotePolicy(server: URL(string: "https://stations.example/")!)
            let script = policy.bridgeScript(
                platform: "macOS", nativeMenus: true,
                join: RemoteWindowIdentity(session: Self.token, window: "3"),
                post: "window.webkit.messageHandlers.sparDesktop.postMessage")
            #expect(
                script.contains(
                    #"if (window.top !== window || location.origin !== "https://stations.example") return;"#
                ))
            #expect(script.contains(#"join: {"session":"\#(Self.token)","window":"3"}"#))
            #expect(policy.isServerPage(URL(string: "https://stations.example/a")))
            #expect(!policy.isServerPage(URL(string: "https://login.example/")))
            #expect(!policy.isServerPage(URL(string: "http://stations.example/")))
            #expect(
                RemotePolicy.deliverScript(["key": true])
                    == #"window.sparDesktop && window.sparDesktop.receive && window.sparDesktop.receive({"key":true});"#
            )
        }
    }
#endif
