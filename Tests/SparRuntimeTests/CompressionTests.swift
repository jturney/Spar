import SparCore
import SparHeadless
import Testing

@testable import SparRuntime

@MainActor
@Suite struct CompressionTests {
    private let compress = "spar-compress-h"

    /// The nodes whose first class is `name`.
    private func nodes(_ host: HeadlessHost, _ name: String) -> [HeadlessNode] {
        host.findAll { $0.classes.first == name }
    }

    private func compresses(_ host: HeadlessHost, _ name: String) throws -> Bool {
        try #require(nodes(host, name).first).classes.contains(compress)
    }

    private func compressing(_ host: HeadlessHost) -> [HeadlessNode] {
        host.findAll { $0.classes.contains(compress) }
    }

    @Test func aTextCompresses() throws {
        let host = HeadlessHost()
        try host.mount(Text("a"))
        #expect(try compresses(host, "spar-text"))
    }

    @Test func containersCompressWhereAChildDoes() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                HStack { Text("a") }.padding()
                ZStack { Text("b") }
            })
        #expect(try compresses(host, "spar-vstack"))
        #expect(try compresses(host, "spar-hstack"))
        #expect(try compresses(host, "spar-padding"))
        #expect(try compresses(host, "spar-zstack"))
    }

    @Test func aStackWithoutATextDoesNotCompress() throws {
        let host = HeadlessHost()
        try host.mount(
            HStack {
                EmptyView().frame(width: 10, height: 10)
                Spacer()
                Divider()
            })
        #expect(compressing(host).isEmpty)
    }

    @Test func aGridCompressesWhereACellDoes() throws {
        let host = HeadlessHost()
        try host.mount(Grid { GridRow { Text("a") } })
        #expect(try compresses(host, "spar-grid"))
        try host.update(Grid { GridRow { EmptyView().frame(width: 4, height: 4) } })
        #expect(compressing(host).isEmpty)
    }

    @Test func aWidthFrameBlocksCompression() throws {
        let host = HeadlessHost()
        try host.mount(HStack { Text("a").frame(width: 100) })
        #expect(try !compresses(host, "spar-frame"))
        #expect(try !compresses(host, "spar-hstack"))
        #expect(try compresses(host, "spar-text"), "the text itself is unchanged")
    }

    @Test func aHeightFrameAndAMinimumWidthPassCompressionThrough() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("a").frame(height: 20)
                Text("b").frame(minWidth: 50)
            })
        #expect(nodes(host, "spar-frame").count == 2)
        #expect(nodes(host, "spar-frame").allSatisfy { $0.classes.contains(compress) })
    }

    @Test func aMaximumWidthFrameIsFlexibleAndCompressible() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").frame(maxWidth: .infinity))
        let frame = try #require(nodes(host, "spar-frame").first)
        #expect(frame.classes.contains(compress) && frame.classes.contains("spar-fill-h"))
    }

    @Test func controlsDoNotCompressBecauseTheirLabelDoes() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Button("Save") {}
                Toggle("Notify", isOn: .constant(true))
                Menu("Sort") { Button("Name") {} }
                Spacer()
                Divider()
            })
        #expect(compressing(host).allSatisfy { $0.classes.first == "spar-text" })
        #expect(try !compresses(host, "spar-vstack"))
        #expect(try !compresses(host, "spar-button"))
        #expect(try !compresses(host, "spar-menu-anchor"))
    }

    @Test func aMenuPickerCompressesAndOtherPickersDoNot() throws {
        func picker(_ style: PickerStyle) -> some View {
            Picker("Plan", selection: .constant(1), options: [0, 1]) { PickerOption("\($0)") }
                .pickerStyle(style)
        }
        let menu = HeadlessHost()
        try menu.mount(HStack { picker(.menu) })
        #expect(try compresses(menu, "spar-menu-anchor"))
        #expect(try compresses(menu, "spar-hstack"))
        #expect(try !compresses(menu, "spar-picker-button"))

        for style in [PickerStyle.segmented, .radioGroup] {
            let host = HeadlessHost()
            try host.mount(HStack { picker(style) })
            #expect(compressing(host).isEmpty, "\(style.name)")
        }
    }

    @Test func compressionFollowsAChildInOneFrame() throws {
        struct Screen: View {
            @State private var showText = false

            var body: some View {
                VStack {
                    HStack {
                        if showText {
                            Text("title")
                        }
                        EmptyView().frame(width: 10, height: 10)
                    }
                    Button("Toggle") { showText.toggle() }
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Screen())
        #expect(compressing(host).allSatisfy { $0.classes.first == "spar-text" })
        #expect(try !compresses(host, "spar-hstack"))

        try host.click(host.find(text: "Toggle"))
        let row = try #require(nodes(host, "spar-hstack").first)
        let stack = try #require(nodes(host, "spar-vstack").first)
        let sent = host.lastOps.filter { $0.hasPrefix("setClass") }
        #expect(
            sent.contains(
                "setClass \(row.id.rawValue) \"spar-hstack spar-align-center \(compress)\""))
        #expect(
            sent.contains(
                "setClass \(stack.id.rawValue) \"spar-vstack spar-align-center \(compress)\""))
        #expect(sent.count == 3, "the new text, the row and the column: nothing else changes")

        try host.click(host.find(text: "Toggle"))
        #expect(try !compresses(host, "spar-hstack"))
        #expect(try !compresses(host, "spar-vstack"))
        #expect(host.lastOps.filter { $0.hasPrefix("setClass") }.count == 2)
    }
}
