#if !os(WASI)
    import Foundation
    import Testing

    @testable import SparCore

    @Suite struct ImageHeadersTests {
        private func block(of path: String) throws -> String {
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            let start = try #require(text.range(of: "// BEGIN image headers"))
            let end = try #require(text.range(of: "// END image headers"))
            return String(text[start.lowerBound..<end.upperBound])
        }

        /// `spar-web` cannot import SparCore, so its copy of the header reader must not drift.
        @Test func theBrowserPluginsHeaderReaderIsACopyOfTheRuntimes() throws {
            let runtime = try block(of: "Sources/SparCore/ImageHeaders.swift")
            let plugin = try block(of: "Plugins/SparWeb/AssetSizes.swift")
            #expect(runtime == plugin)
            #expect(runtime.contains("enum ImageHeaders"))
        }

        @Test func anAvifSizeIsReadFromItsSpatialExtentsBox() {
            // ftyp, then a meta box holding an ispe box: 4 bytes size, "ispe", flags, 96 by 64.
            var bytes: [UInt8] = [0, 0, 0, 16] + Array("ftypavif".utf8) + [0, 0, 0, 0]
            bytes += [0, 0, 0, 40] + Array("meta".utf8) + [0, 0, 0, 0]
            bytes += [0, 0, 0, 20] + Array("ispe".utf8) + [0, 0, 0, 0, 0, 0, 0, 96, 0, 0, 0, 64]
            let size = ImageType.avif.headerSize(of: Data(bytes))
            #expect(size == ImageHeaderSize(width: 96, height: 64))
            #expect(ImageType.avif.headerSize(of: Data("not avif at all, no way".utf8)) == nil)
        }

        @Test func aFileNamesExtensionPicksItsType() {
            #expect(ImageType(fileName: "a.PNG") == .png)
            #expect(ImageType(fileName: "a.b.jpeg") == .jpeg)
            #expect(ImageType(fileName: "a.avif") == .avif)
            #expect(ImageType(fileName: "png") == nil)
            #expect(ImageType(fileName: ".png") == nil)
            #expect(ImageType(fileName: "a.txt") == nil)
        }

        @Test func anAssetNameIsPlainOrNothing() {
            for name in ["logo.png", "a_b-c.2.svg", "Ünï.png"] {
                #expect(AssetName.isPlain(name), "\(name)")
            }
            for name in [
                "", ".png", "../a.png", "a/b.png", "a b.png", "a\\b.png", "a%2fb.png", "a\0.png",
            ] {
                #expect(!AssetName.isPlain(name), "\(name.debugDescription)")
            }
            #expect(AssetName.path(of: "Ünï.png") == "assets/%C3%9Cn%C3%AF.png")
        }
    }
#endif
