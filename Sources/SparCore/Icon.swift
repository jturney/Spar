/// A drawing from Spar's icon set, as large as the text style it sits in and in the text color.
///
/// ```swift
/// Icon(.gear)
/// Icon(.warning, label: "Warning").foregroundStyle(.negative)
/// ```
///
/// An icon is decorative unless it has a label, since most sit beside text that says the same
/// thing: assistive technology skips it. Give it a `label` when it stands alone, and it is read
/// as an image with that name. The icon is `currentColor`, so a foreground style tints it, and
/// `.frame(width:height:)` sizes it.
public struct Icon: View, Equatable {
    /// Which icon to draw.
    package let name: IconName
    /// What assistive technology reads, or `nil` for a decorative icon.
    package let label: String?

    /// Creates an icon.
    ///
    /// - Parameters:
    ///   - name: Which icon to draw.
    ///   - label: What assistive technology reads for the icon, or `nil` if it only decorates.
    public init(_ name: IconName, label: String? = nil) {
        self.name = name
        self.label = label
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// The `use` inside an ``Icon``'s `svg`: it refers to the icon's symbol in the page's sprite.
package struct IconGlyph: View, Equatable {
    package let name: IconName

    package init(_ name: IconName) {
        self.name = name
    }

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}
