// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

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
    /// AVIF. Its size is read from the `ispe` box when it is in the first 64 KiB.
    public static let avif = ImageType("image/avif")
    /// SVG, drawn as an image: its scripts do not run and it loads nothing.
    public static let svg = ImageType("image/svg+xml")

    /// The type a file name's extension says, or `nil` for one that is not an image the page
    /// can show: `png`, `jpg`, `jpeg`, `gif`, `webp`, `avif` and `svg`, in any case.
    package init?(fileName: String) {
        guard let dot = fileName.lastIndex(of: "."), dot != fileName.startIndex else {
            return nil
        }
        switch fileName[fileName.index(after: dot)...].lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "gif": self = .gif
        case "webp": self = .webp
        case "avif": self = .avif
        case "svg": self = .svg
        default: return nil
        }
    }
}

/// What the runtime knows of the app's asset files, `Image("logo.png")`'s pictures.
///
/// Each host installs a lookup for its app's `Assets` folder: the native hosts and the server's
/// sessions read the files' headers, and the browser's page reads the sizes `spar-web` wrote.
/// Without a lookup, which is how a headless test runs, an asset's size and existence are not
/// checked.
@MainActor
package enum ImageAssetCatalog {
    /// What a host knows of one asset.
    package struct Info: Equatable, Sendable {
        /// The picture's pixel size, or `nil` when its header cannot be read.
        package var size: ImageHeaderSize?

        package init(size: ImageHeaderSize?) {
            self.size = size
        }
    }

    /// Answers for an asset's file name: its information, or `nil` when the app has no such
    /// asset.
    package static var lookup: (@MainActor (String) -> Info?)?
}

/// The rule for an asset's name: a plain file name, so a request for an asset can never reach
/// another file.
package enum AssetName {
    /// Whether a name is a plain file name: letters, digits, `.`, `_` and `-`, not starting with
    /// a dot.
    package static func isPlain(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".")
            && name.unicodeScalars.allSatisfy {
                isLetterOrDigit($0) || "._-".unicodeScalars.contains($0)
            }
    }

    /// Whether a scalar is a letter, a mark or a number, in any script.
    private static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
            .nonspacingMark, .spacingMark, .enclosingMark,
            .decimalNumber, .letterNumber, .otherNumber:
            true
        default:
            false
        }
    }

    /// The URL the page asks for an asset at, relative to the page: `assets/<name>`. The
    /// renderer resolves it against the page's own address, so a history entry cannot change
    /// where it points.
    package static func path(of name: String) -> String {
        "assets/" + percentEncoded(name)
    }

    /// `name` with every byte that is not an unreserved URL character written as `%XX`.
    private static func percentEncoded(_ name: String) -> String {
        let digits = Array("0123456789ABCDEF")
        var result = ""
        for byte in name.utf8 {
            let unreserved =
                (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A) || byte == 0x2D || byte == 0x2E
                || byte == 0x5F || byte == 0x7E
            if unreserved {
                result.append(Character(Unicode.Scalar(byte)))
            } else {
                result.append("%")
                result.append(digits[Int(byte >> 4)])
                result.append(digits[Int(byte & 0xF)])
            }
        }
        return result
    }
}

/// A picture the app supplies as bytes, or as a file in its `Assets` folder.
///
/// ```swift
/// Image("logo.png", label: "Acme logo")              // a file in the app's Assets folder
/// Image(decorative: "divider-art.svg")
/// Image(data: logo, type: .png, label: "Acme logo")  // bytes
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
/// - Note: An asset is not sent at all: the page asks the host for `assets/<name>`, which the
///   desktop hosts, the server and the browser page each serve from the app's `Assets` folder, so
///   large pictures belong there (`docs/rendering.md`).
/// - Note: Bytes are sent as a `data:` URL, a third larger than the data, and the page keeps
///   the string for the session. In server mode it also counts against the server's replay
///   window (8 MiB), so a page of large images can make a reconnecting client need a new
///   session. The runtime warns about an image over ``Image/sizeWarningThreshold``; keep large
///   pictures out of the view tree.
/// - Note: SVG is drawn through an `img` element, never inserted into the page, so its scripts
///   and external references are inert, which the content security policies (`img-src` allows
///   only the page itself and `data:`) also require. The same holds for an SVG asset.
public struct Image: View, Equatable {
    /// The picture's bytes; empty for an asset.
    package let data: Data
    /// The file name of an asset of the app, or `nil` for an image made from bytes.
    package let asset: String?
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
            data: data, asset: nil, type: type, label: label, scale: scale, isResizable: false,
            contentMode: nil, aspectRatio: nil)
    }

    /// Creates an image from a file in the app's `Assets` folder, with a description for
    /// assistive technology.
    ///
    /// The name is a plain file name with an image extension (`png`, `jpg`, `jpeg`, `gif`,
    /// `webp`, `avif` or `svg`); the folder has no subfolders. A name that is not one, or that
    /// the app has no file for, draws nothing and is reported in development.
    ///
    /// - Parameters:
    ///   - name: The file's name, such as `"logo.png"`.
    ///   - label: What the picture shows. An empty label is a mistake: use
    ///     ``init(decorative:scale:)`` for an image that adds nothing.
    ///   - scale: How many pixels of the picture make one CSS pixel; 2 for a `@2x` picture.
    public init(_ name: String, label: String, scale: Double = 1) {
        self.init(
            data: Data(), asset: name, type: ImageType(fileName: name) ?? .png, label: label,
            scale: scale, isResizable: false, contentMode: nil, aspectRatio: nil)
    }

    /// Creates an image from a file in the app's `Assets` folder that only decorates, which
    /// assistive technology skips.
    ///
    /// - Parameters:
    ///   - name: The file's name, such as `"divider-art.png"`.
    ///   - scale: How many pixels of the picture make one CSS pixel; 2 for a `@2x` picture.
    public init(decorative name: String, scale: Double = 1) {
        self.init(
            data: Data(), asset: name, type: ImageType(fileName: name) ?? .png, label: nil,
            scale: scale, isResizable: false, contentMode: nil, aspectRatio: nil)
    }

    /// Creates an image that only decorates, which assistive technology skips.
    ///
    /// - Parameters:
    ///   - data: The bytes of the picture.
    ///   - type: Their format.
    ///   - scale: How many pixels of the picture make one CSS pixel; 2 for a `@2x` picture.
    public init(decorative data: Data, type: ImageType, scale: Double = 1) {
        self.init(
            data: data, asset: nil, type: type, label: nil, scale: scale, isResizable: false,
            contentMode: nil, aspectRatio: nil)
    }

    private init(
        data: Data, asset: String?, type: ImageType, label: String?, scale: Double,
        isResizable: Bool, contentMode: ContentMode?, aspectRatio: Double?
    ) {
        self.data = data
        self.asset = asset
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
            data: data, asset: asset, type: type, label: label, scale: scale, isResizable: true,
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
            data: data, asset: asset, type: type, label: label, scale: scale,
            isResizable: isResizable, contentMode: contentMode, aspectRatio: ratio)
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
    /// PNG, GIF, WebP (lossy, lossless and extended), AVIF and JPEG are read from their first
    /// bytes. An SVG's size is its `width` and `height` when both are plain numbers (or in
    /// `px`), else its `viewBox`.
    package func headerSize(of data: Data) -> ImageHeaderSize? {
        ImageHeaders.size(of: data, mimeType: mimeType).map {
            ImageHeaderSize(width: $0.width, height: $0.height)
        }
    }
}
