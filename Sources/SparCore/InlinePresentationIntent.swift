// Foundation's InlinePresentationIntent, for the platforms whose Foundation lacks it.
//
// Apple's Foundation has the attribute; the Foundation of Linux, Windows and Wasm doesn't, so an
// AttributedString there has no `inlinePresentationIntent`. Spar declares the same option set,
// key and scope there, so code that sets the attribute compiles on every platform and Text reads
// it the same way.

#if !canImport(Darwin)
    // Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
    #if canImport(FoundationEssentials)
        import FoundationEssentials
    #else
        import Foundation
    #endif

    /// How a run of text is presented inline: emphasized, strongly emphasized, as code, struck
    /// through.
    ///
    /// This stands in for Foundation's `InlinePresentationIntent` where Foundation lacks it: on
    /// Linux, Windows and in WebAssembly. It has the same options, raw values and attribute name
    /// (`NSInlinePresentationIntent`), so an `AttributedString` built on Apple platforms means the
    /// same here, and code such as
    ///
    /// ```swift
    /// name.inlinePresentationIntent = .stronglyEmphasized
    /// ```
    ///
    /// compiles on every platform. On Apple platforms Foundation's own type is used, and this one
    /// doesn't exist. ``Text/init(_:)-(AttributedString)`` reads `stronglyEmphasized`,
    /// `emphasized`, `code` and `strikethrough`.
    public struct InlinePresentationIntent: OptionSet, Hashable, Codable, Sendable {
        /// The options as bits.
        public let rawValue: UInt

        /// Creates options from their bits.
        public init(rawValue: UInt) {
            self.rawValue = rawValue
        }

        /// Emphasized text, usually shown in italics.
        public static let emphasized = InlinePresentationIntent(rawValue: 1 << 0)
        /// Strongly emphasized text, usually shown in bold.
        public static let stronglyEmphasized = InlinePresentationIntent(rawValue: 1 << 1)
        /// Code, usually shown in a monospaced font.
        public static let code = InlinePresentationIntent(rawValue: 1 << 2)
        /// Text struck through.
        public static let strikethrough = InlinePresentationIntent(rawValue: 1 << 5)
        /// A soft line break.
        public static let softBreak = InlinePresentationIntent(rawValue: 1 << 6)
        /// A hard line break.
        public static let lineBreak = InlinePresentationIntent(rawValue: 1 << 7)
        /// Inline HTML.
        public static let inlineHTML = InlinePresentationIntent(rawValue: 1 << 8)
        /// A block of HTML.
        public static let blockHTML = InlinePresentationIntent(rawValue: 1 << 9)
    }

    extension AttributeScopes {
        /// The attributes Spar adds to an `AttributedString` where Foundation lacks them, with
        /// Foundation's own.
        public struct SparAttributes: AttributeScope {
            /// The attribute key of ``InlinePresentationIntent``, named as Foundation names it.
            public enum InlinePresentationIntentAttribute: CodableAttributedStringKey {
                /// The attribute's value.
                public typealias Value = InlinePresentationIntent
                /// The attribute's name, Foundation's.
                public static let name = "NSInlinePresentationIntent"
            }

            /// How a run of text is presented inline; see ``InlinePresentationIntent``.
            public let inlinePresentationIntent: InlinePresentationIntentAttribute
            /// Foundation's attributes, such as `link`.
            public let foundation: FoundationAttributes
        }

        /// The attributes Spar adds; see ``SparAttributes``.
        public var spar: SparAttributes.Type { SparAttributes.self }
    }

    extension AttributeDynamicLookup {
        /// Reads and writes Spar's attributes by name, as `string.inlinePresentationIntent`.
        public subscript<T: AttributedStringKey>(
            dynamicMember keyPath: KeyPath<AttributeScopes.SparAttributes, T>
        ) -> T {
            self[T.self]
        }
    }
#endif
