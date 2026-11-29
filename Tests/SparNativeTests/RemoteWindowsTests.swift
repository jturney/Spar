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
        /// What its panels answer: the files chosen to open, and where to save.
        var chosen: [String] = []
        var saveTo: String?

        init(_ identity: RemoteWindowIdentity) {
            self.identity = identity
        }

        func deliver(_ message: [String: Any]) { delivered.append(message) }
        func bringToFront() { broughtToFront += 1 }
        func close() { isClosed = true }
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
            for json in [
                "not json", "[]", #"{"ready":false}"#, #"{"perform":"launch"}"#,
                #"{"closeWindow":"../1"}"#,
                #"{"openWindow":{"window":"2","group":"g","title":"t","session":"short"}}"#,
                #"{"openWindow":{"window":"x","group":"g","title":"t","session":"\#(Self.token)"}}"#,
                #"{"ready":true,"ended":true}"#,
                #"{"files":{"method":"readFile","args":[1,2,3]}}"#,
                #"{"files":{"method":"writeFile","args":[1,2,0,[1,2]]}}"#,
                #"{"files":{"method":"launch","args":[]}}"#,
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
