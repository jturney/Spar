import Foundation

/// How an image that is not the shape of its box fills it. See ``Image/scaledToFit()``.
public enum ContentMode: Sendable, Hashable {
    /// The whole image shows, with empty space on the sides where the shapes differ.
    case fit
    /// The image covers the box, and what overhangs is cut.
    case fill
}

/// The format of an image's bytes, which names the media type the page is told.
///
/// The type is the app's statement, never read from the bytes, so data that is not what it
/// claims draws nothing rather than something else. An SVG is drawn as an image, which browsers
/// never run script in and never let load anything: see ``Image``.
public struct ImageType: Sendable, Hashable {
    /// The media type of the `data:` URL.
    package let mimeType: String

    private init(_ mimeType: String) {
        self.mimeType = mimeType
    }

    /// PNG.
    public static let png = ImageType("image/png")
    /// JPEG.
    public static let jpeg = ImageType("image/jpeg")
    /// GIF.
    public static let gif = ImageType("image/gif")
    /// WebP.
    public static let webp = ImageType("image/webp")
    /// SVG, drawn as an image: its scripts do not run and it loads nothing.
    public static let svg = ImageType("image/svg+xml")
}

/// A picture the app supplies as bytes.
///
/// ```swift
/// Image(data: logo, type: .png, label: "Acme logo")
/// Image(decorative: divider, type: .svg)
///
/// Image(data: photo, type: .jpeg, label: "A harbor at dusk")
///     .resizable()
///     .scaledToFill()
///     .frame(width: 160, height: 90)
///     .cornerRadius(.medium)
/// ```
///
/// Every image has a label for assistive technology, or is declared decorative: there is no
/// initializer with neither, so a missing description does not compile. An image is drawn at its
/// pixel size in CSS pixels, divided by `scale`, and is not flexible. With ``resizable()`` it
/// takes the space it is offered, as a flexible view does, and ``scaledToFit()``,
/// ``scaledToFill()`` and ``aspectRatio(_:contentMode:)`` say how the picture sits in that box.
///
/// - Note: The bytes are sent as a `data:` URL, a third larger than the data, and the page keeps
///   the string for the session. In server mode it also counts against the server's replay
///   window (8 MiB), so a page of large images can make a reconnecting client need a new
///   session. The runtime warns about an image over ``Image/sizeWarningThreshold``; keep large
///   pictures out of the view tree.
/// - Note: SVG is drawn through an `img` element, never inserted into the page, so its scripts
///   and external references are inert, which the content security policies (`img-src` allows
///   only the page itself and `data:`) also require.
public struct Image: View, Equatable {
    /// The picture's bytes.
    package let data: Data
    /// The format of the bytes.
    package let type: ImageType
    /// What assistive technology reads, or `nil` for a decorative image.
    package let label: String?
    /// How many pixels of the picture make one CSS pixel.
    package let scale: Double
    /// Whether the image is the size of its box, not of its pixels.
    package let isResizable: Bool
    /// How a resizable image fills a box of another shape, or `nil` for the default, fit.
    package let contentMode: ContentMode?
    /// The ratio of width to height a resizable image's box has, or `nil` for the picture's own.
    package let aspectRatio: Double?

    /// The raw size, in bytes, above which the runtime warns about an image (256 KiB).
    ///
    /// A `data:` URL is a third larger than the data, and every one stays in the page's string
    /// table for the session and in the server's replay window.
    public static let sizeWarningThreshold = 256 * 1024

    /// Creates an image with a description for assistive technology.
    ///
    /// - Parameters:
    ///   - data: The bytes of the picture.
    ///   - type: Their format.
    ///   - label: What the picture shows, as a person who cannot see it would want it said. An
    ///     empty label is a mistake: use ``init(decorative:type:scale:)`` for an image that
    ///     adds nothing.
    ///   - scale: How many pixels of the picture make one CSS pixel; 2 for a `@2x` picture.
    public init(data: Data, type: ImageType, label: String, scale: Double = 1) {
        self.init(
            data: data, type: type, label: label, scale: scale, isResizable: false,
            contentMode: nil, aspectRatio: nil)
    }

    /// Creates an image that only decorates, which assistive technology skips.
    ///
    /// - Parameters:
    ///   - data: The bytes of the picture.
    ///   - type: Their format.
    ///   - scale: How many pixels of the picture make one CSS pixel; 2 for a `@2x` picture.
    public init(decorative data: Data, type: ImageType, scale: Double = 1) {
        self.init(
            data: data, type: type, label: nil, scale: scale, isResizable: false,
            contentMode: nil, aspectRatio: nil)
    }

    private init(
        data: Data, type: ImageType, label: String?, scale: Double, isResizable: Bool,
        contentMode: ContentMode?, aspectRatio: Double?
    ) {
        self.data = data
        self.type = type
        self.label = label
        self.scale = scale
        self.isResizable = isResizable
        self.contentMode = contentMode
        self.aspectRatio = aspectRatio
    }

    /// Makes the image the size of the space it is offered, not of its pixels.
    ///
    /// A resizable image is flexible on both axes, and takes its share like any flexible child.
    /// Without ``scaledToFit()`` or ``scaledToFill()`` it stretches to the box; give it one of
    /// those, or ``aspectRatio(_:contentMode:)``, to keep the picture's proportions. Call it
    /// first, before the other image modifiers.
    public func resizable() -> Image {
        Image(
            data: data, type: type, label: label, scale: scale, isResizable: true,
            contentMode: contentMode, aspectRatio: aspectRatio)
    }

    /// Fits the whole picture in the image's box, keeping its proportions.
    ///
    /// Unlike SwiftUI, the box is not shrunk to the picture's shape: the picture is letterboxed
    /// inside the box the image was offered, so a background fills the whole box. Give the image
    /// a frame, or ``aspectRatio(_:contentMode:)`` with a ratio, for a box of the right shape.
    /// It changes nothing about an image that is not ``resizable()``.
    public func scaledToFit() -> Image {
        aspectRatio(nil, contentMode: .fit)
    }

    /// Fills the image's box with the picture, keeping its proportions and cutting what
    /// overhangs, inside the image's own box.
    ///
    /// It changes nothing about an image that is not ``resizable()``.
    public func scaledToFill() -> Image {
        aspectRatio(nil, contentMode: .fill)
    }

    /// Gives the image's box a ratio of width to height and says how the picture fills it.
    ///
    /// With a ratio the box takes the width it is offered and is that ratio tall, so it is
    /// flexible horizontally and not vertically. A frame that fixes both sizes wins over the
    /// ratio. With `nil` the picture keeps its own proportions. A ratio that is not a positive,
    /// finite number is reported and ignored. It changes nothing about an image that is not
    /// ``resizable()``.
    ///
    /// - Parameters:
    ///   - ratio: Width divided by height, or `nil` for the picture's own.
    ///   - contentMode: Whether the picture fits the box or fills it.
    public func aspectRatio(_ ratio: Double? = nil, contentMode: ContentMode) -> Image {
        Image(
            data: data, type: type, label: label, scale: scale, isResizable: isResizable,
            contentMode: contentMode, aspectRatio: ratio)
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// The size a picture's header gives, read without decoding it.
package struct ImageHeaderSize: Equatable {
    package var width: Int
    package var height: Int

    package init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

extension ImageType {
    /// The pixel size in the header of `data`, or `nil` when it cannot be read.
    ///
    /// PNG, GIF and WebP (lossy, lossless and extended) and JPEG are read from their first
    /// bytes. An SVG's size is its `width` and `height` when both are plain numbers (or in
    /// `px`), else its `viewBox`.
    package func headerSize(of data: Data) -> ImageHeaderSize? {
        let bytes = [UInt8](data.prefix(self == .svg ? 8192 : 1 << 16))
        let size: (Int, Int)?
        switch self {
        case .png: size = Self.pngSize(bytes)
        case .jpeg: size = Self.jpegSize(bytes)
        case .gif: size = Self.gifSize(bytes)
        case .webp: size = Self.webpSize(bytes)
        default: size = Self.svgSize(bytes)
        }
        guard let size, size.0 > 0, size.1 > 0 else { return nil }
        return ImageHeaderSize(width: size.0, height: size.1)
    }

    private static func big16(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at]) << 8 | Int(b[at + 1])
    }

    private static func big32(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at]) << 24 | Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3])
    }

    private static func little16(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at + 1]) << 8 | Int(b[at])
    }

    private static func little24(_ b: [UInt8], _ at: Int) -> Int {
        Int(b[at + 2]) << 16 | Int(b[at + 1]) << 8 | Int(b[at])
    }

    private static func pngSize(_ b: [UInt8]) -> (Int, Int)? {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard b.count >= 24, Array(b[0..<8]) == signature, Array(b[12..<16]) == Array("IHDR".utf8)
        else { return nil }
        return (big32(b, 16), big32(b, 20))
    }

    private static func gifSize(_ b: [UInt8]) -> (Int, Int)? {
        guard b.count >= 10, Array(b[0..<4]) == Array("GIF8".utf8) else { return nil }
        return (little16(b, 6), little16(b, 8))
    }

    private static func jpegSize(_ b: [UInt8]) -> (Int, Int)? {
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

    private static func webpSize(_ b: [UInt8]) -> (Int, Int)? {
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

    private static func svgSize(_ b: [UInt8]) -> (Int, Int)? {
        let text = String(decoding: b, as: UTF8.self)
        guard let start = text.range(of: "<svg"),
            let end = text[start.upperBound...].firstIndex(of: ">")
        else { return nil }
        let tag = String(text[start.upperBound..<end])
        func attribute(_ name: String) -> String? {
            var search = tag.startIndex
            while let found = tag.range(of: name, range: search..<tag.endIndex) {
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
            guard var text = text?.trimmingCharacters(in: .whitespaces) else { return nil }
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
