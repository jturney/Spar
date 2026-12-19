# Diagrams

`SparDiagrams` is a plugin module (`docs/plugins.md`): `MermaidView` draws a Mermaid diagram in the page as SVG.
An app imports `SparDiagrams` and lists `DiagramsPlugin` in `App.plugins`.

## A diagram

```swift
MermaidView(source: """
    flowchart LR
      A[Draft] --> B{Review}
      B -->|yes| C[Done]
      B -->|no| A
    """) { error in
    message = "Can't show the diagram: \(error)"
}
```

- `source` is the diagram in Mermaid's text syntax.
- The view takes the width it is offered.
  A diagram is drawn at its natural size up to that width, and scaled down to fit past that, keeping its proportions.
  It is never scaled below three quarters of its natural size, so its text stays readable: a diagram that would need less is drawn at three quarters and scrolls sideways inside its own box (`overflow-x: auto`), as wide display math does, and the page never widens.
  The host has `contain: inline-size`, so what is drawn in it adds nothing to the minimum width of a row or scroll view around it: its width comes from the column alone, and its own drawing can't feed back into the width it is drawn for.
  The drawing follows the column as it resizes.
  The three quarters is fixed in the renderer, not something an app sets.
- Until the page has loaded Mermaid and drawn the diagram, the view shows its source in the secondary text colour and the monospaced font, with its line breaks, so the space isn't blank.
  The drawing replaces it.
  A source the page can't read leaves nothing, and a change of the source keeps the old drawing until the new one is ready.
  Swift puts the source in the element as a `Text`, so it shows before the module loads, and it can be selected and copied.
- The diagram's text is selectable SVG text.
- The colours follow the page's colour scheme: Mermaid's `default` theme in light mode and its `dark` theme in dark mode, with the design system's font (`--spar-font-family` and `--spar-font-size-body`).
  The diagram is drawn again when the scheme changes.
- Swift has no Mermaid parser.
  When Mermaid can't read the source, the page shows nothing for it and `onFailure` is called with `MermaidViewError.syntax`, whose text is Mermaid's own message, which may span several lines.
  Mermaid's advice to a developer at the end of its unknown-type message ("To use a plugin's diagram, register it with registerPlugins.") is dropped from the message.
  Any other failure to draw the source, such as markup that isn't SVG, is reported the same way, with the error's message or else its text.
  It is called once for each source that fails, not each time the view is rendered again or the scheme changes.
- Mermaid runs with `securityLevel: 'strict'`.

## How it is drawn

The plugin's kind is `diagrams/mermaid`, the custom element `<spar-diagrams-mermaid>`, with the property `source`; its failure is a plugin `CustomEvent` named `failure` whose `detail` is the message.
There is no change to the protocol.

The diagram is drawn in the element's shadow root, so the page's styles don't reach it and Mermaid's own, which carry its theme, don't leak out.

### Under a policy with no inline styles

The server's content security policy, `style-src 'self'`, refuses inline styles, and Mermaid 13 draws its theme in a `style` attribute on the root `svg`, in more on its labels, and in a `<style>` element.
Left alone, a diagram comes out as black boxes.
The policy stays as it is, and the renderer moves the styles to where the policy lets them be:

1. The markup is read as XML, tag by tag, and every attribute named `style` is renamed to an attribute name with a random suffix, made for each drawing.
   The word `style` in text, in a comment, in a CDATA section, or inside another attribute's value is left alone, and so are `data-style` and `xlink:style`, which are other attributes.
   The rename comes before the markup is parsed, since a browser checks a `style` attribute as it parses it.
2. The markup is parsed as an SVG document.
3. Each renamed attribute's declarations are read with the browser's own CSS parser and set through the CSSOM, with `style.setProperty`.
4. The text of each `<style>` element is taken out of the document and becomes a constructed style sheet (`replaceSync`) adopted by the shadow root.
5. The width is set from the diagram's natural width and the column (above), and a `ResizeObserver` sets it again as the column changes.

The element has `contain: layout paint`, so whatever a diagram's own styles do stays inside its box.

## Loaded in pieces

Mermaid is split into chunks, one for each diagram type and its parts, which the browser fetches when a diagram first needs them (`docs/plugins.md`).
A flowchart loads 48 of the 209 files, about 440 KB of Mermaid's 2.6 MB, with the 36 KB of `plugins/diagrams.js`; an app that shows no diagram downloads none of it.

## Tests

- `MermaidViewTests`: the element's properties and the failure callback.
- `Renderer/test/diagrams.test.ts`: a source change and a scheme change draw again, a drawing overtaken by a newer one is dropped, a failure is reported once, and the style attributes are renamed and nothing else is.
- `Renderer/browser/math-diagrams.spec.ts`: in Chromium and WebKit, under the server's exact policy, the module isn't requested before its element appears, a flowchart draws with its theme and no `securitypolicyviolation`, loads part of Mermaid, a narrow diagram keeps its size, a moderately wide one fits its column and a very wide one is drawn at three quarters and scrolls without widening the page, the placeholder shows until the module loads, a syntax error shows nothing and is reported once, and the dark theme is used after a scheme change.
- `Renderer/browser/server-math.spec.ts`: the same against the fixture server's `--math` page, which also checks that the chunks are served from their nested paths with the right types.
