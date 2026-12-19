# Math

`SparMath` is a plugin module (`docs/plugins.md`): `MathView` sets a TeX formula in the page with KaTeX.
An app imports `SparMath` and lists `MathPlugin` in `App.plugins`.

## A formula

```swift
MathView(tex: #"x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}"#) { error in
    message = "Can't show the formula: \(error)"
}

MathView(tex: "E = mc^2", display: false)
```

- `tex` is the TeX of the formula without delimiters.
- `display: true`, the default, sets the formula in display style and centres it in the width the view is offered, so the view takes all of that width.
  `display: false` sets it in text style, left-aligned and as wide as the formula, for math that stands alone but is short.
- Display math wider than the space offered scrolls sideways inside its own box (`max-width: 100%`, `overflow-x: auto`), and never widens the page.
  The host has `contain: inline-size`, so a wide formula adds nothing to the minimum width of a row or scroll view around it.
- The text colour and the font size are the surrounding text's, and the formula can be selected.
  Copying a whole formula puts its TeX on the clipboard, between `$` and `$` or, for display math, `$$` and `$$`, through KaTeX's `copy-tex` extension.
- Until the page has loaded KaTeX and drawn the formula, the view shows its TeX in the secondary text colour and the monospaced font, so the space isn't blank.
  Swift puts it in the element as a `Text`, so it shows before the module loads and can be selected; the drawing, or a failure, replaces it.
- Swift has no TeX parser.
  When KaTeX can't read the TeX, the page shows nothing for it and `onFailure` is called with `MathViewError.parse`, whose text is KaTeX's own message and says where.
  It is called once for each TeX that fails, not each time the view is rendered again, and again after the TeX changes to something else that fails.
- `MathViewError` is `Equatable`, so an app can compare it in a test.

## How it is drawn

The plugin's kind is `math/tex`, the custom element `<spar-math-tex>`, with the properties `tex` and `display`; its failure is a plugin `CustomEvent` named `failure` whose `detail` is the message.
There is no change to the protocol (`docs/protocol.md`, "Plugin elements").

The renderer draws with `katex.render(tex, element, { displayMode, throwOnError: true })`, which builds DOM nodes and sets their styles through the CSSOM.
It never asks KaTeX for a string of HTML to set as `innerHTML`: that string carries `style` attributes, and the server's content security policy, `style-src 'self'`, refuses inline styles (`docs/server.md`).
The policy stays as it is.

KaTeX's stylesheet and fonts are served with the plugin (`docs/plugins.md`, "A module's stylesheet, fonts and chunks") from the page's own origin, and the page links the stylesheet when the module loads, before the element is defined.
Only the woff2 fonts are shipped, and a browser fetches a font only when a glyph needs it.

## What it costs

An app that shows no formula downloads none of it: the module loads when the first `MathView` appears.

| | Size |
|---|---|
| `plugins/math.js`, minified | 268 KB |
| `plugins/math.css` | 23 KB |
| `plugins/math/*.woff2`, all twenty | 296 KB, of which a formula typically fetches a few |

## Tests

- `MathViewTests`: the element's properties, the sizing, and the failure callback.
- `Renderer/test/math.test.ts`: a property change draws again, an unchanged one doesn't, and a failure is reported once.
- `Renderer/browser/math-diagrams.spec.ts`: in Chromium and WebKit, under the server's exact policy, the module isn't requested before its element appears, a formula draws with no `securitypolicyviolation`, copying gives the TeX, wide math scrolls and never widens the page, and display math is centred.
- `Renderer/browser/server-math.spec.ts`: the same against the fixture server's `--math` page, which also checks that the stylesheet and fonts are served, and what the app is told about TeX that can't be read.
