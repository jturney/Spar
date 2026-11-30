import Foundation
import SparCore
import SparHeadless
import Testing

@testable import SparRuntime

/// `Image("name")`: a path under `assets/` with the size a host read from the file's header. The
/// catalog is process-wide, so these run one at a time and put it back.
@MainActor
@Suite(.serialized) struct ImageAssetTests {
    private func withCatalog(
        _ sizes: [String: ImageHeaderSize?], _ body: () throws -> Void
    ) rethrows {
        let before = ImageAssetCatalog.lookup
        ImageAssetCatalog.lookup = { name in
            sizes[name].map { ImageAssetCatalog.Info(size: $0) }
        }
        defer { ImageAssetCatalog.lookup = before }
        try body()
    }

    private func image(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.find(kind: "img"))
    }

    @Test func anAssetIsARelativePathWithItsHeaderSize() throws {
        try withCatalog(["logo.png": ImageHeaderSize(width: 96, height: 64)]) {
            let host = HeadlessHost()
            try host.mount(Image("logo.png", label: "Acme logo"))
            let img = try image(host)
            #expect(img.attributes["src"] == .string("assets/logo.png"))
            #expect(img.attributes["alt"] == .string("Acme logo"))
            #expect(img.attributes["width"] == .string("96"))
            #expect(img.attributes["height"] == .string("64"))
            #expect(img.classes == ["spar-image"])
            #expect(host.warnings.isEmpty)
        }
    }

    @Test func scaleDividesAnAssetsSize() throws {
        try withCatalog(["logo.png": ImageHeaderSize(width: 96, height: 64)]) {
            let host = HeadlessHost()
            try host.mount(Image("logo.png", label: "Acme logo", scale: 2))
            let img = try image(host)
            #expect(img.attributes["width"] == .string("48"))
            #expect(img.attributes["height"] == .string("32"))
        }
    }

    @Test func aDecorativeAssetIsPresentational() throws {
        try withCatalog(["rule.svg": ImageHeaderSize(width: 120, height: 8)]) {
            let host = HeadlessHost()
            try host.mount(Image(decorative: "rule.svg"))
            let img = try image(host)
            #expect(img.attributes["alt"] == .string(""))
            #expect(img.attributes["role"] == .string("presentation"))
            #expect(img.attributes["src"] == .string("assets/rule.svg"))
            #expect(host.warnings.isEmpty)
        }
    }

    @Test func theModifiersApplyToAnAsset() throws {
        try withCatalog(["logo.png": ImageHeaderSize(width: 96, height: 64)]) {
            let host = HeadlessHost()
            try host.mount(Image("logo.png", label: "Logo").resizable().scaledToFill())
            let img = try image(host)
            #expect(img.classes.contains("spar-image-resizable"))
            #expect(img.classes.contains("spar-image-fill"))
        }
    }

    @Test func aMissingAssetIsReportedButStillAsked() throws {
        try withCatalog([:]) {
            let host = HeadlessHost()
            try host.mount(Image("nope.png", label: "Nope"))
            let img = try image(host)
            #expect(img.attributes["src"] == .string("assets/nope.png"))
            #expect(img.attributes["width"] == nil)
            #expect(host.warnings.count == 1)
            #expect(host.warnings.first?.contains("no nope.png") == true)
        }
    }

    @Test func anUnreadableHeaderLeavesTheBoxToTheFrame() throws {
        try withCatalog(["odd.png": ImageHeaderSize?.none]) {
            let host = HeadlessHost()
            try host.mount(Image("odd.png", label: "Odd"))
            let img = try image(host)
            #expect(img.attributes["src"] == .string("assets/odd.png"))
            #expect(img.attributes["width"] == nil)
            #expect(host.warnings.isEmpty)
        }
    }

    @Test func aNameThatIsNotAPlainImageNameDrawsNothing() throws {
        try withCatalog([:]) {
            for name in ["../secret.png", "dir/logo.png", "logo.txt", "logo", "", "a b.png"] {
                let host = HeadlessHost()
                try host.mount(Image(name, label: "Bad"))
                let img = try image(host)
                #expect(img.attributes["src"] == nil, "\(name.debugDescription)")
                #expect(host.warnings.count == 1, "\(name.debugDescription)")
            }
        }
    }

    @Test func aNameWithNonAsciiLettersIsPercentEncoded() throws {
        try withCatalog(["Ünï.png": ImageHeaderSize(width: 4, height: 4)]) {
            let host = HeadlessHost()
            try host.mount(Image("Ünï.png", label: "Accents"))
            #expect(
                try image(host).attributes["src"] == .string("assets/%C3%9Cn%C3%AF.png"))
        }
    }

    @Test func withoutACatalogNothingIsCheckedAndNoSizeIsSent() throws {
        let before = ImageAssetCatalog.lookup
        ImageAssetCatalog.lookup = nil
        defer { ImageAssetCatalog.lookup = before }
        let host = HeadlessHost()
        try host.mount(Image("logo.png", label: "Logo"))
        let img = try image(host)
        #expect(img.attributes["src"] == .string("assets/logo.png"))
        #expect(img.attributes["width"] == nil)
        #expect(host.warnings.isEmpty)
    }

    @Test func aFixedAssetInASmallerFrameWarnsLikeAnyImage() throws {
        try withCatalog(["logo.png": ImageHeaderSize(width: 96, height: 64)]) {
            let host = HeadlessHost()
            try host.mount(Image("logo.png", label: "Logo").frame(width: 40, height: 40))
            #expect(host.warnings.contains { $0.contains("96 by 64") })
        }
    }
}
