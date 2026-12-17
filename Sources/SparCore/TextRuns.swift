// Styled runs of text: concatenation, the modifiers that return Text, and attributed strings.

// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// One run of a ``Text``: a string and its own styles.
///
/// A style left `nil` is unset, so a modifier further out may still set it.
package struct TextRun: Equatable, Sendable {
    /// Which of the styles a whole Text shares are on a run, for the order the runtime names them.
    package enum SharedStyle: Equatable, Sendable {
        case font, foreground
    }

    package var content: String
    package var isBold: Bool?
    package var isItalic: Bool?
    package var isMonospaced: Bool?
    package var isStrikethrough: Bool?
    package var font: Font?
    package var foreground: ForegroundStyle?
    /// Where the run links to, if it is a link.
    package var link: URL?
    /// The font and foreground, in the order they were set, the last first: the order the view
    /// modifiers they stand for would name them in.
    package var sharedOrder: [SharedStyle] = []

    package init(content: String) {
        self.content = content
    }

    /// Whether two runs look and act the same, so they can be one.
    func hasSameStyles(as other: TextRun) -> Bool {
        var this = self
        this.content = other.content
        return this == other
    }
}

extension Text {
    /// Joins two texts into one, each run keeping its own styles.
    ///
    /// ```swift
    /// Text("Saved to ") + Text("Notes").bold()
    /// ```
    ///
    /// The result is one view: its runs wrap as one paragraph, are selected as one, and are cut
    /// together by a line limit.
    public static func + (lhs: Text, rhs: Text) -> Text {
        Text(runs: lhs.runs + rhs.runs)
    }

    /// This text with `change` applied to every run.
    private func applying(_ change: (inout TextRun) -> Void) -> Text {
        var text = self
        for index in text.runs.indices {
            change(&text.runs[index])
        }
        return text
    }

    /// This text in bold, except runs whose own ``bold(_:)`` says otherwise.
    public func bold() -> Text {
        bold(true)
    }

    /// This text in bold, or not, except runs that already say.
    ///
    /// - Parameter isActive: Whether the text is bold.
    public func bold(_ isActive: Bool) -> Text {
        applying { run in
            if run.isBold == nil { run.isBold = isActive }
        }
    }

    /// This text in italics, except runs whose own ``italic(_:)`` says otherwise.
    public func italic() -> Text {
        italic(true)
    }

    /// This text in italics, or not, except runs that already say.
    ///
    /// - Parameter isActive: Whether the text is in italics.
    public func italic(_ isActive: Bool) -> Text {
        applying { run in
            if run.isItalic == nil { run.isItalic = isActive }
        }
    }

    /// This text in the design system's monospaced family, as for code, or not, except runs that
    /// already say. It keeps its size and weight.
    ///
    /// - Parameter isActive: Whether the text is monospaced.
    public func monospaced(_ isActive: Bool = true) -> Text {
        applying { run in
            if run.isMonospaced == nil { run.isMonospaced = isActive }
        }
    }

    /// This text struck through, or not, except runs that already say.
    ///
    /// - Parameter isActive: Whether the text is struck through.
    public func strikethrough(_ isActive: Bool = true) -> Text {
        applying { run in
            if run.isStrikethrough == nil { run.isStrikethrough = isActive }
        }
    }

    /// This text in a color from the design system, except runs that have their own; see
    /// ``View/foregroundStyle(_:)`` for the styles.
    ///
    /// ```swift
    /// Text("Total ") + Text("$12").foregroundStyle(.positive)
    /// ```
    ///
    /// - Parameter style: The color.
    public func foregroundStyle(_ style: ForegroundStyle) -> Text {
        applying { run in
            if run.foreground == nil {
                run.foreground = style
                run.sharedOrder.insert(.foreground, at: 0)
            }
        }
    }

    /// This text in a font from the design system, except runs that have their own.
    ///
    /// - Parameter font: The font, or `nil` to leave each run in the font it has, or the font
    ///   around the text.
    public func font(_ font: Font?) -> Text {
        guard let font else { return self }
        return applying { run in
            if run.font == nil {
                run.font = font
                run.sharedOrder.insert(.font, at: 0)
            }
        }
    }

    /// Creates text from an attributed string, a run for each of its runs.
    ///
    /// ```swift
    /// var note = AttributedString("Call ")
    /// var name = AttributedString("Ada")
    /// name.inlinePresentationIntent = .stronglyEmphasized
    /// name.link = URL(string: "app://people/ada")
    /// Text(note + name)
    /// ```
    ///
    /// A run's `inlinePresentationIntent` sets its styles: `stronglyEmphasized` is bold,
    /// `emphasized` italic, `code` monospaced and `strikethrough` struck through. A run's `link`
    /// makes it a link, which opens through ``EnvironmentValues/openURL``: with the platform's
    /// action, an `http`, `https` or `mailto` link opens in the browser as a ``Link`` does, and
    /// one of any other scheme is plain text; with an app's own ``OpenURLAction``, every link
    /// goes to it. Every other attribute is ignored.
    ///
    /// Off Apple platforms, where Foundation has no `InlinePresentationIntent`, Spar provides the
    /// attribute; see ``InlinePresentationIntent``.
    ///
    /// - Parameter attributed: The string.
    public init(_ attributed: AttributedString) {
        var runs: [TextRun] = []
        for run in attributed.runs {
            var textRun = TextRun(content: String(attributed[run.range].characters))
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.stronglyEmphasized) { textRun.isBold = true }
                if intent.contains(.emphasized) { textRun.isItalic = true }
                if intent.contains(.code) { textRun.isMonospaced = true }
                if intent.contains(.strikethrough) { textRun.isStrikethrough = true }
            }
            textRun.link = run.link
            // Runs that differ only in attributes Spar ignores are one.
            if let last = runs.indices.last, runs[last].hasSameStyles(as: textRun) {
                runs[last].content += textRun.content
            } else {
                runs.append(textRun)
            }
        }
        self.init(runs: runs)
    }
}

/// The runs of a ``Text`` that needs an element for each, with the open-URL action in force for
/// its links. The runtime renders a Text this way only when it has more than one run, or a run
/// with styles or a link.
package struct TextRunList: View {
    package let runs: [TextRun]
    /// Whether the Text's element carries the font every run shares, so the runs don't.
    package let sharesFont: Bool
    /// Whether the Text's element carries the color every run shares, so the runs don't.
    package let sharesForeground: Bool
    @Environment(\.openURL) private var openURL

    package init(runs: [TextRun], sharesFont: Bool, sharesForeground: Bool) {
        self.runs = runs
        self.sharesFont = sharesFont
        self.sharesForeground = sharesForeground
    }

    package var body: some View {
        let runs = runs
        let sharesFont = sharesFont
        let sharesForeground = sharesForeground
        let openURL = openURL
        ForEach(runs.indices, id: \.self) { index in
            TextRunElement(
                run: runs[index], sharesFont: sharesFont, sharesForeground: sharesForeground,
                openURL: openURL)
        }
    }
}

/// One run's element: a `span`, or an `a` for a link.
package struct TextRunElement: View {
    package let run: TextRun
    package let sharesFont: Bool
    package let sharesForeground: Bool
    /// The action a link opens with.
    package let openURL: OpenURLAction

    /// Primitive views have no body.
    package var body: Never { primitiveBody(of: Self.self) }
}
