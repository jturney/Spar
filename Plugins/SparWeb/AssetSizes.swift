import Foundation

/// An app's `Assets` folder, copied beside the browser page as `assets/`, with the pictures' sizes
/// in `assets/assets.json` for the page to hand to the app.
///
/// The rules are the ones the desktop hosts and the server serve by (`Sources/SparNative/
/// AppAssets.swift`): plain names, image extensions, and files that stay inside the folder once
/// links are followed. The plugin cannot import Spar's modules, so the header reader below is a
/// copy of `Sources/SparCore/ImageHeaders.swift`, which a test keeps identical.
enum AssetFolder {
    static let types: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "webp": "image/webp", "avif": "image/avif", "svg": "image/svg+xml",
    ]

    static func isPlain(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".")
            && name.unicodeScalars.allSatisfy {
                CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)
            }
    }

    /// Copies the folder's images into `<directory>/assets/` and writes their sizes there.
    static func copy(_ folder: URL, to directory: URL) throws {
        let files = FileManager.default
        let root = folder.resolvingSymlinksInPath().standardizedFileURL
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let destination = directory.appending(component: "assets")
        if files.fileExists(atPath: destination.path) {
            try files.removeItem(at: destination)
        }
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        var sizes: [String: [String: Int]] = [:]
        for name in try files.contentsOfDirectory(atPath: root.path).sorted() {
            let type = name.lastIndex(of: ".").flatMap {
                types[name[name.index(after: $0)...].lowercased()]
            }
            let resolved = root.appending(component: name).resolvingSymlinksInPath()
                .standardizedFileURL
            guard isPlain(name), let type, resolved.path.hasPrefix(prefix),
                (try? resolved.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else {
                print(
                    "spar-web: skipping Assets/\(name): only plain-named image files that stay inside the folder are served"
                )
                continue
            }
            let contents = try Data(contentsOf: resolved)
            try contents.write(to: destination.appending(component: name))
            if let size = ImageHeaders.size(of: contents, mimeType: type) {
                sizes[name] = ["width": size.width, "height": size.height]
            } else {
                sizes[name] = [:]
            }
        }
        var json = try JSONSerialization.data(
            withJSONObject: sizes, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        json.append(0x0A)
        try json.write(to: destination.appending(component: "assets.json"))
    }
}

// BEGIN image headers (Plugins/SparWeb/AssetSizes.swift keeps a copy of this block; a test
// fails if they differ)
/// Reads a picture's pixel size from its first bytes, without decoding it.
enum ImageHeaders {
    /// The size of a picture of the given media type, or `nil` when its header cannot be read.
    static func size(of data: Data, mimeType: String) -> (width: Int, height: Int)? {
        let bytes = [UInt8](data.prefix(mimeType == "image/svg+xml" ? 8192 : 1 << 16))
        let size: (Int, Int)?
        switch mimeType {
        case "image/png": size = pngSize(bytes)
        case "image/jpeg": size = jpegSize(bytes)
        case "image/gif": size = gifSize(bytes)
        case "image/webp": size = webpSize(bytes)
        case "image/avif": size = avifSize(bytes)
        case "image/svg+xml": size = svgSize(bytes)
        default: size = nil
        }
        guard let size, size.0 > 0, size.1 > 0 else { return nil }
        return (size.0, size.1)
    }

    static func big16(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at]) << 8 | Int(b[at + 1])
    }

    static func big32(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at]) << 24 | Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3])
    }

    static func little16(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at + 1]) << 8 | Int(b[at])
    }

    static func little24(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at + 2]) << 16 | Int(b[at + 1]) << 8 | Int(b[at])
    }

    static func pngSize(_ b: [UInt8]) -> (Int, Int)? {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard b.count >= 24, Array(b[0..<8]) == signature, Array(b[12..<16]) == Array("IHDR".utf8)
        else { return nil }
        return (big32(b, 16), big32(b, 20))
    }

    static func gifSize(_ b: [UInt8]) -> (Int, Int)? {
        guard b.count >= 10, Array(b[0..<4]) == Array("GIF8".utf8) else { return nil }
        return (little16(b, 6), little16(b, 8))
    }

    static func jpegSize(_ b: [UInt8]) -> (Int, Int)? {
        guard b.count >= 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var at = 2
        while at + 4 <= b.count {
            guard b[at] == 0xFF else { return nil }
            let marker = b[at + 1]
            if marker == 0xFF {
                at += 1
                continue
            }
            // Markers with no length: stuffed zero, restart markers, start and end of image.
            if marker == 0x00 || marker == 0x01 || (0xD0...0xD9).contains(marker) {
                at += 2
                continue
            }
            let length = big16(b, at + 2)
            // The frame headers: everything from C0 to CF but the table and arithmetic markers.
            if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
                guard at + 9 <= b.count else { return nil }
                return (big16(b, at + 7), big16(b, at + 5))
            }
            guard length >= 2 else { return nil }
            at += 2 + length
        }
        return nil
    }

    static func webpSize(_ b: [UInt8]) -> (Int, Int)? {
        guard b.count >= 30, Array(b[0..<4]) == Array("RIFF".utf8),
            Array(b[8..<12]) == Array("WEBP".utf8)
        else { return nil }
        switch String(decoding: b[12..<16], as: UTF8.self) {
        case "VP8 ":
            // The frame tag, the start code 9d 01 2a, then 14 bit sizes.
            guard b[23] == 0x9D, b[24] == 0x01, b[25] == 0x2A else { return nil }
            return (little16(b, 26) & 0x3FFF, little16(b, 28) & 0x3FFF)
        case "VP8L":
            guard b[20] == 0x2F else { return nil }
            let bits = Int(b[21]) | Int(b[22]) << 8 | Int(b[23]) << 16 | Int(b[24]) << 24
            return ((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1)
        case "VP8X":
            return (little24(b, 24) + 1, little24(b, 27) + 1)
        default:
            return nil
        }
    }

    /// An AVIF file is ISO base media boxes; the first `ispe` (image spatial extents) box has
    /// the width and height after a version and flags word.
    static func avifSize(_ b: [UInt8]) -> (Int, Int)? {
        guard b.count >= 16, Array(b[4..<8]) == Array("ftyp".utf8) else { return nil }
        let marker = Array("ispe".utf8)
        var at = 8
        while at + 16 <= b.count {
            if b[at] == marker[0], b[at + 1] == marker[1], b[at + 2] == marker[2],
                b[at + 3] == marker[3]
            {
                return (big32(b, at + 8), big32(b, at + 12))
            }
            at += 1
        }
        return nil
    }

    /// The first place `needle` occurs in `text`, found with the standard library alone: Foundation's
    /// search is not in the lightweight module a Wasm app links.
    static func find(_ needle: String, in text: Substring) -> Range<String.Index>? {
        guard let first = needle.first else { return nil }
        var from = text.startIndex
        while let candidate = text[from...].firstIndex(of: first) {
            if let end = text.index(candidate, offsetBy: needle.count, limitedBy: text.endIndex),
                text[candidate..<end] == needle
            {
                return candidate..<end
            }
            from = text.index(after: candidate)
        }
        return nil
    }

    /// `text` without the spaces and tabs around it.
    static func trimmed(_ text: String) -> String {
        let blank: (Character) -> Bool = { $0 == " " || $0 == "\t" }
        let head = text.drop(while: blank)
        guard let last = head.lastIndex(where: { !blank($0) }) else { return "" }
        return String(head[...last])
    }

    static func svgSize(_ b: [UInt8]) -> (Int, Int)? {
        let text = String(decoding: b, as: UTF8.self)
        guard let start = find("<svg", in: text[...]),
            let end = text[start.upperBound...].firstIndex(of: ">")
        else { return nil }
        let tag = String(text[start.upperBound..<end])
        func attribute(_ name: String) -> String? {
            var search = tag.startIndex
            while let found = find(name, in: tag[search...]) {
                search = found.upperBound
                // Whole names only: `width` is not the tail of `stroke-width`.
                if found.lowerBound > tag.startIndex {
                    let before = tag[tag.index(before: found.lowerBound)]
                    guard before.isWhitespace else { continue }
                }
                var rest = tag[found.upperBound...].drop { $0.isWhitespace }
                guard rest.first == "=" else { continue }
                rest = rest.dropFirst().drop { $0.isWhitespace }
                guard let quote = rest.first, quote == "\"" || quote == "'" else { continue }
                rest = rest.dropFirst()
                guard let close = rest.firstIndex(of: quote) else { return nil }
                return String(rest[rest.startIndex..<close])
            }
            return nil
        }
        func length(_ text: String?) -> Double? {
            guard var text = text.map({ trimmed($0) }) else { return nil }
            if text.hasSuffix("px") { text.removeLast(2) }
            guard let value = Double(text), value.isFinite, value > 0 else { return nil }
            return value
        }
        if let width = length(attribute("width")), let height = length(attribute("height")) {
            return (Int(width.rounded()), Int(height.rounded()))
        }
        if let box = attribute("viewBox") {
            let parts = box.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap {
                Double($0)
            }
            if parts.count == 4, parts[2] > 0, parts[3] > 0, parts[2].isFinite, parts[3].isFinite {
                return (Int(parts[2].rounded()), Int(parts[3].rounded()))
            }
        }
        return nil
    }
}
// END image headers
