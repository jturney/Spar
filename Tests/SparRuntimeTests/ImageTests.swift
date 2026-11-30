import Foundation
import SparCore
import SparHeadless
import Testing

@MainActor
@Suite struct ImageTests {
    private func image(_ host: HeadlessHost) throws -> HeadlessNode {
        try #require(host.find(kind: "img"))
    }

    @Test func aLabelledImageIsAnImgWithItsLabelAsAlt() throws {
        let host = HeadlessHost()
        try host.mount(Image(data: TestImages.scene, type: .png, label: "A harbor at dusk"))
        let img = try image(host)
        #expect(img.classes == ["spar-image"])
        #expect(img.attributes["alt"] == .string("A harbor at dusk"))
        #expect(img.attributes["role"] == nil)
        #expect(img.attributes["decoding"] == .string("async"))
        #expect(img.attributes["draggable"] == .string("false"))
        #expect(host.warnings.isEmpty)
    }

    @Test func aDecorativeImageIsPresentational() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: TestImages.scene, type: .png))
        let img = try image(host)
        #expect(img.attributes["alt"] == .string(""))
        #expect(img.attributes["role"] == .string("presentation"))
        #expect(host.warnings.isEmpty)
    }

    @Test func anEmptyLabelIsReportedAndTreatedAsDecoration() throws {
        let host = HeadlessHost()
        try host.mount(Image(data: TestImages.scene, type: .png, label: "  "))
        let img = try image(host)
        #expect(img.attributes["alt"] == .string(""))
        #expect(img.attributes["role"] == .string("presentation"))
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("empty label") == true)
    }

    @Test func theSourceIsADataUrlOfTheBytesWithTheTypesMediaType() throws {
        let bytes = Data([1, 2, 3, 4, 5])
        let expected: [(ImageType, String)] = [
            (.png, "image/png"), (.jpeg, "image/jpeg"), (.gif, "image/gif"),
            (.webp, "image/webp"), (.svg, "image/svg+xml"),
        ]
        for (type, mime) in expected {
            let host = HeadlessHost()
            try host.mount(Image(decorative: bytes, type: type))
            let img = try image(host)
            #expect(img.attributes["src"] == .string("data:\(mime);base64,AQIDBAU="))
        }
    }

    @Test func theHeaderSizeIsSentSoNothingShifts() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: TestImages.scene, type: .png))
        let img = try image(host)
        #expect(img.attributes["width"] == .string("240"))
        #expect(img.attributes["height"] == .string("160"))
    }

    @Test func scaleDividesTheSize() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: TestImages.scene, type: .png, scale: 2))
        let img = try image(host)
        #expect(img.attributes["width"] == .string("120"))
        #expect(img.attributes["height"] == .string("80"))
    }

    @Test func aScaleThatIsNotPositiveIsReportedAndIgnored() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: TestImages.scene, type: .png, scale: 0))
        let img = try image(host)
        #expect(img.attributes["width"] == .string("240"))
        #expect(host.warnings.count == 1)
    }

    @Test func dataThatIsNotThatFormatGetsNoSize() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: Data([1, 2, 3]), type: .png))
        let img = try image(host)
        #expect(img.attributes["width"] == nil)
        #expect(img.attributes["height"] == nil)
    }

    @Test func aFixedImageIsNotFlexible() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: TestImages.scene, type: .png))
        let img = try image(host)
        #expect(!img.classes.contains("spar-fill-h"))
        #expect(!img.classes.contains("spar-fill-v"))
    }

    @Test func scalingModifiersDoNothingToAFixedImage() throws {
        let host = HeadlessHost()
        try host.mount(
            Image(decorative: TestImages.scene, type: .png).scaledToFill().aspectRatio(
                2, contentMode: .fit))
        let img = try image(host)
        #expect(img.classes == ["spar-image"])
        #expect(img.styles["--spar-image-ratio"] == nil)
    }

    @Test func aResizableImageIsFlexibleOnBothAxesAndStretchesUntilToldHowToFit() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: TestImages.scene, type: .png).resizable())
        let img = try image(host)
        #expect(
            img.classes == ["spar-image", "spar-image-resizable", "spar-fill-h", "spar-fill-v"])
    }

    @Test func scaledToFitLetterboxesTheBox() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: TestImages.scene, type: .png).resizable().scaledToFit())
        let img = try image(host)
        #expect(img.classes.contains("spar-image-fit"))
    }

    @Test func scaledToFillCoversTheBox() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: TestImages.scene, type: .png).resizable().scaledToFill())
        let img = try image(host)
        #expect(img.classes.contains("spar-image-fill"))
        #expect(!img.classes.contains("spar-image-fit"))
    }

    @Test func anAspectRatioMakesTheBoxFlexibleAcrossOnly() throws {
        let host = HeadlessHost()
        try host.mount(
            Image(decorative: TestImages.scene, type: .png).resizable().aspectRatio(
                1.5, contentMode: .fill))
        let img = try image(host)
        #expect(img.classes.contains("spar-image-ratio"))
        #expect(img.classes.contains("spar-image-fill"))
        #expect(img.classes.contains("spar-fill-h"))
        #expect(!img.classes.contains("spar-fill-v"))
        #expect(img.styles["--spar-image-ratio"] == .string("1.5"))
    }

    @Test func aBadAspectRatioIsReportedAndIgnored() throws {
        for ratio in [0.0, -1, .infinity, .nan] {
            let host = HeadlessHost()
            try host.mount(
                Image(decorative: TestImages.scene, type: .png).resizable().aspectRatio(
                    ratio, contentMode: .fit))
            let img = try image(host)
            #expect(!img.classes.contains("spar-image-ratio"))
            #expect(img.classes.contains("spar-fill-v"))
            #expect(host.warnings.count == 1)
        }
    }

    @Test func aLargeImageWarnsOnceWithItsSize() throws {
        let host = HeadlessHost()
        let big = Data(count: Image.sizeWarningThreshold + 1)
        try host.mount(
            VStack {
                Image(decorative: big, type: .png)
                Image(decorative: big, type: .png)
            })
        #expect(host.warnings.count == 1)
        let warning = try #require(host.warnings.first)
        #expect(warning.contains("257 KiB"))
        #expect(warning.contains("8 MiB replay window"))
    }

    @Test func anImageAtTheThresholdDoesNotWarn() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: Data(count: Image.sizeWarningThreshold), type: .png))
        #expect(host.warnings.isEmpty)
    }

    @Test func aFrameSmallerThanAFixedImageWarns() throws {
        let host = HeadlessHost()
        try host.mount(
            Image(decorative: TestImages.scene, type: .png).frame(width: 100, height: 100))
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("240 by 160") == true)
    }

    @Test func aFrameThatFitsOrAResizableImageDoesNotWarn() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Image(decorative: TestImages.scene, type: .png).frame(width: 300, height: 200)
                Image(decorative: TestImages.scene, type: .png).resizable().frame(
                    width: 100, height: 100)
            })
        #expect(host.warnings.isEmpty)
    }

    @Test func anAccessibilityLabelModifierNamesTheImageToo() throws {
        let host = HeadlessHost()
        try host.mount(
            Image(data: TestImages.scene, type: .png, label: "Harbor").accessibilityLabel("Pier"))
        let img = try image(host)
        #expect(img.attributes["aria-label"] == .string("Pier"))
        #expect(img.attributes["role"] == .string("img"))
    }

    @Test func changingTheBytesUpdatesTheSource() throws {
        let host = HeadlessHost()
        try host.mount(Image(decorative: TestImages.scene, type: .png))
        let before = try image(host).attributes["src"]
        try host.mount(Image(decorative: TestImages.square, type: .png))
        let after = try image(host).attributes["src"]
        #expect(before != after)
        #expect(try image(host).attributes["width"] == .string("160"))
    }
}

@Suite struct ImageHeaderTests {
    private func png(width: Int, height: Int) -> Data {
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13]
        bytes += Array("IHDR".utf8)
        for value in [width, height] {
            bytes += [
                UInt8(value >> 24 & 255), UInt8(value >> 16 & 255), UInt8(value >> 8 & 255),
                UInt8(value & 255),
            ]
        }
        bytes += [8, 6, 0, 0, 0]
        return Data(bytes)
    }

    private func gif(width: Int, height: Int) -> Data {
        Data(
            Array("GIF89a".utf8) + [
                UInt8(width & 255), UInt8(width >> 8), UInt8(height & 255), UInt8(height >> 8),
            ])
    }

    /// A JPEG with a comment, a quantization table and a Huffman table before its frame header.
    private func jpeg(width: Int, height: Int, marker: UInt8 = 0xC0) -> Data {
        var bytes: [UInt8] = [0xFF, 0xD8]
        bytes += [0xFF, 0xE0, 0x00, 0x10] + [UInt8](repeating: 0, count: 14)
        bytes += [0xFF, 0xDB, 0x00, 0x05, 0, 0, 0]
        bytes += [0xFF, 0xC4, 0x00, 0x04, 0, 0]
        bytes += [
            0xFF, marker, 0x00, 0x11, 8, UInt8(height >> 8), UInt8(height & 255), UInt8(width >> 8),
            UInt8(width & 255), 3,
        ]
        return Data(bytes)
    }

    private func riff(_ chunk: String, _ body: [UInt8]) -> Data {
        Data(
            Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WEBP".utf8) + Array(chunk.utf8) + [
                0, 0, 0, 0,
            ] + body)
    }

    @Test func pngSizeIsInTheHeaderChunk() {
        #expect(
            ImageType.png.headerSize(of: png(width: 1920, height: 1080))
                == ImageHeaderSize(width: 1920, height: 1080))
        #expect(
            ImageType.png.headerSize(of: TestImages.scene)
                == ImageHeaderSize(width: 240, height: 160))
    }

    @Test func gifSizeIsTheLogicalScreen() {
        #expect(
            ImageType.gif.headerSize(of: gif(width: 300, height: 200))
                == ImageHeaderSize(width: 300, height: 200))
    }

    @Test func jpegSizeIsFoundPastTheTablesInAnyFrameHeader() {
        for marker: UInt8 in [0xC0, 0xC1, 0xC2] {
            #expect(
                ImageType.jpeg.headerSize(of: jpeg(width: 640, height: 480, marker: marker))
                    == ImageHeaderSize(width: 640, height: 480))
        }
    }

    @Test func webpLossySizeIsFourteenBits() {
        // The frame tag, the start code, then the sizes with two bits of scale in the top.
        let body: [UInt8] = [0, 0, 0, 0x9D, 0x01, 0x2A, 0x20, 0x41, 0x58, 0x02]
        #expect(
            ImageType.webp.headerSize(of: riff("VP8 ", body))
                == ImageHeaderSize(width: 288, height: 600))
    }

    @Test func webpLosslessSizeIsStoredLessOne() {
        let bits = 99 | 49 << 14
        let body: [UInt8] = [
            0x2F, UInt8(bits & 255), UInt8(bits >> 8 & 255), UInt8(bits >> 16 & 255),
            UInt8(bits >> 24 & 255),
        ]
        #expect(
            ImageType.webp.headerSize(of: riff("VP8L", body) + Data(count: 8))
                == ImageHeaderSize(width: 100, height: 50))
    }

    @Test func webpExtendedSizeIsStoredLessOne() {
        let body: [UInt8] = [0, 0, 0, 0, 0x1F, 0x03, 0, 0xC7, 0x01, 0]
        #expect(
            ImageType.webp.headerSize(of: riff("VP8X", body))
                == ImageHeaderSize(width: 800, height: 456))
    }

    @Test func svgSizeIsItsWidthAndHeightOrItsViewBox() {
        func size(_ text: String) -> ImageHeaderSize? {
            ImageType.svg.headerSize(of: Data(text.utf8))
        }
        #expect(
            size(#"<svg xmlns="http://www.w3.org/2000/svg" width="64" height="32"></svg>"#)
                == ImageHeaderSize(width: 64, height: 32))
        #expect(
            size(#"<svg width='64px' height='32px'/>"#) == ImageHeaderSize(width: 64, height: 32))
        #expect(
            size(#"<?xml version="1.0"?><!-- c --><svg viewBox="0 0 24 12"/>"#)
                == ImageHeaderSize(width: 24, height: 12))
        #expect(
            size(#"<svg viewBox="0,0,24,12" width="100%" height="100%"/>"#)
                == ImageHeaderSize(width: 24, height: 12))
        // `stroke-width` is not `width`.
        #expect(
            size(#"<svg stroke-width="9" viewBox="0 0 10 20"/>"#)
                == ImageHeaderSize(width: 10, height: 20))
        #expect(size(#"<svg/>"#) == nil)
        #expect(size("not an svg") == nil)
    }

    @Test func unreadableOrTruncatedDataGivesNoSize() {
        #expect(ImageType.png.headerSize(of: Data()) == nil)
        #expect(ImageType.png.headerSize(of: Data([0x89, 0x50])) == nil)
        #expect(ImageType.png.headerSize(of: png(width: 0, height: 5)) == nil)
        #expect(ImageType.jpeg.headerSize(of: Data([0xFF, 0xD8, 0xFF])) == nil)
        #expect(ImageType.gif.headerSize(of: Data("GIF89a".utf8)) == nil)
        #expect(ImageType.webp.headerSize(of: Data("RIFF".utf8)) == nil)
        // A type that does not match the bytes reads nothing.
        #expect(ImageType.gif.headerSize(of: png(width: 3, height: 3)) == nil)
    }
}
