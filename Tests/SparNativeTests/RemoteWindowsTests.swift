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
        /// The shell pages it was given, and the addresses it was told to load.
        var shown: [String] = []
        var loaded: [URL] = []
        /// What its panels answer: the files chosen to open, and where to save.
        var chosen: [String] = []
        var saveTo: String?

        init(_ identity: RemoteWindowIdentity) {
            self.identity = identity
        }

        func deliver(_ message: [String: Any]) { delivered.append(message) }
        func bringToFront() { broughtToFront += 1 }
        func close() { isClosed = true }
        func showShellPage(_ html: String) { shown.append(html) }
        func load(_ url: URL) { loaded.append(url) }
        func openPanel(types: [String], allowsMultiple: Bool) async -> [String] { chosen }
        func savePanel(name: String, types: [String]) async -> String? { saveTo }

        /// The file answers its page was given, as JSON text, in order.
        var fileAnswers: [String] {
            delivered.compactMap { message in
                guard let answer = message["fileAnswer"] else { return nil }
                return String(
                    decoding: (try? JSONSerialization.data(
                        withJSONObject: answer, options: .sortedKeys)) ?? Data(), as: UTF8.self)
            }
        }

        /// Waits until its page has had `count` file answers, as the files are read and written
        /// off the main actor.
        func waitForFileAnswers(_ count: Int) async {
            for _ in 0..<2000 where fileAnswers.count < count {
                try? await Task.sleep(for: .milliseconds(1))
            }
            #expect(fileAnswers.count >= count, "waiting for \(count) file answers")
        }

        /// The answers to its page's URL requests, as `(id, opened)`, in order.
        var urlAnswers: [(id: Int, opened: Bool)] {
            delivered.compactMap { message in
                guard let answer = message["urlAnswer"] as? [String: Any],
                    let id = answer["id"] as? Int, let opened = answer["opened"] as? Bool
                else { return nil }
                return (id, opened)
            }
        }

        /// Waits until its page has had `count` URL answers.
        func waitForURLAnswers(_ count: Int) async {
            for _ in 0..<2000 where urlAnswers.count < count {
                try? await Task.sleep(for: .milliseconds(1))
            }
            #expect(urlAnswers.count >= count, "waiting for \(count) URL answers")
        }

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
            /// The app's own items the pages asked for, with the window.
            var appCommands: [(id: String, window: FakeWindow)] = []
            /// The sign-ins the pages asked for: the path, and the window.
            var signIns: [(path: String, window: FakeWindow)] = []
            var windows: RemoteWindows<FakeWindow>!
            let first = FakeWindow(.first)
            /// The URLs the desktop app handed to the system, and what the system answers.
            var launched: [String] = []
            var launchAnswer = true

            init() {
                windows = RemoteWindows(
                    openURL: OpenURLService { [unowned self] url in
                        launched.append(url.absoluteString)
                        return launchAnswer
                    },
                    makeWindow: { [unowned self] identity, _, _ in
                        let window = FakeWindow(identity)
                        made.append(window)
                        return window
                    },
                    showMenus: { [unowned self] in drawn.append($0) },
                    perform: { [unowned self] command, _ in performed.append(command) },
                    signIn: { [unowned self] path, window in
                        signIns.append((path, window))
                    },
                    appCommand: { [unowned self] id, window in
                        appCommands.append((id, window))
                    })
                windows.add(first)
            }
        }

        @Test func aPagesSignInRequestReachesTheShellWithItsWindow() throws {
            let shell = Shell()
            shell.windows.received(
                try message(#"{"desktop":{"signIn":"/sign-in"}}"#), from: shell.first)
            #expect(shell.signIns.map(\.path) == ["/sign-in"])
            #expect(shell.signIns.first?.window === shell.first)
        }

        @Test func anAppItemChosenInThePagesBarReachesTheShellWithItsWindow() throws {
            let shell = Shell()
            shell.windows.received(try message(#"{"appCommand":"app:2.5"}"#), from: shell.first)
            #expect(shell.appCommands.map(\.id) == ["app:2.5"])
            #expect(shell.appCommands.first?.window === shell.first)
            // Only the app's own ids are its to run: the session's are the session's.
            for json in [
                #"{"appCommand":"3.1"}"#, #"{"appCommand":5}"#,
                #"{"appCommand":"app:1","ready":true}"#,
            ] {
                #expect(RemoteBridgeMessage(json: json) == nil, "\(json)")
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
                try message(#"{"files":{"method":"chooseFiles","args":[1,"csv,txt",true]}}"#)
                    == .files(
                        RemoteFileCall(
                            method: "chooseFiles", args: [.int(1), .string("csv,txt"), .bool(true)])
                    ))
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
            #expect(
                try message(#"{"openURL":{"id":4,"url":"https://docs.example/help"}}"#)
                    == .openURL(id: 4, url: URL(string: "https://docs.example/help")!))
            for json in [
                #"{"openURL":{"id":"4","url":"https://docs.example/"}}"#,
                #"{"openURL":{"id":true,"url":"https://docs.example/"}}"#,
                #"{"openURL":{"id":4}}"#, #"{"openURL":{"url":"https://docs.example/"}}"#,
                #"{"openURL":"https://docs.example/"}"#, #"{"openURL":{"id":4,"url":7}}"#,
            ] {
                #expect(RemoteBridgeMessage(json: json) == nil, "\(json)")
            }
            for json in [
                "not json", "[]", #"{"ready":false}"#, #"{"perform":"launch"}"#,
                #"{"closeWindow":"../1"}"#,
                #"{"openWindow":{"window":"2","group":"g","title":"t","session":"short"}}"#,
                #"{"openWindow":{"window":"x","group":"g","title":"t","session":"\#(Self.token)"}}"#,
                #"{"ready":true,"ended":true}"#,
                #"{"files":{"method":"readFile","args":[1,2,3]}}"#,
                #"{"files":{"method":"writeFile","args":[1,2,0,[1,2]]}}"#,
                #"{"files":{"method":"launch","args":[]}}"#, #"{"files":"x"}"#, #"{"menus":5}"#,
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

        private func files(_ method: String, _ args: [RemoteFileCall.Argument])
            -> RemoteBridgeMessage
        {
            .files(RemoteFileCall(method: method, args: args))
        }

        @Test func aPageAsksTheDesktopAppToOpenAURLAndIsToldWhetherItDid() async throws {
            let shell = Shell()
            let ask = { (id: Int, address: String) in
                shell.windows.received(
                    .openURL(id: id, url: URL(string: address)!), from: shell.first)
            }
            ask(1, "https://docs.example/help")
            ask(2, "mailto:help@docs.example")
            // A server's app names files on the server's machine, and custom schemes start
            // arbitrary handlers: neither reaches the system.
            ask(3, "file:///etc/hosts")
            ask(4, "slack://open")
            await shell.first.waitForURLAnswers(4)
            #expect(shell.launched == ["https://docs.example/help", "mailto:help@docs.example"])
            let answers = shell.first.urlAnswers.sorted { $0.id < $1.id }
            #expect(answers.map(\.id) == [1, 2, 3, 4])
            #expect(answers.map(\.opened) == [true, true, false, false])

            // The system's own refusal is passed on.
            shell.launchAnswer = false
            ask(5, "https://docs.example/")
            await shell.first.waitForURLAnswers(5)
            #expect(shell.first.urlAnswers.last?.id == 5)
            #expect(shell.first.urlAnswers.last?.opened == false)
        }

        @Test func aPageReadsAFileItsUserChoseInThePanelASliceAtATime() async throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
                "spar-remote-files-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let log = folder.appendingPathComponent("log.csv")
            try Data("a,b\n1,2\n".utf8).write(to: log)

            let shell = Shell()
            shell.first.chosen = [log.path]
            shell.windows.received(
                files("chooseFiles", [.int(1), .string("csv"), .bool(false)]), from: shell.first)
            await shell.first.waitForFileAnswers(1)
            #expect(
                shell.first.fileAnswers == [
                    #"{"files":[{"file":1,"name":"log.csv","size":8}],"id":1}"#
                ])

            shell.windows.received(
                files("readFile", [.int(2), .int(1), .int(4), .int(100)]), from: shell.first)
            await shell.first.waitForFileAnswers(2)
            // "1,2\n"
            #expect(shell.first.fileAnswers.last == #"{"bytes":"MSwyCg==","id":2}"#)

            // Once let go, it can't be read.
            shell.windows.received(files("releaseFile", [.int(1)]), from: shell.first)
            shell.windows.received(
                files("readFile", [.int(3), .int(1), .int(0), .int(4)]), from: shell.first)
            await shell.first.waitForFileAnswers(3)
            #expect(shell.first.fileAnswers.last == #"{"error":"the file isn't open","id":3}"#)
        }

        @Test func aPageSavesAFileInOrderTakingAChunkThatCameTwiceOnce() async throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
                "spar-remote-files-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let notes = folder.appendingPathComponent("notes.txt")

            let shell = Shell()
            shell.first.saveTo = notes.path
            shell.windows.received(
                files("saveFile", [.int(1), .string("x.txt"), .string("txt")]), from: shell.first)
            await shell.first.waitForFileAnswers(1)
            #expect(shell.first.fileAnswers == [#"{"id":1,"name":"notes.txt"}"#])

            // "ab", "cd", then "ab" again, as after a reconnect, then a chunk past a gap.
            for (id, offset, chunk) in [
                (2, 0, "YWI="), (3, 2, "Y2Q="), (4, 0, "YWI="), (5, 9, "eg=="),
            ] {
                shell.windows.received(
                    files("writeFile", [.int(id), .int(1), .int(offset), .string(chunk)]),
                    from: shell.first)
            }
            await shell.first.waitForFileAnswers(5)
            let writes = Set(shell.first.fileAnswers.dropFirst())
            #expect(writes.contains(#"{"id":2}"#))
            #expect(writes.contains(#"{"id":3}"#))
            #expect(writes.contains(#"{"id":4}"#))
            #expect(
                writes.contains(
                    #"{"error":"the file can't be written: a chunk at 9 came, at 4 was next","id":5}"#
                ))
            // Nothing is there until it's finished.
            #expect(!FileManager.default.fileExists(atPath: notes.path))

            shell.windows.received(files("finishFile", [.int(6), .int(1)]), from: shell.first)
            await shell.first.waitForFileAnswers(6)
            #expect(shell.first.fileAnswers.last == #"{"id":6}"#)
            #expect(try String(contentsOf: notes, encoding: .utf8) == "abcd")

            // A save the user cancelled in the panel answers with no name.
            shell.first.saveTo = nil
            shell.windows.received(
                files("saveFile", [.int(7), .string(""), .string("")]), from: shell.first)
            await shell.first.waitForFileAnswers(7)
            #expect(shell.first.fileAnswers.last == #"{"id":7}"#)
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
            // The desktop app opens and saves the app's files with its own panels.
            #expect(script.contains("files: true"))
            #expect(script.contains("openURL: true"))
            // Only a Windows desktop app says it draws the bar in the page.
            #expect(!script.contains("drawsBar"))
            let drawing = policy.bridgeScript(
                platform: "windows", nativeMenus: false, drawsBar: true, join: nil,
                post: "window.chrome.webview.postMessage")
            #expect(drawing.contains("menus: false,"))
            #expect(drawing.contains("drawsBar: true, windows: true"))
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
