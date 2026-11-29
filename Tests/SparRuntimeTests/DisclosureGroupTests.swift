import SparCore
import SparHeadless
import Testing

@MainActor
@Suite struct DisclosureGroupTests {
    private func button(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.findAll { $0.classes.contains("spar-disclosure-button") }.first)
    }

    @Test func aClickShowsTheContentAndAnotherHidesIt() throws {
        let host = HeadlessHost()
        try host.mount(
            DisclosureGroup("Groceries") {
                Text("Bread")
            })
        #expect(try button(host).attributes["aria-expanded"] == .string("false"))
        #expect(host.find(text: "Bread") == nil)
        #expect(host.text(of: try button(host)) == "Groceries")

        try host.click(try button(host))
        #expect(try button(host).attributes["aria-expanded"] == .string("true"))
        #expect(host.find(text: "Bread") != nil)

        try host.click(try button(host))
        #expect(host.find(text: "Bread") == nil)
    }

    @Test func aBoundGroupFollowsItsBindingBothWays() throws {
        struct Screen: View {
            @State var isExpanded = true
            var body: some View {
                VStack {
                    Text(isExpanded ? "open" : "closed")
                    DisclosureGroup(isExpanded: $isExpanded) {
                        Text("Bread")
                    } label: {
                        HStack {
                            Text("Groceries")
                            Spacer()
                            Text("$12.00")
                        }
                    }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Screen())
        #expect(host.find(text: "Bread") != nil)
        #expect(try button(host).attributes["aria-expanded"] == .string("true"))
        try host.click(try button(host))
        #expect(host.find(text: "closed") != nil)
        #expect(host.find(text: "Bread") == nil)
        // The label row holds the whole label, the total too.
        #expect(host.text(of: try button(host)) == "Groceries$12.00")
    }
}
