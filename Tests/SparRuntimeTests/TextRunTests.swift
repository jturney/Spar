import Foundation
import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

/// What the views under test saw, kept outside them so a test can read it.
@MainActor
private final class Log {
    var handled: [String] = []
    var opened: [String] = []
}

/// An address for a test; never `nil` for the literals here.
private func address(_ text: String) -> URL {
    URL(string: text) ?? URL(fileURLWithPath: "/")
}

@MainActor
@Suite struct TextRunTests {
    /// The run elements of the one Text in the host, in order.
    private func runs(_ host: HeadlessHost) -> [HeadlessNode] {
        host.findAll { $0.classes.contains("spar-run") }
    }

    /// A node's classes without the one the layout adds to every Text.
    private func own(_ node: HeadlessNode?) -> [String]? {
        node?.classes.filter { $0 != "spar-compress-h" }
    }

    private func attribute(_ node: HeadlessNode?, _ name: String) -> String? {
        node?.attributes[name]?.description
    }

    // MARK: One run renders as it always has

    @Test func aPlainTextIsOneSpanWithItsText() throws {
        let host = HeadlessHost()
        try host.mount(Text("Plain"))
        let text = try #require(host.find(kind: "span"))
        #expect(own(text) == ["spar-text"])
        #expect(runs(host).isEmpty)
        #expect(host.text(of: text) == "Plain")
    }

    @Test func aWholeTextsFontAndColorAreClassesOnItsSpanInTheOrderTheyWereSet() throws {
        // The same classes, in the same order, as the view modifiers sent before Text had its
        // own, so existing fixtures and screenshots don't change.
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("One").font(.title).foregroundStyle(.secondary)
                Text("Two").foregroundStyle(.secondary).font(.caption.monospacedDigit())
                Text("Three").font(.headline).lineLimit(1)
            })
        #expect(
            own(host.find(text: "One"))
                == ["spar-text", "spar-foreground-secondary", "spar-font-title"])
        #expect(
            own(host.find(text: "Two"))
                == [
                    "spar-text", "spar-font-caption", "spar-tabular-nums",
                    "spar-foreground-secondary",
                ])
        let three = try #require(host.find(text: "Three"))
        #expect(own(three)?.first == "spar-text")
        #expect(own(three)?.last == "spar-font-headline")
        #expect(runs(host).isEmpty)
        #expect(host.warnings.isEmpty)
    }

    @Test func textModifiersReturnText() {
        let styled: Text = Text("a").font(.title).foregroundStyle(.secondary).bold().italic()
            .monospaced().strikethrough()
        #expect(styled != Text("a"))
        #expect(Text("a") + Text("b") == Text("a") + Text("b"))
    }

    @Test func theInnerFontAndColorWin() throws {
        let host = HeadlessHost()
        try host.mount(Text("Inner").font(.title).font(.caption).foregroundStyle(.accent))
        #expect(
            own(host.find(text: "Inner"))
                == ["spar-text", "spar-foreground-accent", "spar-font-title"])
    }

    // MARK: Runs

    @Test func concatenatedTextIsOneSpanWithARunEach() throws {
        let host = HeadlessHost()
        try host.mount(Text("A note with a ") + Text("bold").bold() + Text(" word"))
        let text = try #require(host.find(text: "A note with a bold word"))
        #expect(own(text) == ["spar-text"])
        let runs = runs(host)
        #expect(runs.map { host.text(of: $0) } == ["A note with a ", "bold", " word"])
        #expect(runs.map(\.kind) == ["span", "span", "span"])
        #expect(
            runs.map(\.classes) == [["spar-run"], ["spar-run", "spar-run-bold"], ["spar-run"]])
        #expect(runs.allSatisfy { $0.parent == text.id })
    }

    @Test func oneStyledRunHasASpanOfItsOwn() throws {
        let host = HeadlessHost()
        try host.mount(Text("Heading").bold())
        let text = try #require(host.find(kind: "span"))
        #expect(own(text) == ["spar-text"])
        #expect(runs(host).map(\.classes) == [["spar-run", "spar-run-bold"]])
    }

    @Test func eachStyleHasItsClass() throws {
        let host = HeadlessHost()
        try host.mount(
            Text("b").bold() + Text("i").italic() + Text("m").monospaced()
                + Text("s").strikethrough()
                + Text("all").bold().italic().monospaced().strikethrough())
        #expect(
            runs(host).map(\.classes) == [
                ["spar-run", "spar-run-bold"], ["spar-run", "spar-run-italic"],
                ["spar-run", "spar-run-mono"], ["spar-run", "spar-run-strike"],
                [
                    "spar-run", "spar-run-bold", "spar-run-italic", "spar-run-mono",
                    "spar-run-strike",
                ],
            ])
    }

    @Test func aModifierOnConcatenatedTextReachesEveryRunAndTheInnerOneWins() throws {
        let host = HeadlessHost()
        try host.mount(
            (Text("bold ") + Text("plain").bold(false) + Text(" code").monospaced()).bold()
                .monospaced(false))
        #expect(
            runs(host).map(\.classes) == [
                ["spar-run", "spar-run-bold"], ["spar-run"],
                ["spar-run", "spar-run-bold", "spar-run-mono"],
            ])
    }

    @Test func aFontOrColorEveryRunSharesIsOnTheTextAndOthersOnTheirRuns() throws {
        let host = HeadlessHost()
        try host.mount(
            (Text("Total ") + Text("$12").foregroundStyle(.positive).font(.headline)).font(.caption)
        )
        let text = try #require(host.find(text: "Total $12"))
        #expect(own(text) == ["spar-text"])
        #expect(
            runs(host).map(\.classes) == [
                ["spar-run", "spar-font-caption"],
                ["spar-run", "spar-font-headline", "spar-foreground-positive"],
            ])
        let host2 = HeadlessHost()
        try host2.mount((Text("a") + Text("b").bold()).foregroundStyle(.secondary))
        #expect(
            own(host2.find(text: "ab")) == ["spar-text", "spar-foreground-secondary"])
        #expect(runs(host2).map(\.classes) == [["spar-run"], ["spar-run", "spar-run-bold"]])
    }

    @Test func aRunChangesInPlace() throws {
        struct Toggled: View {
            let bold: Bool
            var body: some View { Text("a ") + Text("b").bold(bold) }
        }
        let host = HeadlessHost()
        try host.mount(Toggled(bold: false))
        let before = runs(host).map(\.id)
        try host.update(Toggled(bold: true))
        #expect(runs(host).map(\.id) == before)
        #expect(runs(host).map(\.classes) == [["spar-run"], ["spar-run", "spar-run-bold"]])
    }

    @Test func aMenuItemTitleReadsEveryRun() {
        #expect(plainText(of: Text("Save ") + Text("all").bold()) == "Save all")
    }

    // MARK: Fonts

    @Test func aFontsWeightItalicAndMonospaceAreClasses() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("Heavy").font(.body.weight(.heavy))
                Text("Bold italic").font(.title.bold().italic())
                Text("Code").font(.caption.monospaced())
                Text("View").padding().font(.headline.weight(.ultraLight))
            })
        #expect(
            own(host.find(text: "Heavy")) == [
                "spar-text", "spar-font-body", "spar-font-weight-heavy",
            ])
        #expect(
            own(host.find(text: "Bold italic")) == [
                "spar-text", "spar-font-title", "spar-font-weight-bold", "spar-font-italic",
            ])
        #expect(
            own(host.find(text: "Code")) == ["spar-text", "spar-font-caption", "spar-font-mono"])
        #expect(
            host.findAll { $0.classes.contains("spar-padding") }.first?.classes.contains(
                "spar-font-weight-ultra-light") == true)
    }

    @Test func everyWeightHasItsClass() {
        let weights: [(Font.Weight, String)] = [
            (.ultraLight, "ultra-light"), (.thin, "thin"), (.light, "light"), (.regular, "regular"),
            (.medium, "medium"), (.semibold, "semibold"), (.bold, "bold"), (.heavy, "heavy"),
            (.black, "black"),
        ]
        for (weight, name) in weights {
            #expect(fontClasses(Font.body.weight(weight)).last == "spar-font-weight-\(name)")
        }
    }

    @Test func aViewFontOfNilChangesNothing() throws {
        let host = HeadlessHost()
        let font: Font? = nil
        try host.mount(VStack { Text("Inherited") }.font(font))
        #expect(host.find(kind: "div")?.classes.contains { $0.hasPrefix("spar-font") } == false)
        #expect(own(host.find(text: "Inherited")) == ["spar-text"])
    }

    // MARK: Attributed strings

    @Test func anAttributedStringsIntentsAndLinksBecomeRuns() throws {
        var string = AttributedString("Plain, ")
        var bold = AttributedString("bold")
        bold.inlinePresentationIntent = .stronglyEmphasized
        var italic = AttributedString(" italic")
        italic.inlinePresentationIntent = .emphasized
        var code = AttributedString(" code")
        code.inlinePresentationIntent = .code
        var struck = AttributedString(" struck")
        struck.inlinePresentationIntent = [.strikethrough, .stronglyEmphasized]
        var link = AttributedString(" a link")
        link.link = address("https://docs.example/help")
        string += bold
        string += italic
        string += code
        string += struck
        string += link
        let host = HeadlessHost()
        try host.mount(Text(string))
        let runs = runs(host)
        #expect(
            runs.map { host.text(of: $0) } == [
                "Plain, ", "bold", " italic", " code", " struck", " a link",
            ])
        #expect(
            runs.map(\.classes) == [
                ["spar-run"], ["spar-run", "spar-run-bold"], ["spar-run", "spar-run-italic"],
                ["spar-run", "spar-run-mono"], ["spar-run", "spar-run-bold", "spar-run-strike"],
                ["spar-run", "spar-run-link"],
            ])
        #expect(runs.last?.kind == "a")
        #expect(attribute(runs.last, "href") == "https://docs.example/help")
        #expect(host.warnings.isEmpty)
    }

    @Test func anAttributedStringsOtherAttributesAreIgnoredAndItsRunsJoined() throws {
        var string = AttributedString("one ")
        var other = AttributedString("two")
        other.languageIdentifier = "en"
        string += other
        let host = HeadlessHost()
        try host.mount(Text(string))
        #expect(runs(host).isEmpty)
        #expect(own(host.find(text: "one two")) == ["spar-text"])
    }

    // MARK: Links under the platform's action

    @Test func aWebOrMailLinkRunOpensNativelyAsALinkDoes() throws {
        let host = HeadlessHost()
        try host.mount(
            Text("Read the ") + Text(link: "guide", to: address("https://docs.example/help"))
                + Text(link: "mail", to: address("mailto:help@docs.example")))
        let links = host.findAll { $0.kind == "a" }
        #expect(links.count == 2)
        for link in links {
            #expect(link.classes == ["spar-run", "spar-run-link"])
            #expect(attribute(link, "target") == "_blank")
            #expect(attribute(link, "rel") == "noopener noreferrer")
            #expect(attribute(link, "data-spar-link") == nil)
            #expect(link.listeners["click"] == nil)
        }
        #expect(attribute(links.first, "href") == "https://docs.example/help")
        #expect(attribute(links.last, "href") == "mailto:help@docs.example")
    }

    @Test func aLinkRunToAnotherSchemeIsPlainUnderThePlatformsActionAndWarnsOnce() throws {
        let host = HeadlessHost()
        try host.mount(
            Text(link: "a note", to: address("app://note/7")) + Text(" and ")
                + Text(link: "another", to: address("app://note/8")))
        #expect(host.findAll { $0.kind == "a" }.isEmpty)
        #expect(runs(host).map(\.classes) == [["spar-run"], ["spar-run"], ["spar-run"]])
        #expect(
            host.warnings == [
                "a link in a Text to an address with the scheme app is plain text: only http, https and mailto open unless the app sets its own openURL action"
            ])
    }

    // MARK: Links under the app's action

    private func appAction(_ log: Log, _ result: @escaping @MainActor (URL) -> OpenURLAction.Result)
        -> OpenURLAction
    {
        OpenURLAction { url in
            log.handled.append(url.absoluteString)
            return result(url)
        }
    }

    /// The platform's action, which records what it opens.
    private func platformAction(_ log: Log) -> OpenURLAction {
        OpenURLAction(platform: { url in
            log.opened.append(url.absoluteString)
            return true
        })
    }

    @Test func underTheAppsActionALinkRunIsMarkedAndItsClickReachesTheApp() throws {
        let host = HeadlessHost()
        let log = Log()
        try host.mount(
            (Text("See ") + Text(link: "the note", to: address("app://note/7")))
                .environment(\.openURL, appAction(log) { _ in .handled })
                .environment(\.openURL, platformAction(log)))
        let link = try #require(host.find(kind: "a"))
        #expect(link.classes == ["spar-run", "spar-run-link"])
        #expect(attribute(link, "data-spar-link") == "")
        #expect(attribute(link, "href") == "app://note/7")
        #expect(attribute(link, "target") == nil)
        try host.click(link)
        #expect(log.handled == ["app://note/7"])
        #expect(log.opened.isEmpty)
        #expect(host.warnings.isEmpty)
    }

    @Test func theAppsActionSeesWebLinksToo() throws {
        let host = HeadlessHost()
        let log = Log()
        try host.mount(
            Text(link: "docs", to: address("https://docs.example/help"))
                .environment(\.openURL, appAction(log) { _ in .discarded })
                .environment(\.openURL, platformAction(log)))
        let link = try #require(host.find(kind: "a"))
        #expect(attribute(link, "data-spar-link") == "")
        try host.click(link)
        #expect(log.handled == ["https://docs.example/help"])
        #expect(log.opened.isEmpty)
    }

    @Test func aSystemActionFallsThroughToThePlatform() async throws {
        let host = HeadlessHost()
        let log = Log()
        try host.mount(
            VStack {
                Text(link: "same", to: address("https://docs.example/help"))
                Text(link: "other", to: address("app://help"))
            }
            .environment(
                \.openURL,
                OpenURLAction {
                    $0.scheme == "app"
                        ? .systemAction(address("https://docs.example/app-help")) : .systemAction
                }
            )
            .environment(\.openURL, platformAction(log)))
        let links = host.findAll { $0.kind == "a" }
        try host.click(links.first)
        try host.click(links.last)
        try await host.settle()
        #expect(log.opened == ["https://docs.example/help", "https://docs.example/app-help"])
    }

    @Test func callingTheAppsActionAlsoFallsThrough() async throws {
        struct Caller: View {
            @Environment(\.openURL) private var openURL
            let log: Log
            var body: some View {
                Button("Open") {
                    Task {
                        let opened = await openURL(address("https://docs.example/x"))
                        log.handled.append("opened \(opened)")
                    }
                }
            }
        }
        let host = HeadlessHost()
        let log = Log()
        try host.mount(
            Caller(log: log)
                .environment(\.openURL, OpenURLAction { _ in .systemAction })
                .environment(\.openURL, platformAction(log)))
        try host.click(host.find(kind: "button"))
        try await host.settle()
        #expect(log.opened == ["https://docs.example/x"])
        #expect(log.handled == ["opened true"])
    }

    @Test func aJavaScriptAddressIsNeverAnHref() throws {
        let host = HeadlessHost()
        let log = Log()
        try host.mount(
            Text(link: "run", to: address("javascript:alert(1)"))
                .environment(\.openURL, appAction(log) { _ in .handled }))
        let link = try #require(host.find(kind: "a"))
        #expect(attribute(link, "href") == nil)
        #expect(attribute(link, "tabindex") == "0")
        #expect(attribute(link, "role") == "link")
        try host.click(link)
        #expect(log.handled == ["javascript:alert(1)"])
    }
}

extension Text {
    /// A text that is a link: a run of an attributed string with a link.
    fileprivate init(link title: String, to url: URL) {
        var string = AttributedString(title)
        string.link = url
        self.init(string)
    }
}
