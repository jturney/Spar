import SparCore

/// Why a ``MathView`` has nothing to show.
public enum MathViewError: Error, Equatable {
    /// KaTeX couldn't read the TeX. The text is KaTeX's own message, which says where.
    case parse(String)
}

/// A TeX formula, typeset in the page with KaTeX.
///
/// ```swift
/// MathView(tex: #"\int_0^\infty e^{-x^2}\,dx = \frac{\sqrt{\pi}}{2}"#) { error in
///     message = "Can't show the formula: \(error)"
/// }
/// ```
///
/// With `display: true`, the default, the formula is set in display style and centred in the view.
/// With `display: false` it is set in text style and left-aligned, for math that stands alone but
/// is short.
///
/// Display math takes the width it is offered, so it can be centred in it; text style is as wide
/// as the formula, up to the space it is offered. A formula wider than that scrolls sideways
/// inside its own box rather than widening the page. The text colour and
/// font size are the surrounding text's, and the formula can be selected: copying a whole formula
/// puts its TeX on the clipboard, between `$` for text style or `$$` for display.
///
/// Until the page has loaded KaTeX and drawn the formula, the view shows its TeX in the secondary
/// color and the monospaced font, so the space isn't blank; the drawing replaces it, and so does a
/// failure, which leaves nothing. A change of the TeX keeps the old formula until the new one is
/// drawn.
///
/// Swift has no TeX parser; the page reports a formula it can't read. `onFailure` is then called
/// with KaTeX's message and the view shows nothing, so the app can show the source instead. It
/// is called once for each TeX that fails, not on every render.
///
/// An app that uses math lists ``MathPlugin`` in `App.plugins`; the page downloads KaTeX, its
/// stylesheet and fonts only when the first formula appears.
public struct MathView: View {
    let tex: String
    let display: Bool
    let onFailure: (@MainActor (MathViewError) -> Void)?

    /// Creates a formula.
    ///
    /// - Parameters:
    ///   - tex: The TeX of the formula, without delimiters: `\frac{a}{b}`, not `$\frac{a}{b}$`.
    ///   - display: Whether to set it in display style, centred, or in text style, left-aligned.
    ///   - onFailure: Called when KaTeX can't read the TeX.
    public init(
        tex: String, display: Bool = true, onFailure: (@MainActor (MathViewError) -> Void)? = nil
    ) {
        self.tex = tex
        self.display = display
        self.onFailure = onFailure
    }

    /// The formula's element.
    public var body: some View {
        MathElement(tex: tex, display: display, onFailure: onFailure)
    }
}

/// The formula's element, `math/tex`.
struct MathElement: PluginElement {
    static var kind: String { "math/tex" }
    let tex: String
    let display: Bool
    let onFailure: (@MainActor (MathViewError) -> Void)?

    func describe(into element: inout PluginElementDescription) {
        element.properties["tex"] = .string(tex)
        element.properties["display"] = .bool(display)
        // Display math is centred in the width it is offered, so it takes all of it.
        element.fillsWidth = display
        // Until the page draws the formula, its source shows, muted and in the monospaced font.
        element.content = Text(tex).monospaced().foregroundStyle(.secondary)
        if let onFailure {
            element.actions["failure"] = { event in
                onFailure(.parse(event.value ?? ""))
            }
        }
    }
}
