import SparCore
import SparHeadless
import Testing

@testable import SparRuntime

@MainActor
@Suite struct FixedSizeTests {
    private func nodes(_ host: HeadlessHost, _ name: String) -> [HeadlessNode] {
        host.findAll { $0.classes.first == name }
    }

    private func wrapper(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(nodes(host, "spar-fixed-size").first)
    }

    private func first(_ host: HeadlessHost, _ name: String) throws -> HeadlessNode {
        try #require(nodes(host, name).first)
    }

    @Test func fixedSizeFixesBothAxes() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").fixedSize())
        let classes = try wrapper(host).classes
        #expect(classes.contains("spar-fixed-h") && classes.contains("spar-fixed-v"))
    }

    @Test func eachAxisHasItsOwnClass() throws {
        let horizontal = HeadlessHost()
        try horizontal.mount(Text("a").fixedSize(horizontal: true, vertical: false))
        #expect(try wrapper(horizontal).classes.contains("spar-fixed-h"))
        #expect(try !wrapper(horizontal).classes.contains("spar-fixed-v"))

        let vertical = HeadlessHost()
        try vertical.mount(Text("a").fixedSize(horizontal: false, vertical: true))
        #expect(try !wrapper(vertical).classes.contains("spar-fixed-h"))
        #expect(try wrapper(vertical).classes.contains("spar-fixed-v"))

        let neither = HeadlessHost()
        try neither.mount(Text("a").fixedSize(horizontal: false, vertical: false))
        #expect(try wrapper(neither).classes == ["spar-fixed-size", "spar-compress-h"])
    }

    @Test func aFixedWidthBlocksCompression() throws {
        let host = HeadlessHost()
        try host.mount(HStack { Text("a").fixedSize() })
        #expect(try !wrapper(host).classes.contains("spar-compress-h"))
        #expect(try !first(host, "spar-hstack").classes.contains("spar-compress-h"))
        #expect(try first(host, "spar-text").classes.contains("spar-compress-h"))
    }

    @Test func aFixedHeightLeavesCompressionAlone() throws {
        let host = HeadlessHost()
        try host.mount(HStack { Text("a").fixedSize(horizontal: false, vertical: true) })
        #expect(try wrapper(host).classes.contains("spar-compress-h"))
        #expect(try first(host, "spar-hstack").classes.contains("spar-compress-h"))
    }

    @Test func aFixedAxisBlocksFlexibilityOnThatAxisOnly() throws {
        let field = HeadlessHost()
        try field.mount(TextField("Name", text: .constant("")).fixedSize())
        #expect(try !wrapper(field).classes.contains("spar-fill-h"))

        let horizontal = HeadlessHost()
        try horizontal.mount(
            HStack {
                Spacer()
                EmptyView().frame(maxHeight: .infinity)
            }.fixedSize(horizontal: true, vertical: false))
        let fixedAcross = try wrapper(horizontal).classes
        #expect(!fixedAcross.contains("spar-fill-h") && fixedAcross.contains("spar-fill-v"))

        let vertical = HeadlessHost()
        try vertical.mount(
            HStack {
                Spacer()
                EmptyView().frame(maxHeight: .infinity)
            }.fixedSize(horizontal: false, vertical: true))
        let fixedDown = try wrapper(vertical).classes
        #expect(fixedDown.contains("spar-fill-h") && !fixedDown.contains("spar-fill-v"))
    }

    @Test func aFixedWidthBlocksTheShrinkOfAScrollViewInside() throws {
        let host = HeadlessHost()
        try host.mount(HStack { ScrollView(.horizontal) { Text("a") }.fixedSize() })
        #expect(try !wrapper(host).classes.contains("spar-shrink-h"))
        #expect(try !first(host, "spar-hstack").classes.contains("spar-shrink-h"))
    }

    @Test func flexibilityInsideDoesNotReachOutside() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                HStack {
                    Text("a")
                    Spacer()
                }.fixedSize()
            })
        #expect(try !first(host, "spar-vstack").classes.contains("spar-fill-h"))
        #expect(try !first(host, "spar-vstack").classes.contains("spar-compress-h"))
    }

    @Test func fixingAViewUpdatesTheContainersAroundIt() throws {
        struct Screen: View {
            @State private var isFixed = false

            var body: some View {
                VStack {
                    HStack {
                        Text("title").modifier(
                            FixedSizeModifier(horizontal: true, vertical: true), when: isFixed)
                    }
                    Button("Toggle") { isFixed.toggle() }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Screen())
        #expect(try !wrapper(host).classes.contains("spar-fixed-h"))
        #expect(try wrapper(host).classes.contains("spar-compress-h"))

        try host.click(host.find(text: "Toggle"))
        #expect(try wrapper(host).classes.contains("spar-fixed-h"))
        #expect(try !wrapper(host).classes.contains("spar-compress-h"))
        #expect(try !first(host, "spar-hstack").classes.contains("spar-compress-h"))
        #expect(try !first(host, "spar-vstack").classes.contains("spar-compress-h"))

        try host.click(host.find(text: "Toggle"))
        #expect(try first(host, "spar-vstack").classes.contains("spar-compress-h"))
    }
}
