#if os(macOS)
    import AppKit
    import SparCore
    import Testing

    @testable import SparHostAppKit
    @testable import SparNative
    @testable import SparUpdates

    @MainActor
    @Suite struct UpdateCommandsTests {
        private struct Commands: SparCore.Commands {
            var body: some SparCore.Commands { UpdateCommands() }
        }

        @Test func theAppMenuHasCheckForUpdatesDisabledWithoutAFeed() throws {
            let bar = MenuBar(appName: "Test", commandSources: [{ Commands() }])
            let appMenu = try #require(bar.menu.items.first?.submenu)
            let item = try #require(appMenu.items.first { $0.title == "Check for Updates…" })
            #expect(!item.isEnabled, "the test runner's bundle names no feed")
            let index = try #require(appMenu.items.firstIndex(of: item))
            #expect(appMenu.items[index - 1].title.hasPrefix("About"), "it follows About")
        }

        @Test func aFeedNeedsItsURLAndItsKey() throws {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-updates-\(UUID().uuidString).bundle")
            defer { try? FileManager.default.removeItem(at: directory) }
            let contents = directory.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            func bundle(_ keys: [String: String]) throws -> Bundle {
                let data = try PropertyListSerialization.data(
                    fromPropertyList: keys.merging([
                        "CFBundleIdentifier": "dev.spar.tests.\(UUID())"
                    ]) { a, _ in a },
                    format: .xml, options: 0)
                try data.write(to: contents.appendingPathComponent("Info.plist"))
                return try #require(Bundle(url: directory))
            }
            #expect(!Updates.hasFeed(try bundle([:])))
            #expect(!Updates.hasFeed(try bundle(["SUFeedURL": "https://example.com/appcast.xml"])))
        }
    }
#endif
