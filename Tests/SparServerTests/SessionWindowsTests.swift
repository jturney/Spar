#if !os(WASI) && !os(Windows)
    import Foundation
    import SparApp
    import SparMenus
    import Testing

    @testable import SparServer

    private struct Home: View {
        var body: some View { Text("Home") }
    }

    private struct Page: View {
        let number: Int
        var body: some View { Text("Page \(number)") }
    }

    private struct PagesApp: App {
        var body: some Scene {
            WindowGroup("Home") { Home() }
            WindowGroup("Page", for: Int.self) { number in Page(number: number) }
        }
    }

    @MainActor
    private enum Tally {
        static var bumps = 0
    }

    private struct CommandApp: App {
        var body: some Scene {
            WindowGroup("Home") { Home() }
                .commands {
                    CommandMenu("Station") {
                        Button("Bump") { Tally.bumps += 1 }
                    }
                }
        }
    }

    @MainActor
    @Suite struct SessionWindowsTests {
        /// The session's windows, what it sent each page, and the windows it told the
        /// supervisor to expect.
        private final class Recorder {
            var sent: [(window: String, message: [String: Any])] = []
            var expected: [String] = []
            var reports: [String] = []

            /// The windows it asked the desktop app to open, in order.
            var opened: [String] {
                sent.compactMap { entry in
                    ((entry.message["desktop"] as? [String: Any])?["openWindow"]
                        as? [String: Any])?["window"] as? String
                }
            }
        }

        private func windows(_ recorder: Recorder) throws -> SessionWindows {
            let windows = SessionWindows(
                app: PagesApp.appScenes(),
                send: { recorder.sent.append(($1, $0)) },
                expect: { recorder.expected.append($0) },
                report: { recorder.reports.append($0) })
            return try #require(windows)
        }

        private static let macOS = DesktopClient(
            platform: .macOS, hasNativeMenus: true, opensWindows: true)

        @Test func desktopMessagesParseAsTheTransportDocuments() {
            #expect(
                DesktopMessage([
                    "hello": ["version": 1, "platform": "macOS", "menus": true, "windows": true]
                ]) == .hello(Self.macOS))
            // Windows draws its menus in the page, whatever it says.
            #expect(
                DesktopMessage([
                    "hello": ["version": 1, "platform": "windows", "menus": true, "windows": true]
                ])
                    == .hello(
                        DesktopClient(platform: .windows, hasNativeMenus: false, opensWindows: true)
                    ))
            #expect(DesktopMessage(["key": true]) == .key(true))
            #expect(DesktopMessage(["command": "2.4"]) == .command("2.4"))
            for invalid: Any in [
                ["hello": ["version": 2, "platform": "macOS"]],
                ["hello": ["version": 1, "platform": "beos"]],
                ["key": "yes"],
                ["key": true, "command": "1.0"],
                "key",
            ] {
                #expect(DesktopMessage(invalid) == nil, "\(invalid)")
            }
        }

        private static let drawing = DesktopClient(
            platform: .windows, hasNativeMenus: false, opensWindows: true, drawsBar: true)
        private static let plainWindows = DesktopClient(
            platform: .windows, hasNativeMenus: false, opensWindows: true)

        private func menusSent(_ recorder: Recorder) -> [String] {
            recorder.sent.filter {
                ($0.message["desktop"] as? [String: Any])?["menus"] != nil
            }.map(\.window)
        }

        private func commandApp(_ recorder: Recorder) throws -> SessionWindows {
            let windows = SessionWindows(
                app: CommandApp.appScenes(),
                send: { recorder.sent.append(($1, $0)) },
                expect: { recorder.expected.append($0) },
                report: { recorder.reports.append($0) })
            return try #require(windows)
        }

        /// The ids of the commands the session's last menus sent, by title.
        private func ids(_ recorder: Recorder) throws -> [String: String] {
            let message = try #require(
                recorder.sent.last {
                    ($0.message["desktop"] as? [String: Any])?["menus"] != nil
                })
            let object = try #require((message.message["desktop"] as? [String: Any])?["menus"])
            let bar = try JSONDecoder().decode(
                RemoteMenuBar.self, from: JSONSerialization.data(withJSONObject: object))
            var ids: [String: String] = [:]
            for menu in bar.menus {
                for case .command(let id, let title, _, _, _) in menu.items { ids[title] = id }
            }
            return ids
        }

        @Test func aWindowsDesktopAppDrawsItsBarOnlyWhenItSaysSo() {
            let hello: [String: Any] = [
                "version": 1, "platform": "windows", "menus": false, "windows": true,
                "drawsBar": true,
            ]
            #expect(DesktopMessage(["hello": hello]) == .hello(Self.drawing))
            #expect(Self.drawing.receivesMenus)
            var plain = hello
            plain["drawsBar"] = nil
            #expect(DesktopMessage(["hello": plain]) == .hello(Self.plainWindows))
            #expect(!Self.plainWindows.receivesMenus)
            // Only Windows' page draws a bar, so another platform's flag means nothing.
            var mac = hello
            mac["platform"] = "macOS"
            mac["menus"] = true
            #expect(DesktopMessage(["hello": mac]) == .hello(Self.macOS))
            // A flag that isn't a boolean is not set.
            var odd = hello
            odd["drawsBar"] = "yes"
            #expect(DesktopMessage(["hello": odd]) == .hello(Self.plainWindows))
        }

        @Test func aMergedBarParsesAndAnythingElseDoesnt() {
            let item: [String: Any] = [
                "command": "app:1.0", "title": "Go", "enabled": true, "checked": false,
            ]
            let bar: [String: Any] = [
                "version": 2, "menus": [["title": "Tools", "items": [item]]],
            ]
            let expected = RemoteMenuBar(
                version: 2,
                menus: [
                    .init(
                        title: "Tools",
                        items: [
                            .command(
                                id: "app:1.0", title: "Go", shortcut: nil, isEnabled: true,
                                isOn: false)
                        ])
                ])
            #expect(DesktopMessage(["bar": bar]) == .bar(expected))
            for invalid: Any in [["bar": "x"], ["bar": ["version": 1]], ["bar": bar, "key": true]] {
                #expect(DesktopMessage(invalid) == nil, "\(invalid)")
            }
        }

        @Test func aWindowsDesktopAppThatDrawsItsBarGetsTheMenusAndOneThatDoesntGetsNone() throws {
            let recorder = Recorder()
            let drawing = try windows(recorder)
            drawing.receive(.hello(Self.drawing), from: "1")
            #expect(menusSent(recorder) == ["1"])
            // The page still draws the bar, from the bar it hands back.
            #expect(drawing.client?.hasNativeMenus == false)

            let plain = Recorder()
            let without = try windows(plain)
            without.receive(.hello(Self.plainWindows), from: "1")
            #expect(menusSent(plain).isEmpty)
        }

        @Test func aBarFromAPageThatDoesntDrawOneIsIgnoredAndReported() throws {
            let recorder = Recorder()
            let windows = try windows(recorder)
            windows.receive(.hello(Self.plainWindows), from: "1")
            windows.receive(.bar(RemoteMenuBar(version: 1, menus: [])), from: "1")
            #expect(windows.drawnBar == nil)
            #expect(recorder.reports.count == 1)
        }

        @Test func theDrawnBarIsTheLatestOneNotOlderThanTheSessions() throws {
            let recorder = Recorder()
            let windows = try commandApp(recorder)
            windows.receive(.hello(Self.drawing), from: "1")
            let current = try #require(windows.menusVersion)
            let bar = RemoteMenuBar(version: current, menus: [.init(title: "Tools", items: [])])
            windows.receive(.bar(bar), from: "1")
            #expect(windows.drawnBar == bar)
            // One merged from older menus than the session's latest waits for a newer one.
            let older = RemoteMenuBar(version: current - 1, menus: [])
            windows.receive(.bar(older), from: "1")
            #expect(windows.drawnBar == bar)
        }

        @Test func anItemChosenInTheDrawnBarRunsWhereItBelongs() throws {
            let recorder = Recorder()
            let windows = try commandApp(recorder)
            windows.receive(.hello(Self.drawing), from: "1")
            let bump = try #require(try ids(recorder)["Bump"])
            let before = Tally.bumps
            // The session's own item runs here.
            windows.choose(bump, in: "1")
            #expect(Tally.bumps == before + 1)
            // The desktop app's item is asked of the page, and never run here.
            windows.choose("app:3.1", in: "1")
            let asked = recorder.sent.compactMap {
                ($0.message["desktop"] as? [String: Any])?["appCommand"] as? String
            }
            #expect(asked == ["app:3.1"])
            #expect(Tally.bumps == before + 1)
            // An id that isn't in the bar is reported.
            windows.choose("9.9", in: "1")
            #expect(recorder.reports.count == 1)
        }

        @Test func aDesktopAppIsAskedToOpenAWindowPerValueAndAgainToBringItForward() throws {
            let recorder = Recorder()
            let windows = try windows(recorder)
            windows.receive(.hello(Self.macOS), from: "1")
            windows.open(id: nil, value: AnyHashable(7), from: "1")
            windows.open(id: nil, value: AnyHashable(8), from: "1")
            windows.open(id: nil, value: AnyHashable(7), from: "1")
            #expect(recorder.opened == ["2", "3", "2"])
            #expect(recorder.expected == ["2", "3"])
            #expect(windows.has("2") && windows.has("3"))

            // A window that has gone is opened afresh.
            windows.closed("2")
            windows.open(id: nil, value: AnyHashable(7), from: "1")
            #expect(recorder.opened.last == "4")
        }

        @Test func aSessionOpensAtMostTwentyWindows() throws {
            let recorder = Recorder()
            let windows = try windows(recorder)
            windows.receive(.hello(Self.macOS), from: "1")
            for number in 0..<25 {
                windows.open(id: nil, value: AnyHashable(number), from: "1")
            }
            // The first window and nineteen more.
            #expect(recorder.expected.count == SessionWindows.limit - 1)
            #expect(recorder.reports.contains { $0.contains("at most 20") })
        }

        @Test func aGroupThatDoesntExistOpensNothing() throws {
            let recorder = Recorder()
            let windows = try windows(recorder)
            windows.receive(.hello(Self.macOS), from: "1")
            windows.open(id: "missing", value: nil, from: "1")
            windows.open(id: nil, value: AnyHashable("a string"), from: "1")
            #expect(recorder.opened.isEmpty)
            #expect(recorder.reports.count == 2)
        }

        @Test func aDesktopAppWithNativeMenusGetsThemAndAJoiningWindowToo() throws {
            let recorder = Recorder()
            let windows = try windows(recorder)
            windows.receive(.hello(Self.macOS), from: "1")
            // This app has no commands, so the bar is the standard menus alone.
            let menus = recorder.sent.filter {
                ($0.message["desktop"] as? [String: Any])?["menus"] != nil
            }
            #expect(menus.map(\.window) == ["1"])
            windows.open(id: nil, value: AnyHashable(1), from: "1")
            windows.receive(.hello(Self.macOS), from: "2")
            #expect(
                recorder.sent.filter {
                    ($0.message["desktop"] as? [String: Any])?["menus"] != nil
                }.map(\.window) == ["1", "2"])
        }

        @Test func messagesFromAWindowTheSessionHasntAreIgnored() throws {
            let recorder = Recorder()
            let windows = try windows(recorder)
            windows.receive(.hello(Self.macOS), from: "9")
            #expect(windows.client == nil)
            #expect(recorder.sent.isEmpty)
        }
    }
#endif
