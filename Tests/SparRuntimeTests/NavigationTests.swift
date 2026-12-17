import SparCore
import SparHeadless
import SparProtocol
import Testing

enum Route: Hashable, Codable {
    case record(Int)
    case history(Int)
}

private struct Home: View {
    var body: some View {
        VStack {
            Text("home").navigationTitle("Home")
            NavigationLink("Open 1", value: Route.record(1))
            NavigationLink("Wrong type", value: 5)
        }
    }
}

private struct RecordScreen: View {
    let id: Int
    @State private var count = 0

    var body: some View {
        VStack {
            Text("record \(id), count \(count)").navigationTitle("Record \(id)")
            Button("Count") { count += 1 }
            NavigationLink("History", value: Route.history(id))
        }
    }
}

private struct Navigator: View {
    @State private var path: [Route]

    init(path: [Route] = []) {
        _path = State(wrappedValue: path)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Home()
        } destination: { route in
            switch route {
            case .record(let id): RecordScreen(id: id)
            case .history(let id): Text("history of \(id)").navigationTitle("History \(id)")
            }
        }
    }
}

@MainActor
@Suite struct NavigationTests {
    /// The text of every element that isn't on a hidden screen.
    private func visible(_ host: HeadlessHost) -> [String] {
        host.findAll { node in
            guard node.isText else { return false }
            var current: HeadlessNode? = node
            while let at = current {
                if at.classes.contains("spar-screen-hidden") {
                    return false
                }
                current = host.tree.nodes[at.parent]
            }
            return true
        }
        .compactMap(\.text)
    }

    private func title(_ host: HeadlessHost) -> String? {
        if case .string(let title)? = host.tree.root.attributes["data-spar-title"] {
            return title
        }
        return nil
    }

    private func click(_ host: HeadlessHost, _ label: String) throws {
        let button = host.findAll { $0.kind == "button" && host.text(of: $0) == label }
            .first { node in
                var current: HeadlessNode? = node
                while let at = current {
                    if at.classes.contains("spar-screen-hidden") { return false }
                    current = host.tree.nodes[at.parent]
                }
                return true
            }
        try host.click(button)
        try host.flushUpdates()
    }

    @Test func linksPushAndOnlyTheTopScreenShows() throws {
        let host = HeadlessHost()
        try host.mount(Navigator())
        try host.flushUpdates()
        #expect(visible(host) == ["home", "Open 1", "Wrong type"])
        #expect(title(host) == "Home")

        try click(host, "Open 1")
        #expect(visible(host) == ["record 1, count 0", "Count", "History"])
        #expect(title(host) == "Record 1", "the top screen's title wins")
    }

    @Test func aScreenKeepsItsStateWhileOnThePathAndLosesItWhenItLeaves() throws {
        let host = HeadlessHost()
        try host.mount(Navigator())
        try host.flushUpdates()
        try click(host, "Open 1")
        try click(host, "Count")
        try click(host, "Count")
        try click(host, "History")
        #expect(visible(host) == ["history of 1"])

        host.navigationHistory?.back()
        try host.flushUpdates()
        #expect(visible(host).first == "record 1, count 2", "still on the path, so kept")
        #expect(title(host) == "Record 1")

        host.navigationHistory?.back()
        try host.flushUpdates()
        try click(host, "Open 1")
        #expect(visible(host).first == "record 1, count 0", "it left the path, so it starts again")
    }

    @Test func aSavedPathRestoresTheSameScreen() throws {
        let saved = try JSONCoding.encode([Route.record(7), .history(7)])
        let restored = try JSONCoding.decode([Route].self, from: saved)
        let host = HeadlessHost()
        try host.mount(Navigator(path: restored))
        try host.flushUpdates()
        #expect(visible(host) == ["history of 7"])
        #expect(title(host) == "History 7")
        #expect(
            host.navigationHistory?.canGoBack == false,
            "a restored path is one entry, like a page opened on a deep link")
    }

    @Test func aDeepLinkOpensItsScreen() throws {
        let link = NavigationHistory.fragment(for: try JSONCoding.encode([Route.record(3)]))
        let host = HeadlessHost(location: link)
        try host.mount(Navigator())
        try host.flushUpdates()
        #expect(visible(host).first == "record 3, count 0")
        #expect(host.tree.location == link, "the page's entry is the link")
    }

    @Test func aDeepLinkToSeveralScreensTitlesThePageFromTheTopOne() throws {
        // The two screens mount in one pass, the lower one last; its title must not win.
        let link = NavigationHistory.fragment(
            for: try JSONCoding.encode([Route.record(3), .history(3)]))
        let host = HeadlessHost(location: link)
        try host.mount(Navigator())
        try host.flushUpdates()
        #expect(visible(host) == ["history of 3"])
        #expect(title(host) == "History 3")
    }

    @Test func aSplitViewRendersASidebarBesideADetail() throws {
        let host = HeadlessHost()
        try host.mount(
            NavigationSplitView {
                Text("cities")
            } detail: {
                Navigator()
            })
        let markup = host.markup
        #expect(
            markup.hasPrefix(
                #"<div class="spar-split spar-fill-h spar-fill-v">"#
                    + #"<div class="spar-split-sidebar spar-fill-v"><span class="spar-text spar-compress-h">cities</span></div>"#
                    + #"<div class="spar-split-detail spar-fill-h spar-fill-v"><div class="spar-frame"#
            ))

        // The stack in the detail still titles the page and takes part in history.
        try host.flushUpdates()
        #expect(title(host) == "Home")
        try click(host, "Open 1")
        #expect(title(host) == "Record 1")
        #expect(host.navigationHistory?.canGoBack == true)
    }

    @Test func aLinkThisAppCantReadStartsAtTheRoot() throws {
        let host = HeadlessHost(location: "#/%5Bnot%20json")
        try host.mount(Navigator())
        try host.flushUpdates()
        #expect(visible(host).first == "home")
    }

    @Test func theBrowsersButtonsMoveAlongThePath() throws {
        let host = HeadlessHost()
        try host.mount(Navigator())
        try host.flushUpdates()
        try click(host, "Open 1")
        try click(host, "History")
        #expect(host.tree.pageHistory.count == 3, "each step is a page entry")
        #expect(
            host.tree.location
                == NavigationHistory.fragment(for: #"[{"record":{"_0":1}},{"history":{"_0":1}}]"#))

        try host.browserBack()
        try host.flushUpdates()
        #expect(visible(host).first == "record 1, count 0")
        try host.browserBack()
        try host.flushUpdates()
        #expect(visible(host).first == "home")
        #expect(host.navigationHistory?.canGoBack == false)
        try host.browserForward()
        try host.flushUpdates()
        #expect(visible(host).first == "record 1, count 0")
        #expect(host.tree.pageHistory.count == 3, "moving through history adds no entries")

        try click(host, "Count")
        try host.browserForward()
        try host.flushUpdates()
        #expect(visible(host) == ["history of 1"])
    }

    @Test func aFragmentTypedIntoTheAddressBarOpensItsScreenAndBackReturns() throws {
        let host = HeadlessHost(location: "#/[]")
        try host.mount(Navigator())
        try host.flushUpdates()
        #expect(visible(host).first == "home")

        let path = #"[{"record":{"_0":1}},{"history":{"_0":1}}]"#
        try host.browserNavigate(toFragment: NavigationHistory.fragment(for: path))
        try host.flushUpdates()
        #expect(visible(host) == ["history of 1"])
        #expect(host.tree.location == NavigationHistory.fragment(for: path))
        #expect(host.tree.pageHistory.count == 2, "the browser's entry is kept, not doubled")
        #expect(host.navigationHistory?.canGoBack == true)
        #expect(host.warnings.isEmpty)

        try host.browserBack()
        try host.flushUpdates()
        #expect(visible(host).first == "home")
        #expect(host.navigationHistory?.canGoBack == false)
        try host.browserForward()
        try host.flushUpdates()
        #expect(visible(host) == ["history of 1"])
    }

    @Test func aTypedFragmentDropsTheEntriesAheadOfTheCurrentOne() throws {
        let host = HeadlessHost()
        try host.mount(Navigator())
        try host.flushUpdates()
        try click(host, "Open 1")
        try host.browserBack()
        try host.flushUpdates()
        #expect(host.navigationHistory?.canGoForward == true)

        try host.browserNavigate(
            toFragment: NavigationHistory.fragment(for: #"[{"history":{"_0":4}}]"#))
        try host.flushUpdates()
        #expect(visible(host) == ["history of 4"])
        #expect(host.navigationHistory?.canGoForward == false)
        try host.browserBack()
        try host.flushUpdates()
        #expect(visible(host).first == "home")
    }

    @Test func aTypedFragmentThatIsTheCurrentPathAddsNoEntry() throws {
        let host = HeadlessHost()
        try host.mount(Navigator())
        try host.flushUpdates()
        try click(host, "Open 1")
        let before = host.navigationHistory?.canGoBack
        try host.browserNavigate(toFragment: host.tree.location)
        try host.flushUpdates()
        #expect(visible(host).first == "record 1, count 0")
        #expect(host.navigationHistory?.canGoBack == before)
        host.navigationHistory?.back()
        try host.flushUpdates()
        #expect(visible(host).first == "home")
    }

    @Test func aTypedFragmentThisAppCantReadWarnsAndRestoresTheUrl() throws {
        let host = HeadlessHost(location: "#/[]")
        try host.mount(Navigator())
        try host.flushUpdates()
        try click(host, "Open 1")
        let shown = host.tree.location

        try host.browserNavigate(toFragment: "#/%5Bnot%20json")
        try host.flushUpdates()
        #expect(visible(host).first == "record 1, count 0", "the screen stays")
        #expect(host.tree.location == shown, "the URL is corrected back")
        #expect(host.warnings.count == 1)
        host.navigationHistory?.back()
        try host.flushUpdates()
        #expect(visible(host).first == "home", "history is as it was")
    }

    @Test func aLinkToAValueOfAnotherTypeDoesNothing() throws {
        let host = HeadlessHost()
        try host.mount(Navigator())
        try host.flushUpdates()
        try click(host, "Wrong type")
        #expect(visible(host).first == "home")
        #expect(host.navigationHistory?.canGoBack == false)
    }

    @Test func fragmentsRoundTripThroughPercentEncoding() {
        let path = #"[{"note":{"_0":"naïve \"50%\" #1"}}]"#
        let fragment = NavigationHistory.fragment(for: path)
        #expect(
            !fragment.contains(" ") && !fragment.contains("\"")
                && !fragment.dropFirst().contains("#"))
        #expect(NavigationHistory.path(fromFragment: fragment) == path)
        #expect(NavigationHistory.path(fromFragment: "") == nil)
        #expect(NavigationHistory.path(fromFragment: "#/") == nil)
    }
}
