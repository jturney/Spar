# Rendering

How the runtime turns views into elements.
The renderer's CSS styles these classes, so a change here is a change to the renderer's contract.
`docs/layout.md` gives the layout rules and `docs/theme.md` how each class looks.

## Primitives

| View | Element | Classes | Attributes and styles | Events |
| --- | --- | --- | --- | --- |
| `Text` | `span` with one text node, or with a child element per run (see "Text runs") | `spar-text`, the font and color classes every run shares, and `spar-text-pre` when the string has a newline, a tab, two spaces in a row, or a space at either end | none; with `spar-text-pre` the string's newlines and spaces are kept (`white-space: pre-wrap`, `pre` under a line limit of 1) | none |
| a run of a `Text` | `span` with one text node, or `a` for a link | `spar-run`, then the run's own font and color classes, then `spar-run-bold`, `spar-run-italic`, `spar-run-mono` and `spar-run-strike` as it has them, and `spar-run-link` for a link | for a link, see "Text runs" | for a link the app opens, `click` runs the app's `openURL` action |
| `VStack` | `div` | `spar-vstack spar-align-<leading, center or trailing>` | `gap` only when the app passes a spacing | none |
| `HStack` | `div` | `spar-hstack spar-align-<top, center or bottom>` | `gap` only when the app passes a spacing | none |
| `Spacer` | `div` | `spar-spacer` | `--spar-min-length` when a minimum is given; the CSS applies it along the parent stack's axis | none |
| `ScrollView` | `div`, holding the content element | `spar-scroll spar-scroll-<x, y or both>` | `tabindex="0"`, so the keyboard can scroll it in every engine | none |
| a `ScrollView`'s content | `div`, holding the content | `spar-scroll-content` | none | none |
| `ScrollViewReader` | none: its content, built from a `ScrollViewProxy` | none | none | none |
| `Button` | `button`, holding its label | `spar-button`; `spar-button-plain` too under `.buttonStyle(.plain)` | `type="button"` | `click` runs the action |
| `Link` | `a`, holding its label | `spar-link` | `href`, `target="_blank"` and `rel="noopener noreferrer"` for an `http`, `https` or `mailto` address; with `.disabled(true)`, no `href` and `aria-disabled="true"`; with any other scheme, no `href` and a warning, once for each message | none: the browser, or the desktop shell, follows the anchor itself |
| `Toggle` | `button` with one text node | `spar-toggle`; `spar-toggle-checkbox` too under `.toggleStyle(.checkbox)` | `type="button"`, `role="switch"`, or `role="checkbox"` under `.toggleStyle(.checkbox)`, `aria-checked` | `click` flips the binding |
| `Slider`, without labels | `input` | `spar-slider` | `type="range"`, `min`, `max`, `step` (`any` for a continuous slider; an integer slider steps by 1), `aria-label` the title; its value is set with `setInputValue` | `input` writes the binding, at most once a frame; `spar-editing` (`begin` or `end`) calls `onEditingChanged` |
| `Slider`, with labels | `div` holding a `span.spar-slider-min`, the `input` and a `span.spar-slider-max` (a label that is an `EmptyView` is left out) | `spar-slider-row` | as above, on the `input`; the row has no role or label | as above, on the `input` |
| `Stepper` | `div`, holding a title `span` and two buttons | `spar-stepper`, `spar-stepper-title`, `spar-stepper-button` | the `div` has `role="group"` and `aria-label` set to the title; the buttons have `type="button"`, `aria-label` "Decrease <title>" and "Increase <title>" and the text U+2212 (a minus sign) and "+"; a button at its bound has `aria-disabled="true"` (never `disabled`, which would drop its focus) | `click` on each button steps the binding, and does nothing at a bound |
| `ProgressView`, linear | `div` with an optional title `span` and a `div.spar-progress-track` holding a `div.spar-progress-fill` | `spar-progress spar-progress-linear`, plus `spar-progress-indeterminate` without a value | `role="progressbar"`, `aria-label` the title, `aria-valuemin`, `aria-valuemax`, `aria-valuenow` only with a value; style `--spar-progress`, the percentage as a bare number | none |
| `ProgressView`, circular | `div` holding an `svg` (`viewBox="0 0 24 24"`, `aria-hidden`) with two `svg:circle` children, a track and a fill with `pathLength="100"`, and an optional title `span` | `spar-progress spar-progress-circular`, plus `spar-progress-indeterminate` without a value | as the linear one: the `div` carries the `progressbar` role, so the title can sit beside the ring | none |
| `Divider` | `div` | `spar-divider` | `role="separator"`; it spans the stack it's in | none |
| `Icon` | `svg`, holding one `svg:use` | `spar-icon`, plus `spar-icon-directional` for an arrow or chevron, which mirrors in right-to-left text | `viewBox="0 0 24 24"`, `focusable="false"`; `aria-hidden="true"`, or with a label `role="img"` and `aria-label` | none |
| an `Icon`'s drawing | `svg:use` | none | `href="#spar-icon-<name>"`, a symbol in the page's sprite | none |
| `Image` | `img` | `spar-image`; `spar-image-resizable` for a resizable one, `spar-image-fit` or `spar-image-fill` under `.scaledToFit()` or `.scaledToFill()`, and `spar-image-ratio` with an aspect ratio | `src` the `data:` URL of the bytes, `alt` the label (or `alt=""` with `role="presentation"` for a decorative image), `decoding="async"`, `draggable="false"`, and `width` and `height` in CSS pixels when the header can be read; style `--spar-image-ratio` with a ratio | none |
| `Label` | the `div` of a centered `HStack` holding the icon part, unless the style is `.titleOnly`, then the title part | `spar-hstack spar-align-center` | none | none |
| a `Label`'s icon part | `span`, holding the icon | `spar-label-icon` | `aria-hidden="true"` | none |
| a `Label`'s title part | `span`, holding the title | `spar-label-title`, plus `spar-visually-hidden` for `.iconOnly`, so assistive technology still reads the title | none | none |
| `DisclosureGroup` | the `div` of a leading `VStack` holding its label row, then its content while expanded | `spar-vstack spar-align-leading` | none | none |
| a `DisclosureGroup`'s label row | `button`, holding the label | `spar-disclosure-button` | `type="button"`, `aria-expanded` | `click` expands or collapses it |
| `GroupBox` | the `div` of a leading `VStack` holding the label, in the headline font, then the content | `spar-vstack spar-align-leading spar-groupbox` | none | none |
| `ZStack` | `div`, holding the children | `spar-zstack spar-zalign-<alignment>`; the alignment names are the frame's | none | none |
| `.overlay { }`, `.background { }` | `div`, holding the layer and the modified view in document order, the layer first for a background | `spar-layers` | none | none |
| an overlay's or background's layer | `div`, holding the layer's content | `spar-layer spar-layer-<front or back> spar-frame spar-frame-<alignment>` | none | none |
| `Grid` | `div`, holding the rows and any cells outside a row | `spar-grid spar-grid-align-<alignment>`, the frame's alignment names | `column-gap` and `row-gap` when the app passes a spacing; `grid-template-columns` and `grid-template-rows`, a space separated list of `auto` and `1fr`, which the runtime works out and keeps | none |
| a `GridRow` | `div`, `display: contents`, holding the cells | `spar-grid-row` | none | none |
| a grid's cell in a column with its own alignment | the cell's own element | `spar-grid-col-<leading, center or trailing>`, after the flexibility classes | none | none |
| `Section` | the `div` of a leading `VStack` holding the header, in the headline font, then the content, then the footer, in the caption font | `spar-vstack spar-align-leading spar-section` | with a string title, `aria-label` set to it and so `role="group"`; with a view header, neither | none |
| `.toolbar { }` | `div`, the stack of the bar and the view, with no space between | `spar-vstack spar-align-leading spar-toolbar-frame` | none | none |
| a toolbar's bar | `div`, the stack's first child | `spar-toolbar` | `role="toolbar"`, `aria-orientation="horizontal"`, and `aria-label` from its first principal item's text | none; the renderer moves the focus on arrow keys ("Toolbars" in `docs/protocol.md`) |
| a toolbar's cluster | `div`, a row, in this order: leading (`navigation` items), center (`principal`), trailing (`secondaryAction`, then `primaryAction` and `automatic`) | `spar-hstack spar-toolbar-leading`, `spar-toolbar-center`, `spar-toolbar-trailing` | none | none |
| `Menu` | `div`, `display: contents`, holding its button and then its menu | `spar-menu-anchor` | none | none |
| a `Menu`'s button | `button`, holding the label | `spar-button spar-menu-button` | `type="button"`, `aria-haspopup="menu"`, `aria-expanded`, which the renderer keeps | none; the renderer opens the menu |
| a `Menu`'s menu | `div`, right after the button | `spar-menu` | `role="menu"`, `popover="auto"` | none |
| a `Menu`'s command | `button`, holding a title and a `span.spar-menu-shortcut` when the command has one | `spar-menu-item` | `type="button"`, `role="menuitem"`, or `role="menuitemcheckbox"` and `aria-checked` for a `Toggle`; `aria-disabled="true"` when disabled | `click` runs it, only while it's available |
| a `Menu`'s `Divider` | `div` | `spar-menu-separator` | `role="separator"` | none |
| `.contextMenu { }` | `div`, `display: contents`, holding the view's content and then its menu | `spar-contextmenu-anchor` | `data-spar-contextmenu` | none; the renderer opens the menu |
| `.popover(isPresented:edge:showsArrow:content:)`, `.popover(item:...)` | `div`, `display: contents`, holding the view's content and then, while presented, its popover | `spar-popover-anchor` | none | none |
| a popover | `div`, right after the anchor, the content's last element | `spar-popover` | `popover="auto"`, `role="dialog"`, `tabindex="-1"`, `data-spar-edge` (`top`, `bottom`, `leading`, `trailing`) | `spar-dismiss` sets the binding to `false`; the renderer opens, places and light-dismisses it |
| a popover's arrow | `div`, the popover's first child, when `showsArrow` | `spar-popover-arrow` | `aria-hidden="true"` | none |
| a `.contextMenu`'s menu | `div`, the anchor's last child | `spar-menu` | `role="menu"`, `popover="auto"` | none |
| a `.contextMenu`'s command | as a `Menu`'s command, with a shortcut shown but not registered; `spar-menu-item-destructive` for `role: .destructive` | `spar-menu-item` | as a `Menu`'s | `click` runs it, only while it's available |
| `Picker`, menu style | `div`, `display: contents`, holding a button and then a menu, as a `Menu` does | `spar-menu-anchor` | none | none |
| a menu `Picker`'s button | `button`, holding a `span.spar-picker-label` that holds the current title (`span.spar-picker-value`, or `span.spar-picker-placeholder` with nothing chosen) and, up to 50 options, one `span.spar-picker-sizer[aria-hidden]` per option title and the placeholder, stacked in one grid cell (`minmax(0, max-content)`) so the button is as wide as the widest when there is room, and no narrower than its chrome when there is not: a title wider than the button is cut with an ellipsis, and the `aria-label` keeps the full title; while the title is cut, hovering or keyboard-focusing the button shows the full title in the shared tooltip (a `.help` on the picker wins; "Tooltips" in `docs/protocol.md`) | `spar-picker-button`, plus `spar-picker-wide` above 50 options | `type="button"`, `aria-haspopup="menu"`, `aria-expanded`, which the renderer keeps, `aria-label` "title: current title"; `disabled` under `.disabled(true)` | none; the renderer opens the menu |
| a menu `Picker`'s menu | `div`, right after the button, as a `Menu`'s | `spar-menu` | `role="menu"`, `popover="auto"` | none |
| `Picker`, segmented | `div` holding one `button` per option | `spar-segmented`; each `spar-segment` | the `div` has `role="radiogroup"` and `aria-label` the title; each button has `type="button"`, `role="radio"`, `aria-checked`, and `tabindex="0"` on the checked option (the first available one with none checked) and `-1` on the rest; `aria-disabled="true"` for a disabled option, and `disabled` on each under `.disabled(true)` | `click` writes the binding, only while the option is available and not already checked; the renderer moves the focus and clicks on arrow keys ("Radio groups" in `docs/protocol.md`) |
| `Picker`, radio group | the same markup, a column | `spar-radiogroup`; each `spar-radio`, whose circle is its `::before` | as the segmented picker's | as the segmented picker's |
| a menu `Picker`'s option | `button`, holding the title | `spar-menu-item` | `type="button"`, `role="menuitemradio"`, `aria-checked`; `aria-disabled="true"` for a disabled option, or every option under `.disabled(true)`; with a `clearTitle`, a first item for `nil` | `click` writes the binding, only while the option is available |
| `TextField` | `input` | `spar-textfield` | `type="text"`, `autocomplete` from its content type (`off` by default), and the prompt as both `placeholder` and `aria-label`, so the field keeps its accessible name once text is typed; the value is sent with `setInputValue` | `input` writes the binding; `spar-submit` (no value, after Return) runs the actions of the `.onSubmit` modifiers above it, and only a field with one listens for it |
| `SecureField` | `input` | `spar-textfield spar-securefield` | `type="password"`, the prompt as `placeholder` and `aria-label`, `autocomplete` from its content type (`current-password` by default), and `spellcheck="false"`, `autocapitalize="off"` and `autocorrect="off"`; the runtime sends `setInputValue` only with the empty string, to clear it | `input` writes the binding; `spar-submit` (no value, after Return) runs the actions of the `.onSubmit` modifiers above it, and only a field with one listens for it |
| `TextEditor` | `textarea` | `spar-texteditor spar-textfield` | `rows` (the fewest lines), the prompt as both `placeholder` and `aria-label`, and the styles `--spar-editor-min-lines` and `--spar-editor-max-lines`; the value is sent with `setInputValue` | `input` writes the binding |
| `List` | `div` | `spar-list`, plus `spar-list-plain` or `spar-list-sidebar` under `.listStyle` | `role="listbox"` for a list that selects (`aria-multiselectable="true"` for several), else `role="list"` | none |
| a list's row | `div`, holding the row's views in a line | `spar-list-row spar-hstack spar-align-center` | `role="option"` with `aria-selected` for a selecting list, else `role="listitem"` | `spar-select` (`replace`, `toggle`, `extend`, `all`), only on a selecting list's row; the page asks, Swift computes the selection from the id and the mode |
| a windowed list's body | `div` holding the rows rendered, only under `.listRowHeight(_:)` on a list of data with no sections | `spar-list-body` | `role="presentation"`, `data-spar-first`, `data-spar-end`, `data-spar-count`; the style `--spar-list-first` and `--spar-list-count` | none; the list reports `spar-range` (`first,end`), which sets the rows rendered |
| a list's section | `div` holding a header, rows and a footer | `spar-list-section` | `role="group"`, `aria-label` the title | none |
| a section's header and footer | `div` | `spar-list-section-header`, `spar-list-section-footer` | the header is `aria-hidden="true"`, as the group carries the title | none |
| `SearchField` | `div` holding the magnifier icon (an `Icon`, `aria-hidden`), the `input` and the clear button | `spar-search`, plus `spar-search-sidebar` or `spar-search-toolbar` for those placements of `.searchable` | `role="search"` | none |
| a `SearchField`'s input | `input` | `spar-textfield spar-search-input` | `type="search"`, the prompt ("Search" if empty) as both `placeholder` and `aria-label`, `autocomplete="off"`, `spellcheck="false"`, and `data-spar-debounce` in milliseconds only for a debounce above zero | `input` writes the binding; `spar-submit` (the text, after Enter) calls its own `onSubmit` and then the `.onSubmit(of: .search)` actions above it, and only a field with one listens for it |
| a `SearchField`'s clear button | `button`, holding an `Icon` | `spar-search-clear` | `type="button"`, `aria-label="Clear"` | none: the renderer empties the field, and the stylesheet shows the button only while the field has text |
| `.padding` | `div`, holding the content | `spar-padding` | `padding-block-start`, `padding-inline-end`, `padding-block-end`, `padding-inline-start` for the chosen edges, as a length or `var(--spar-space-4)` | none |
| `.foregroundStyle` | none: a class on the content's elements | `spar-foreground-<primary, secondary, positive, negative, accent or destructive>` | none | none |
| `.frame` | `div`, holding the content | `spar-frame spar-frame-<alignment>`, plus `spar-sized-h` for a width, and `spar-capped-h` or `spar-capped-v` for a finite maximum | `width`, `height`, `min-width`, `max-width`, `min-height`, `max-height` as given; an infinite maximum sends none | none |
| `.fixedSize` | `div`, holding the content | `spar-fixed-size`, plus `spar-fixed-h` when the width is fixed and `spar-fixed-v` when the height is; `spar-fill-*` and, horizontally, `spar-compress-h` are not sent for a fixed axis | none; the stylesheet gives the element `width: max-content` or `height: max-content` | none |

**Images.** `Image(data:type:label:)`, `Image(decorative:type:)`, `Image("name", label:)` and `Image(decorative: "name")` are the only initializers, so an image always has a label or is declared decorative.
For bytes, they become a `data:` URL, which every target's content security policy already allows (`img-src app: data:` on the desktop hosts, `img-src 'self' data:` from the server); remote images stay blocked, and nothing about images is a protocol change.
The runtime reads the pixel size from the header of a PNG, JPEG, GIF or WebP, or from an SVG's `width` and `height` or its `viewBox`, in plain Swift with no decoder, and sends it as `width` and `height` so nothing shifts while the picture decodes.
An unreadable header sends neither, and the box is zero until the picture loads: give such an image a frame.
An SVG is drawn through the same `img`, never inserted into the page, so browsers run none of its script and load none of what it refers to.
The media type comes from the `ImageType` the app names, never from the bytes.
A `data:` URL is a third larger than its bytes, stays in the session's string table, and in server mode counts against the 8 MiB replay window, so the runtime reports an image over 256 KiB (`Image.sizeWarningThreshold`) once, naming its size.
It also reports an empty label, a scale or aspect ratio that is not a positive number, and a fixed image inside a `.frame` smaller than its picture.

**App assets.** `Image("logo.png", label: "Acme logo")` and `Image(decorative: "divider.svg")` name a file in the app's `Assets` folder, and send no bytes: the `img`'s `src` is the relative path `assets/logo.png`, which each host serves from the folder (below).
A relative path is right on every target because the page's address changes only by its fragment (`#/...`, see `docs/protocol.md`, "History"), never its path: `app://spar/index.html` on the desktop, `/` on a server, and the folder of `index.html` in the browser.
The name is a plain file name (letters, digits, `.`, `_`, `-`, not starting with a dot, so no subfolders) with one of the extensions `png`, `jpg`, `jpeg`, `gif`, `webp`, `avif` or `svg`; the type comes from the extension.
A name that is not one draws nothing, with no `src`, and is reported; so is a name the app has no file for, though the page still asks for it (and the host reports the 404).
The size comes from the file's header, as for bytes, read by the host: the native hosts and a server's session processes read it when the image first renders and remember it, and `spar-web` reads it at build time into `assets/assets.json`, which the page script hands to the app.
An AVIF's size is read from its `ispe` box when that is in the first 64 KiB.
An app keeps the folder in its executable target's source folder, excludes it from SwiftPM's resources, and adds one debug-only line to its `App` type:

```swift
// Package.swift
.executableTarget(name: "MyApp", dependencies: ["SparUI"], exclude: ["Assets"])

// MyApp.swift
@main
struct MyApp: App {
    #if DEBUG
        static let assetsSource: String? = #filePath
    #endif
    var body: some Scene { /* ... */ }
}
```

The folder is deliberately not a resource: SwiftPM would generate a resource bundle accessor for the target, which imports Foundation, and in the browser's Wasm build that links Foundation and ICU for a bundle the browser never reads.
`spar-web` reads the folder from the target's source folder, so the browser needs nothing else.
The native hosts and the server find the folder, in this order (`AppAssets.discover`):

1. the folder the `SPAR_ASSETS` environment variable names, an override for tests, containers and unusual deployments;
2. `Assets` in the app's resources folder, then beside the executable, where packaging puts it (`docs/packaging.md`);
3. `Assets` beside the source file `assetsSource` names, which only a debug build has, so `swift run` shows the working tree and edits to an image show without a rebuild;
4. the old `<package>_<executable>.bundle` or `.resources` resource bundle, for an app that still declares `resources: [.copy("Assets")]`.
   This last place is a fallback for one release and is then removed.

A release build has no `assetsSource`, so it carries no path from the machine that built it.
An app that has no folder where the host looks gets an error in the host's log that names every place it looked.
`SPAR_ASSETS` is read by the host process, so it grants nothing a person who can launch the app does not already have, and the per-file checks above still apply.
Nothing else in the app's code names a path, and the same declaration works on all five targets (macOS, Windows, Linux, the server and the browser).
Assets are the right place for pictures over a few hundred kilobytes: they cost nothing in the session's strings or a server's replay window.

The frame alignment classes are `top-leading`, `top`, `top-trailing`, `leading`, `center`, `trailing`, `bottom-leading`, `bottom` and `bottom-trailing`.
A control inside `.disabled(true)` gets the `disabled` attribute, and Swift also ignores any event that arrives for it; disabling anywhere above a control disables it, and `.disabled(false)` below can't undo that.
`.keyboardShortcut` on a button is both a page shortcut (see "Keyboard shortcuts" below) and, in a menu, the command's key equivalent.
A `Menu`'s content is commands, read as a menu bar reads them: buttons, toggles and dividers, through any structure.
A `Picker`'s menu is made from its options, not read from views, so it holds a choice item (`menuitemradio`) where a `Menu` holds commands.
An available command's shortcut is a page shortcut while the menu is on screen, and the item shows it after its title: `⇧⌘D` on Apple's platforms and `Ctrl+Shift+D` elsewhere.
`.disabled(true)` on a `Menu` greys out every command in it.
`.searchable(text:placement:prompt:debounce:onSubmit:)` makes the modified view a `VStack` of a `SearchField` and the view, so the field is its first row.
There is no hoisting and, until a toolbar can take it, no merge into one: `.toolbar` placement only gives the field `--spar-search-width`.
A field inside a split view's sidebar column is drawn as a sidebar's by the stylesheet, with no placement.
"Search fields" in `docs/protocol.md` is the contract for what the renderer does with it.
`.onSubmit(of:_:)` adds an action to the text fields in the modified view, as in SwiftUI: Return in a single-line `TextField` or `SecureField` runs it, and in a `SearchField` too for the `.search` trigger.
A field with an action listens for `spar-submit`; one with none keeps Return as it was, and a `TextEditor` never submits.
The text typed is in the binding when the action runs.
Where several apply to one field, all of them run, from the one nearest the field out; a search field's own `onSubmit` runs before them.
"Text fields" in `docs/protocol.md` is the contract for what the renderer does with it.
`.contextMenu` reads its items the same way, and `.disabled(true)` on the view greys them all out.
Its anchor takes the same `.wrapper` layout as a `Menu`'s, so the content lays out as if the anchor were not there.
Where context menus nest, the innermost anchor wins, and a view inside one with none falls through to its parent's.
Submenus (a `Menu` among the items) are not read, as in `Menu`.
The renderer opens, moves through and closes menus itself; "Menus" in `docs/protocol.md` is the contract.
Every element that is flexible also has `spar-fill-h`, `spar-fill-v` or both, after its other classes; `docs/layout.md` gives the rules.
An element with a scroll view inside it, up to a frame that fixes the size, also has `spar-shrink-h` or `spar-shrink-v` along the scroll view's axes, which lets it give up size to its siblings.
A compressible element (a `Text`, a menu `Picker`'s anchor, or a container with one inside, up to a frame that gives a width or a control that blocks it) also has `spar-compress-h`, which lets it give up width in a row whose children don't fit; "Stacks" in `docs/layout.md` gives the rule.
An element's first `setClass` comes after its children are created, so it already holds the flexibility classes.

Lengths are CSS pixels, written without a trailing `.0`.
A `nil` spacing sends no `gap`, so the stack's class supplies the design system's default.

### Text runs

A `Text` holds runs: one for `Text("...")`, one for each part of `Text("a") + Text("b").bold()`, and one for each run of an `AttributedString` (`Text(_:)` reads `inlinePresentationIntent` and `link`; Spar declares the intent where Foundation lacks it).
The modifiers that return `Text` (`bold`, `italic`, `monospaced`, `strikethrough`, `foregroundStyle`, `font`) style every run that has no value of its own for that style, so the one closest to a run wins.
It is still one `span.spar-text`, so its runs wrap as one paragraph, are selected together, are cut together by a line limit, and break a long word under the Text's rules ("Stacks" in `docs/layout.md`).
The runs share the span's `white-space`, so a `\n` or a run of spaces in any of them is kept ("Text" in `docs/layout.md`).

- A font or a color that every run has is a class on the `span.spar-text`, as `.font` and `.foregroundStyle` on the view would give: `Text("a").font(.title)` renders exactly as `Text("a")` with the view modifier `.font(.title)` did.
- A Text of one run with no other style, and no link, has its text as the span's one text node, as before.
- Otherwise the span holds an element per run, in order: a `span.spar-run` with the run's own classes, or an `a.spar-run-link` for a link.
- A link opens through the `openURL` action in the environment.
  Under the platform's own, a link to an `http`, `https` or `mailto` address is an `a` with `href`, `target="_blank"` and `rel="noopener noreferrer"` that the browser, or the desktop shell, follows itself, like a `Link`; any other scheme renders as a plain `span.spar-run` and warns once.
  Under an app's own action (`OpenURLAction(handler:)`), every link is an `a` with `data-spar-link`, its `href` (or, for a `javascript:` address the page would refuse, `role="link"` and `tabindex="0"` instead), and a `click` listener; the page keeps the browser from following it ("Links in text" in `docs/protocol.md`), and the click calls the app's action, whose `.systemAction` hands the URL to the platform's action.
  With `.disabled(true)`, a link has no `href` and `aria-disabled="true"`.

## Fragments

Tuples, conditionals, optionals, `ForEach`, `EmptyView`, composite views and modifiers other than `.padding`, `.frame` and `.fixedSize` own no element.
Their elements are the elements of their descendants, inserted into the nearest element above them in order.

## Modifiers

A built-in modifier adds classes, styles and attributes to the first elements below it, through any fragments, and CSS inheritance carries the look further down.
They are used up by the first element, as classes always were, and diffed with the same description diff, so a change sends only `setClass`, `setStyle` or `setProp`.
No op is new: this is runtime-internal.

| Modifier | Classes |
| --- | --- |
| `.font(.largeTitle)` and the other styles | `spar-font-large-title`, `spar-font-title`, `spar-font-headline`, `spar-font-body`, `spar-font-caption` |
| `.monospacedDigit()` on a font | adds `spar-tabular-nums` |
| `.weight(_:)` or `.bold()` on a font | adds `spar-font-weight-<ultra-light, thin, light, regular, medium, semibold, bold, heavy, black>` |
| `.italic()` on a font | adds `spar-font-italic` |
| `.monospaced()` on a font | adds `spar-font-mono` |
| `.font(nil)` | nothing: the text keeps the font around it |
| `.cornerRadius(_:)` | `spar-radius-<none, sm, md, lg>`; rounds the box and clips what is inside |
| `.clipShape(_:)` | `spar-radius-<sm, md, lg>` for a rounded `rect`, `spar-clip` for a square one, `spar-radius-full` for a capsule, `spar-clip-circle` for a circle |
| `.border(_:)` | `spar-border-<divider, field, accent, destructive>`: an inset outline of `--spar-border-width`, so the size never changes; a control's focus ring replaces it while focused |
| `.tint(_:)` | `spar-tint-<accent, destructive>`, which remap the accent family for the subtree; of two tints on one element the one closer to the content wins |
| `.background(_ style:)` | `spar-bg-<surface, elevated, control, selection, accent, destructive, category-1 to category-6>`: the background color and the text color that goes with it |
| `.controlSize(_:)` | `spar-control-size-<small, regular, large>`, which redefine `--spar-control-height` and `--spar-control-padding` for the subtree; small also takes the caption size. Of two sizes on one element the one closer to the content wins, and `regular` returns to the default inside a larger or smaller one |
| `.labelsHidden()` | `spar-labels-hidden`, which visually hides the label of every control below it with the clip pattern of `spar-visually-hidden`, so the label takes no room and stays the control's accessible name; see below |
| `.lineLimit(_:)` | `spar-line-limited` (and `spar-line-limit-one` for a limit of 1) with the style `--spar-line-limit`; `nil` sends `spar-line-unlimited`, which lifts a limit from further out. The limit is inherited by every `Text` below, the nearest wins; a limit of zero or less warns and sends nothing |
| `.multilineTextAlignment(_:)` | `spar-text-align-<leading, center, trailing>`; inherited by every `Text` below, and visible only when text wraps |

| Modifier | Style or attribute |
| --- | --- |
| `.gridCellColumns(_:)` | style `grid-column-end: span <n>`; a count below 1 warns and sends nothing |
| `.opacity(_:)` | style `opacity`, clamped to 0 to 1 with a warning outside it; not animated, and the view stays in the accessibility tree and focus order |
| `.accessibilityLabel(_:)` | `aria-label`, and a `role` when the element has none that takes a name: `img` for text, `svg` and `img`; `group` for a container; `region` for a scroll region. Buttons, fields and dialogs get none |
| `.accessibilityHint(_:)` | `aria-description` |
| `.help(_:)` | `data-spar-help`, which the renderer shows as a tooltip ("Tooltips" in `docs/protocol.md`), and `aria-description` with the same text unless `.accessibilityHint` is on the same element, which wins whichever modifier is further out. Touch has no hover, so the description is a touch user's route to the text |
| `.draggable(_:)` | `data-spar-drag`, the payload type's token, and listeners for `spar-dragstart` and `spar-dragend`; the page runs the drag ("Drag and drop" in `docs/protocol.md`) and Swift reads the payload when it starts. The content must render one element. The keyboard picks up any draggable element except a control (a button, a field, a link, or an element with a control's role), which keeps Space and Enter for its own action; the keyboard path is for other content. For every move to be reachable without dragging, an app also offers it as a command, such as a "Move to…" menu or button, as WCAG 2.2's 2.5.7 (Dragging Movements) asks and native apps do |
| `.dropDestination(for:action:validate:isTargeted:onDropState:)` | `data-spar-drop`, the token of the type it takes, and listeners for `spar-dragenter`, `spar-dragleave` and `spar-drop`; the page highlights it only for a drag of the same token. When a drag of the type starts, Swift asks `validate` about the payload and sends a `refuseDrops` op naming the destinations that refuse it, with their reasons, which the page shows with `spar-drop-refused` and an `aria-description`; a release on one ends the drag as `refused`. Swift asks again when a destination appears or renders during the drag and before every drop, so `action` never sees a value `validate` refuses. `onDropState` hears `idle`, `accepting` or `refusing` as the drag starts, targets and leaves the view, and ends. The content must render one element; development builds warn about one with neither an accessibility label nor text, since the keyboard's drag names each place by one of them |
| `.onHover(perform:)` | listeners for `pointerenter` and `pointerleave`, which the renderer sends for a mouse or pen only ("Hover" in `docs/protocol.md`). The content must render one element. The runtime calls the action with `false` if the view is removed while hovered |
| `.onTapGesture(count:perform:)` | `data-spar-tap`, the counts the view listens for separated by spaces, and a listener for `spar-tap`, which the renderer dispatches for a primary click or a finger's tap of one of those counts that doesn't start on a control inside ("Taps" in `docs/protocol.md`). The content must render one element. A card stays tappable while its own buttons, menus and links keep their clicks, and the click that ends a drag is not a tap. As in SwiftUI it has no keyboard path and no cursor: an app also offers the action as a button or a command. A count below 1 is ignored with a warning |
| `.hoverEffect(_:)` | the class `spar-hover-highlight` for `.highlight` and `.automatic`, or `spar-hover-lift` for `.lift`; the rules are CSS in `@media (hover: hover) and (pointer: fine)`, as are the controls' own `:hover` rules ("Hover" in `docs/theme.md`) |
| `.accessibilityValue(_:)` | `aria-valuetext`, only on `slider`, `progressbar`, `meter` and `spinbutton` (and a focusable `separator`); elsewhere a warning and nothing sent |
| `.accessibilityHidden(_:)` | `aria-hidden="true"`; a warning on an element that takes focus. `false` sends nothing |

`.labelsHidden()` acts on the labels a control draws, and keeps each one as the control's name.
A forms field's `label` element and a `Stepper`'s title are clipped to a point and taken out of the flow, which leaves them in the accessibility tree; a `display: none` label would drop out of it.
A `Toggle`'s title is the text of its button, so the class sets the button's `font-size` and `gap` to zero: the text stays in the button, still its name, and the switch or box is drawn from sizes in tokens that do not depend on the font.
A `TextField`, `SecureField`, `SearchField` and `TextEditor` draw only their prompt, a `Slider` and a `Picker` draw their titles nowhere (the title is the `aria-label`, or for a menu picker part of the button's name), so the class changes nothing on them.
A forms field under it also gives up the empty message line it otherwise reserves, and the gap above it (`display: none` on an empty `.spar-field-message`), so the field is its input alone until a message appears, when the field grows to show it.
Because it is a class with descendant rules, one on a container covers every control inside it.

Some built-in modifiers change what a control is rather than how it looks, so a class cannot carry them.
`.toggleStyle(_:)`, `.progressViewStyle(_:)` and `.pickerStyle(_:)` pass their style down the graph's context, like `.disabled`, and the nearest one wins.
`Toggle`, `ProgressView` and `Picker` read it when they render, and a change re-renders them; a `Toggle` inside a `Menu` is always a menu item.
A `Picker`'s style changes its element's structure and role, so changing it remounts the picker.
A slider's value travels as the decimal text of its `Value`, read with `NumericTextConvertible` (`Int`, the other standard integers, `Double`, `Float` and `Decimal`), so a `Decimal` never passes through a `Double`.
`Decimal` does not conform to `LosslessStringConvertible` in Foundation or in Wasm's FoundationEssentials, which is why that protocol exists.
The runtime brings what the page reports into the range and onto the step's grid before it reaches the binding, answers with `setInputValue` if the binding then holds something other than what the page showed, and warns, without quoting the text, about text that is not a number.
A step that is zero, negative or larger than the range warns and is ignored.
Modifiers that set attributes, such as `.accessibilityValue(_:)`, `.accessibilityLabel(_:)` and `.help(_:)`, reach the slider's `input` and not the row.
The renderer's coalescing, the `spar-editing` event and the fill are described under "Sliders" in `docs/protocol.md`.
`onEditingChanged(false)` is not guaranteed if the slider is removed during a drag.

The segmented and radio-group styles allow no selection, with nothing checked, but offer no way back to it, as a native radio group; a `clearTitle` applies to the menu style only.
A `ProgressView`'s `automatic` style is circular without a value and linear with one.
A progress value outside `0...total` is clamped with a warning, and a total that is not positive makes the view indeterminate with a warning.
Its fill changes with `--spar-duration-fast` and so not at all under reduced motion.
Under `prefers-reduced-motion: reduce`, an indeterminate bar is a full stripe pattern and an indeterminate ring keeps its static 270 degree arc, so neither reads as a value.

A built-in modifier may send only the style names on a fixed list (`modifierStyleNames` in `Sources/SparRuntime/HostMapping.swift`, pinned by a test), with a unitless number or a `var(--spar-...)` value (or `span` and a count for `grid-column-end`), so the tokens-only rule also holds for what the runtime sends.
Where two modifiers set the same style or attribute, the one further out wins.
The renderer gives a `Text` that a line limit cut its full text as its `title` while the pointer is over it (it measures then, so nothing is observed), and takes the title off again when the text fits.
An explicit accessibility modifier wins over the name a control sets itself.
An attribute modifier on content that renders more than one element warns and is ignored; wrap the content in a stack.
If the content later changes to one element the attributes apply, and back to several they are removed.

A custom `ViewModifier` is rendered like a composite view; its `content` renders the modified view in place.

### Conditional modifiers

`.modifier(_:when:)` applies a modifier only while a condition holds, and the modified view keeps its identity, and so its state, either way.
There is no `.if { }` helper: its two branches would be different views, so switching between them would remount the view.

- **Built-in modifiers** add their classes while active and none while not; turning one on or off sends only `setClass` ops.
- **Environment overrides** apply while active; turning one on or off re-renders the views below it that read the key and see no closer override.
- **Layout modifiers** (`.padding`, `.frame`, `.fixedSize`) keep their element while inactive, with no sizes and centered alignment, so it has no effect on layout.
- **Custom modifiers** render their body while active and the content directly while not.
  When one turns on, the content's existing node moves into the body, where the first `content` placeholder is, and its elements are moved with `insert` rather than created again.
  When it turns off, the content's elements are moved out before the body is removed.
  A body without a placeholder unmounts the content, and a second placeholder mounts a new copy.
  The modifier's own `@State` is kept while it is off; views inside the body, other than the content, start fresh each time it turns on.

## Where controls differ from SwiftUI

Some of SwiftUI's quirks are not carried over, because they compile, run and quietly do the wrong thing.
Each deliberate difference is a row here.

| SwiftUI quirk | Spar |
| --- | --- |
| A `Picker`'s selection is matched against each option's `.tag`, whose type must equal the selection's type; a mismatch (a `String?` binding against `.tag("a")`) selects nothing and says nothing | The options are data of the selection's own type, `Picker(_:selection:options:option:)`, and there are no tags. Selection and options share one `Value`, so a mismatch does not compile. A selection that is not among the options, which types cannot rule out, shows the placeholder with nothing checked and is reported |

A `Picker` has a `PickerOption` per value, a title and an enabled flag, rather than a view: the menu style can show only text, and a typed title makes dropping anything else impossible.
It draws no title; the title is its accessible name, as a `TextField`'s prompt is.
`.pickerStyle(.automatic)` is `.menu`; there is no switching by size.

## Updates

The runtime keeps a graph of mounted views and reconciles each new value against it by structural identity: the path of tuple positions, conditional branches and `ForEach` ids, together with each view's type.

- The same identity updates in place: the old and new element descriptions are diffed, and only changed classes, attributes, styles, text and input values are sent.
- A different branch or type unmounts the old subtree with one `remove` per top-level element, and mounts the new one, assembled off-screen and inserted before the next sibling's first element.
- Event handlers keep their handler ids across updates; a new closure costs no ops.
- `ForEach` children are matched by id. Removed ids are unmounted, new ids mounted, and only children outside the longest run already in order are moved, one `insert` per top-level element. If two elements share an id, the first is shown and the runtime warns.
- `.id(_:)` gives the view it modifies an explicit identity, with no element of its own.
  While its value stays equal the view updates in place; when it changes to an unequal value (a different type counts as unequal) the content is unmounted and mounted again where it stood, with fresh `@State` and new elements.
- `ScrollViewProxy.scrollTo(_:anchor:)` looks for its id below the `ScrollViewReader` the proxy came from, in document order, among `ForEach` ids and `.id(_:)` values.
  The target's first element gets `call scrollIntoView` with `start`, `center`, `end` or `nearest` (the anchors `.top`, `.center`, `.bottom` and `.nearest`).
  The call is sent at the end of the frame that follows the request, after every insert, so a target mounted in that frame exists.
  An id that matches nothing reports a warning once and does nothing.
- A composite view whose type is `Equatable` and whose value is unchanged is not re-evaluated.

## State and dependencies

While the runtime evaluates a view, it records what the view reads: `@State` values (directly or through a `Binding`), `@Environment` values, and properties of `@Observable` models. `SparUI` (through `SparApp`) re-exports Observation, so a model needs only `import SparUI` or `import SparApp` on every platform; on macOS Foundation brings Observation in, but in Wasm and on Linux nothing does.
Primitives' own reads count too; a `Toggle` bound to a parent's state depends on that state.

- **Keeping state.** On a view's first render, the runtime keeps the boxes of its `@State` properties, found with `Mirror` in declaration order, as the view's storage. Later values of the view are linked to that storage before `body` runs. `@State` must be a stored property of the view or custom modifier itself; state inside a nested struct is not found.
- **Invalidation.** A write marks the readers dirty. Writing a value equal to the current one, for an `Equatable` type, marks nothing. A write during a `body` is applied in the next pass, with a warning.
- **Environment.** A view's environment is the defaults with every `.environment` override above it applied. When an override's value changes, only views below it that read that key, and see no closer override of the same key, are marked dirty. Values whose type isn't `Equatable` always count as changed.
- **Observation.** Each evaluation runs inside `withObservationTracking`. Its change callback may arrive on any thread, so it hops to the main actor before marking the view dirty.
- **Update passes.** The runtime asks its `FrameScheduler` for a frame when something becomes dirty, and at most once until that frame runs. The pass re-renders dirty views parents first and sends one frame, so several changes in one turn cost one pass. A parent's re-render reaches its child views as in "Updates" above; a child that is `Equatable` and unchanged is skipped unless it is dirty itself.
- **Events and pending changes.** An event's handler runs at once, and the changes it makes wait for the next pass, so events a frame apart each see the one before. Escape on a dialog and a key press are decided by what the last pass rendered, whether a sheet may close and which shortcuts are on, so before one of them the runtime finishes a pass that's waiting, with its `onChange` work: a server's session can get typing and Escape at once, and Escape must see the typing. `HeadlessHost.deliverTogether` sends events back to back, as a server delivers them, for tests.
- **Render records.** `Runtime(onRender:)` receives a `RenderRecord` for each `body` that runs in an update: the view's type and why it ran (a named `@State` property, an environment key, an `@Observable` property, or its parent's re-render). Reasons are collected only while a receiver is set. `HeadlessHost.renders` keeps them for tests, and `startSpar({ logRenders: true })` logs them in the browser. Each record also has its update pass. The graph inspector (`docs/devtools.md`) is built on them.
- **Headless tests share the main actor.** Every `HeadlessHost` runs on the one main actor, so tests that Swift Testing runs in parallel take turns, and a wall-clock deadline in one test counts the other tests' work too. Group view suites under one parent suite marked `.serialized`, or wait with `settle(until:timeout:)` and a generous timeout, which settles, checks the condition (it takes the host, so `{ $0.find(text: "Ready") != nil }` works) and sleeps a few milliseconds between checks until the timeout passes, then throws `HeadlessError.conditionNotMet`. Sending an event to a `nil` node, as when a `find` found nothing, throws `HeadlessError.noNode`; `unknownNode` is kept for ops that name a node the tree doesn't have.
- **Bindings to models.** `@Bindable var model` gives `$model.property` as a `Binding`, and `Bindable(model).property` gives one without the property wrapper; reads through them are tracked like any other read of the model.
- **Lifecycle.** `.onAppear` runs after the frame that inserts the view's elements, so the elements are in the page, in mount order with parents first. `.onDisappear` runs after the frame that removes the view, whether it was removed or replaced. `.task` starts at the same point as `.onAppear` and is cancelled the moment its view is removed; `.task(id:)` cancels and starts again when its id changes to an unequal value, and keeps running when the id is equal; cancellation is asynchronous, so the old task may still be finishing when the new one starts. Tasks run on the main actor, and a write a task makes after its view is gone changes nothing: no pass, no frame, no warning.
  In a `NavigationStack`, a screen that isn't on top is not shown, so as in SwiftUI it has disappeared: covering a screen with a push runs its `.onDisappear` and cancels its `.task`, and uncovering it runs `.onAppear` again and starts its `.task` again.
  A screen that is built hidden, such as the lower screens of a deep link, runs none of this at build; its `.onAppear` and `.task` run when it is first shown.
  `.onChange(of:initial:)` runs its initial action when the view first appears, so for such a screen when it is first shown, and not again on later appearances; changes are still heard while a screen is covered.
  A screen that leaves the path while covered doesn't run `.onDisappear` a second time, and one removed before it was ever shown never runs it.
  This changes what a stack's lower screens did before, when their lifecycle ran as long as they were on the path (see "Navigation" below).
- **Focus.** `@FocusState` is state like `@State`, and `.focused($state, equals: value)` or `.focused($isFocused)` ties it to the first focusable control below (a button, toggle or text field). The control's `focus` and `blur` events set and clear the state, a blur and a focus together costing one pass; when the state changes to a control, the runtime calls `focus` on it, and `blur` when it's cleared while that control has focus. Calls are sent at the end of the frame, after every insert, and never echo a move the user made. Tab order is document order.
- **Navigation.** `NavigationStack(path:root:destination:)` keeps every screen on its path mounted, hiding all but the top one (`spar-screen-hidden`, out of layout), keyed by position and value, so a screen keeps its state while it's on the path and loses it when it leaves. `NavigationLink` pushes onto the nearest stack; a value of another type reports a warning and does nothing. The first stack in a window or page takes part in its `NavigationHistory`: each path change is an entry, back and forward restore paths, and in the browser each entry is a page history entry whose URL fragment is the path as JSON, so deep links and reloads open the same screen. `.navigationTitle` titles the window or document; values published on hidden screens are suspended, so the top screen's title wins even when several screens mount at once.
- **Navigation.** `NavigationStack(path:root:destination:)` keeps every screen on its path mounted, hiding all but the top one (`spar-screen-hidden`, out of layout), keyed by position and value, so a screen keeps its state while it's on the path and loses it when it leaves. `NavigationLink` pushes onto the nearest stack; a value of another type reports a warning and does nothing. The first stack in a window or page takes part in its `NavigationHistory`: each path change is an entry, back and forward restore paths, and in the browser each entry is a page history entry whose URL fragment is the path as JSON, so deep links and reloads open the same screen. A fragment changed on an open page (an address pasted into the bar) is a deep link too: the path it holds is shown and becomes the entry after the current one, so Back returns to the previous path; one the app can't read is warned about and the URL goes back to the current path. A screen of the stack is shown only while it is on top, and its lifecycle follows: `.onAppear` and `.task` run when it is first shown (a screen built hidden behind a deep link waits for that), `.onDisappear` runs and `.task` is cancelled when a push covers it, and uncovering it runs `.onAppear` and starts `.task` again, as in SwiftUI. That means a `ScrollViewReader.scrollTo` in a screen's `.onAppear` takes effect when going back to it. `.navigationTitle` titles the window or document; values published on hidden screens are suspended, so the top screen's title wins even when several screens mount at once.
- **Split views.** `NavigationSplitView { sidebar } detail: { detail }` renders a `div.spar-split` of a sidebar column, `--spar-sidebar-width` wide, beside a detail column that takes the rest. It fills the space it's offered, each column lays out its content as a leading `VStack` from the top, and each scrolls on its own: in a parent of a fixed height the split gives up height to it, so a column longer than the window scrolls inside it. In the browser the sidebar has the surface color and a divider line; on desktop it is clear, showing the window's vibrancy.
- **Toolbars.** `.toolbar { }` wraps the view in a `VStack` with no spacing whose first child is the bar, so the bar is where the modifier is: there is no hoisting, and a toolbar on a screen of a `NavigationStack` hides with it (`spar-screen-hidden`). Put it on a column's content, not on the `NavigationSplitView`: above the split it would stand between the root and the split, and the macOS sidebar would stop running up behind the window's buttons. The closure's items are read through tuples, `if` and `ForEach`; a `ToolbarItem` or `ToolbarItemGroup` puts its views in the cluster its placement names, and any other view is an `.automatic` item left whole, so it keeps its state. A view that wraps a `ToolbarItem` in its body, or a `ToolbarItem` with a modifier on it, counts as that plain view. Items keep their identity by their place in the closure (and the `ForEach` id), not their cluster. Buttons in the bar are borderless unless an item says otherwise. The bar is `position: sticky` at the top of the column that scrolls, below that column's padding for the window's title bar, and draws no title: `.navigationTitle` is the window's or the tab's, and an app that wants one in the bar writes it as a `.principal` item. There is no overflow menu, no automatic back button and no sidebar toggle. The contract is "Toolbars" in `docs/protocol.md`.
- **Popovers.** `.popover(isPresented:edge:showsArrow:content:)` and `.popover(item:edge:showsArrow:content:)` wrap the view in a `display: contents` anchor and mount a `div.spar-popover` right after it only while the binding says so, like a sheet; the page opens it (`call showPopover`, sent after the frame's inserts), places it beside the view on `edge` (a preference: it flips to the other side without room and is then held inside the window), and dismisses it on a click outside or Escape, which sets the binding to `false`. `edge` names the side of the view the popover is on, so `.bottom` is below, where SwiftUI's `arrowEdge` names the arrow's side. There is no `attachmentAnchor`, no adaptation to a sheet on a narrow window, and no veto of a dismissal. Its content mounts when it opens and unmounts when it closes, an item popover keys it by `id`, and `@Environment(\.dismiss)` closes it. It points at the last element the view renders, and a view that renders several reports a warning, so wrap such a view in a stack. A popover is as wide as its content up to `--spar-popover-max-width` and as tall as its content; a `ScrollView` inside bounds itself by the window less a margin. A popover that must hold input is a sheet. The contract is "Popovers" in `docs/protocol.md`.
- **Sheets and alerts.** `.sheet(isPresented:onDismiss:content:)` and `.sheet(item:onDismiss:content:)` present a `dialog.spar-sheet` beside the presenting view while the binding says so, opened with `showModal`; a closed sheet isn't in the page, so it never affects layout. Its content mounts when it opens and unmounts when it closes, and an item sheet keys its content by the item's `id`, so a new item replaces it without closing. Inside, `@Environment(\.dismiss)` closes it, and `.interactiveDismissDisabled(_:)` holds it open against Escape. `.alert` and `.confirmationDialog`, by `isPresented` or an item, present a `dialog.spar-alert` with `role="alertdialog"`, labelled by its title: the title and message, then the buttons, cancel buttons first. Any button closes it after its action; Escape runs the cancel button. An alert with no buttons gets OK, and a confirmation dialog always has a cancel button, Cancel if none is given. The button with the focus when it opens, which Return activates, is the last one that isn't cancel, unless that one is destructive; then it's the cancel button. While a dialog is open, only the keyboard shortcuts of buttons inside the topmost one work. A dialog that goes, with its binding or with the view that presents it, is closed before it's removed.
- **Plugin elements.** A `PluginElement` renders as its plugin's custom element, `<spar-namespace-name>`, with the attributes, properties, event handlers and content it describes, if its plugin is registered in `App.plugins`; otherwise it renders nothing and warns once. See `docs/plugins.md`.
- **Measurement.** `SizeReader { size in ... }` renders a `div.spar-measured` that fills the space it's offered, listened to for `resize`. It mounts empty; when the renderer reports its size, the content is built from it in one more update pass, and each later change of size rebuilds it once. Its size never depends on its content, so it can't loop. On a hidden screen it isn't reported, so it keeps its last size.
- **The layout overlay.** In debug builds, a page in the browser toggles the layout overlay with Control-Option-Command-L, a shortcut the runtime handles itself and lists with the page's own, and the desktop host from its Debug menu; the runtime sets the root's `data-spar-overlay`, and the renderer draws it.
- **Button roles.** `Button(_:role:action:)` with `.cancel` draws a quiet button (`spar-button-cancel`) and with `.destructive` one in the destructive color (`spar-button-destructive`).
  A destructive button is a solid destructive fill in the default and `.borderedProminent` styles.
  In `.bordered` and `.borderless` it keeps the style's background, hover and pressed colors, and its label takes the destructive text color.
  `.foregroundStyle(_:)` colors the label of a bordered or borderless button, set on the button or on a view around it; a button with a fill never takes it.
  The label color is built on the button from two inherited flags that the style classes set and a `--spar-button-foreground` that the `spar-foreground-*` classes set, because a custom property set by a style resolves where the style is and would miss a foreground style between the style and the button.
- **The plain button style.** `.buttonStyle(.plain)` draws the label alone: no padding, border, fill or shadow, at rest, under the pointer or pressed, and no minimum height, in the color and font of the text around it rather than the accent.
  A plain button is still a button: it takes the focus and shows the focus ring, answers Space and Return, and is named as a button; disabled, its label is secondary text, and a destructive one's label is destructive text.
  Its label inherits its color, which the inherited custom properties of the other styles can't carry, so the runtime resolves the nearest button style through the graph's context and gives each button and `Menu` button under the plain style the class `spar-button-plain`; the style's own class, `spar-button-style-plain`, still goes on the element it modifies.
- **Changes.** `.onChange(of:initial:_:)` runs its action after the frame in which the value changed to an unequal one, and as the view appears when `initial` is true.
- **Unmounted views.** References to views carry a generation, so a change that arrives after a view was unmounted, or after its slot was reused, is ignored.

## Diagnostics

`Runtime` and `HeadlessHost` take a `RuntimeDiagnostics`.
`.development`, the default in debug builds, runs checks for mistakes that compile and run but quietly lose state; `.off`, the default in release builds, skips them.
Warnings about errors that did happen, such as duplicate `ForEach` ids or a write during `body`, are reported either way.

A `Picker` whose selection is not one of its options, or that has duplicate options, is reported once, in release builds too, naming its title and its option count and never the value, since a value can be data; duplicates show the first of each.

The development checks look for unstable identity, and report each `ForEach` once:

- **Ids that change on every read.** The runtime reads a `ForEach`'s ids a second time from the same data; if they differ, an id is computed fresh on each access, such as `var id: UUID { UUID() }`.
- **Ids created in `body`.** When a `ForEach` replaces every item, with the same number of items, on 3 updates in a row, its ids are probably made while building the data, such as `names.map { Row(id: UUID(), name: $0) }`.
  An update that keeps any id, or changes the count, resets the streak.
  Paging through pages of equal size can trigger it too, which is why the warning says "probably".

Two more checks concern lists.
A `List` of over 500 rows with no `.listRowHeight(_:)` is reported once in development, since it renders every row; the height lets it render only the rows in view.
A control (`Button`, `Toggle`, a text field and the like) in a row of a list that selects its rows is reported, found through the structure that can be read without running a custom view's body, in release builds too; a row with controls belongs in a list with no selection.
`.listRowHeight(_:)` on a list of sections or of views has no effect and is reported.
