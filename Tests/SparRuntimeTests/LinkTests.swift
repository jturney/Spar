import Foundation
import SparCore
import SparHeadless
import Testing

@testable import SparRuntime

@MainActor
@Suite struct LinkTests {
    private func attribute(_ node: HeadlessNode?, _ name: String) -> String? {
        node?.attributes[name]?.description
    }

    private func address(_ text: String) -> URL {
        URL(string: text) ?? URL(fileURLWithPath: "/unparsable")
    }

    @Test func aLinkIsAnAnchorThatOpensItsAddressInANewTab() throws {
        let host = HeadlessHost()
        try host.mount(Link("Help", destination: address("https://docs.example/help?q=1")))
        let link = try #require(host.find(kind: "a"))
        #expect(attribute(link, "href") == "https://docs.example/help?q=1")
        #expect(attribute(link, "target") == "_blank")
        #expect(attribute(link, "rel") == "noopener noreferrer")
        #expect(link.classes == ["spar-link"])
        #expect(host.text(of: link) == "Help")
        // The browser follows an anchor itself: no click goes to Swift.
        #expect(link.listeners.isEmpty)
        #expect(host.warnings.isEmpty)
    }

    @Test func aLinkTakesAnyLabelView() throws {
        let host = HeadlessHost()
        try host.mount(
            Link(destination: address("mailto:help@docs.example")) {
                HStack {
                    Text("Write")
                    Text("to us")
                }
            })
        let link = try #require(host.find(kind: "a"))
        #expect(attribute(link, "href") == "mailto:help@docs.example")
        #expect(host.text(of: link).contains("Write"))
        #expect(host.text(of: link).contains("to us"))
    }

    @Test func httpAndMailAddressesAreLinksInAnyLetterCase() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Link("Plain", destination: address("http://docs.example/"))
                Link("Loud", destination: address("HTTPS://docs.example/"))
            })
        let links = host.findAll { $0.kind == "a" }
        #expect(links.count == 2)
        #expect(links.allSatisfy { attribute($0, "href") != nil })
    }

    @Test func aDisabledLinkHasNoAddressAndSaysSo() throws {
        let host = HeadlessHost()
        try host.mount(
            Link("Help", destination: address("https://docs.example/help")).disabled(true))
        let link = try #require(host.find(kind: "a"))
        #expect(attribute(link, "href") == nil)
        #expect(attribute(link, "target") == nil)
        #expect(attribute(link, "aria-disabled") == "true")
        #expect(host.text(of: link) == "Help")
        #expect(host.warnings.isEmpty)
    }

    @Test(arguments: [
        "file:///etc/hosts", "slack://open", "javascript:alert(1)", "ftp://docs.example/",
    ])
    func aLinkToAnotherSchemeShowsItsLabelAndDoesNothing(_ text: String) throws {
        let host = HeadlessHost()
        try host.mount(Link("Open", destination: address(text)))
        let link = try #require(host.find(kind: "a"))
        #expect(attribute(link, "href") == nil)
        #expect(attribute(link, "target") == nil)
        #expect(attribute(link, "aria-disabled") == nil)
        #expect(host.text(of: link) == "Open")
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("inert") == true)
    }

    @Test func aRejectedSchemeIsReportedOnce() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Link("One", destination: address("slack://open"))
                Link("Two", destination: address("slack://open"))
            })
        #expect(host.warnings.count == 1)
    }
}
