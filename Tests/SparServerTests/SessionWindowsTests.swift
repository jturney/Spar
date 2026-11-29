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
