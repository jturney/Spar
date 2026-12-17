# Theme

How Spar looks, and the rules that keep it consistent.

## Tokens

`Renderer/css/tokens.css` is the only file that writes a color, size, font or timing.
Every other stylesheet reads its custom properties, and `Renderer/test/theme.test.ts` fails on any literal elsewhere: hex colors, color functions, named colors, lengths, durations, and font properties that aren't tokens.
Zero, unitless numbers and percentages are allowed.

| Group | Tokens |
| --- | --- |
| Color | `--spar-color-*`: backgrounds (`bg`, `surface`, `elevated`, `field`, `control`, `control-hover`), text (`text`, `text-secondary`, `text-placeholder`, `text-on-accent`, `text-on-destructive`, `text-destructive` for error messages, `text-accent` for accent-colored text, and `text-positive` and `text-negative` for signed changes), accent and destructive and their states, `selection` for selected rows, `category-1` to `category-6` for tags and pills that show one color per category, each with a `text-on-category-1` to `text-on-category-6` for the text on it, `chart-1` to `chart-6` for charts' series, `border-field`, `focus-ring`, the switch, `shadow`, `backdrop`, and the layout overlay's `overlay-outline`, `overlay-highlight`, `overlay-label` and `overlay-label-text` |
| Type | `--spar-font-family` (Inter), `--spar-font-family-mono` (the system's monospaced face), the weights `--spar-font-weight-ultra-light` (100), `-thin`, `-light`, `-regular`, `-medium`, `-semibold`, `-bold`, `-heavy` and `-black` (900), and a size, line height and letter spacing for each style |
| Spacing | `--spar-space-1` to `--spar-space-8`, on a 4 px grid |
| Shape | radii and the border width |
| Elevation | `--spar-shadow-1`, `--spar-shadow-2`, and `--spar-shadow-3` for dialogs |
| Controls | control height (`--spar-control-height-small`, `-regular`, `-large`) and padding, field width, switch, checkbox and radio size, the chevron size, the menu's maximum height, the slider track height and thumb size, `--spar-search-width` (a toolbar's search field), the progress thickness, circle size and cycle, focus ring width and offset, `--spar-table-row-height`, `--spar-list-row-height`, `--spar-devtools-width`, and `--spar-chart-line-width`, `--spar-chart-point-radius`, `--spar-chart-proportion-thickness` and `--spar-chart-area-opacity` (stronger in dark mode, where a light tint is lost) |
| Icons | `--spar-icon-size-caption`, `-body`, `-headline`, `-title` and `-large-title`, which the text style classes copy into `--spar-icon-size`, and `--spar-icon-stroke`, the line weight in pixels, the same at every size |
| Layout | `--spar-sidebar-width`, a split view's sidebar; `--spar-toolbar-height`, a toolbar's least height; `--spar-sheet-width` and `--spar-alert-width`; `--spar-popover-offset`, the gap between a floating element and what it points at, `--spar-popover-max-width` and `--spar-popover-arrow-size`, a popover's widest and its arrow's side, and `--spar-tooltip-max-width` |
| Motion | `--spar-duration-fast` and `--spar-easing-standard`, and the spring of `Animation.default`, `--spar-motion-spring-duration` and `--spar-motion-spring-bounce` (`docs/motion.md`); `--spar-tooltip-delay`, how long a tooltip waits (the renderer reads it); durations are 0 when the OS asks for reduced motion |
| Drag and drop | `--spar-drag-threshold`, how far a mouse or pen moves with its button held before a press becomes a drag, and `--spar-drag-hold`, how long a finger rests first (the renderer reads both); `--spar-drag-source-opacity`, how faint a dragged view's place is; `--spar-drop-refused-opacity`, how faint a destination that refuses the drag is. A targeted drop destination takes `--spar-color-selection` as its fill and a `--spar-focus-ring-width` ring of `--spar-color-focus-ring` inside its edge, a refusing one only the ring, in `--spar-color-destructive`, and the preview that follows the pointer has `--spar-shadow-2`, so drag and drop adds no color |

## Color schemes

The colors come in a light set and a dark set, chosen by the OS setting through `prefers-color-scheme`.

Every pair of colors used together is listed in the theme test and checked in both schemes:

- text on each background it appears on meets WCAG AA for normal text, 4.5:1;
- a control's boundary, the focus ring and the switch meet 3:1 against what is next to them (WCAG 1.4.11).

A new color token must join a pair, or the test fails.

## Type

Inter 4.1, the variable font, is bundled in `Renderer/fonts/` under the SIL Open Font License (`Inter-LICENSE.txt`), so text looks the same on every OS.
Inter is the decided face, as the Handoff's visual defaults record.

| Style | Size / line height | Weight |
| --- | --- | --- |
| `largeTitle` | 28 / 36 | bold |
| `title` | 20 / 28 | semibold |
| `headline` | 14 / 20 | semibold |
| `body` | 14 / 20 | regular |
| `caption` | 12 / 16 | regular, secondary color |

`.monospacedDigit()` turns on tabular figures, so digits line up in columns and numbers don't shift as they change.

A font's `.weight(_:)` (or `.bold()`) sets one of the weight tokens over the style's own, `.italic()` slants it, and `.monospaced()` sets `--spar-font-family-mono`, keeping the size and weight.
Inter is variable, so every weight from 100 to 900 is drawn as designed; the monospaced face is the platform's (`ui-monospace`, then SF Mono, Menlo, Consolas and the like), since bundling one would add a second font to every app.

In a `Text` of runs, a bold run takes `--spar-font-weight-bold`, an italic one is slanted, a monospaced one takes `--spar-font-family-mono`, and a struck one is struck through.
A link run is `text-accent`, underlined so color isn't its only cue, and turns `text` under a fine pointer, as `Link` does; it shows the focus ring when focused from the keyboard.

`.foregroundStyle(_:)` colors text from the tokens:

| Style | Token | For |
| --- | --- | --- |
| `.primary` | `text` | Running text; it undoes a style from further out |
| `.secondary` | `text-secondary` | Subtitles, captions and other secondary information |
| `.positive` | `text-positive` | A change for the better, such as "↑ $504 since last month" |
| `.negative` | `text-negative` | A change for the worse |
| `.accent` | `text-accent` | Text that acts or points somewhere; the accent color itself is not a text color |
| `.destructive` | `text-destructive` | A warning or an error |

Each meets 4.5:1 on the background, the surface and elevated surfaces, in both schemes; `text-accent` is also checked on `selection`.
Pair a positive or negative color with an arrow or a sign, so the color never carries the meaning alone.
A style reaches captions inside it too, which are otherwise secondary.

## Icons

Spar's icons are Lucide's, one weight, from a curated list in `Renderer/icons/manifest.json`: Spar's name for each, its Lucide file, and whether it mirrors in right-to-left text.
`node scripts/icons.ts` in `Renderer/` generates the three outputs from it and the pinned `lucide-static` package:

- `Renderer/src/icon-sprite.ts`, the symbols (`symbol#spar-icon-<name>`, view box 24 by 24) the renderer appends once to the page, beside the container and outside it, as an `aria-hidden` `svg`;
- `Sources/SparCore/IconName.swift`, the typed constants `Icon` and `Label` take, so a name that doesn't exist fails to compile;
- `Renderer/test/icon-names.ts`, the list the manifest test compares the other two with.

The sprite is built from DOM nodes and uses presentation attributes only, so it needs nothing from a page's content security policy.
`npm test` fails if a committed output differs from a fresh generation, if the constants, the symbols and the list disagree, or if `Renderer/icons/LICENSE-lucide` differs from the package's license.
To add an icon, add its line to the manifest, run the script, and commit the outputs.
Lucide is under the ISC license (a few icons derived from Feather are MIT); both texts are in `Renderer/icons/LICENSE-lucide`.

## Controls

- **Link:** an anchor in `--spar-color-text-accent`, underlined, that takes `--spar-color-text` while a fine pointer hovers it (inside `@media (hover: hover) and (pointer: fine)`) and has the focus ring on keyboard focus; one with no `href` (a disabled link, or one to a scheme that doesn't open) is `--spar-color-text-secondary` with no underline and the default cursor.
- **Button:** filled with the accent color, 32 px tall, with hover and pressed states.
  A cancel button is text on the control color; a destructive button is filled with the destructive color.
- **Toggle:** the title, then a switch drawn in CSS; `aria-checked` sets its state.
- **Checkbox toggle:** `.toggleStyle(.checkbox)` draws a 16 px box before the title, in the field color with the field border; checked, it fills with the switch-on color and a check mark in the switch thumb color.
  The focus ring is on the box, and a disabled checkbox keeps the control color with a secondary-text check mark.
- **Control size:** `.controlSize(.small)` and `.large` set the control height to 24 px and 40 px and the padding to the small and large steps; small also uses the caption size.
  Switch and checkbox sizes, and progress sizes, do not follow it.
- **Slider:** a 4 px track in the switch-off color, filled up to the middle of the thumb with the switch-on color, and a 16 px thumb in the field color with a field border and the first shadow; the ring is on the thumb.
  The filled part comes from `--spar-slider-fill`, which the renderer keeps in step with the value; nothing about it is animated.
  `--spar-slider-track-height` and `--spar-slider-thumb-size` are the tokens, and the track and thumb do not follow the control size, only the element's height does.
  A disabled slider takes the control color for both parts of the track and the thumb.
- **Stepper:** a joined pair of buttons, square at the control height, on the control color with a field-border divider; a button at its bound takes secondary text and no hover.
- **Progress:** a bar whose track is the control color with a field-colored border, so the remaining length meets 3:1 on the background, filled with the switch-on color; or a ring of the same colors.
  Both use `--spar-progress-thickness` and the ring `--spar-progress-circle-size`; the indeterminate cycle is `--spar-progress-cycle`.
- **Picker, menu style:** a field-colored button with the field border and a chevron in secondary text, as tall as the control height and as wide as its widest option; with nothing chosen it shows the placeholder color, and disabled it takes the control color.
  Its menu is the shared one, with a checkmark before the chosen option; a menu taller than `--spar-menu-max-height`, or than the window, scrolls.
- **Context menu:** the shared menu, opened at the pointer; a destructive item reads in `--spar-color-text-destructive` (on `--spar-color-elevated`, a pair the theme test already checks) and, chosen, takes `--spar-color-destructive` with `--spar-color-text-on-destructive`.
  `Renderer/browser/contextmenus.spec.ts` shows an open context menu in light and dark in Chromium and WebKit, and checks its place at the pointer, the flip at the window's edges, scrolling, the keyboard route, focus return and the menu above a modal dialog.
- **Picker, segmented:** joined segments on the control color inside a field-border outline, with dividers between them; the checked segment is filled with the accent color and its on-accent text, a segment under the pointer takes the control hover color, and an unavailable one reads in secondary text.
  A checked segment that is unavailable cannot keep the accent fill, so it takes the hover color and a bar along its bottom edge, which changes no metrics.
  Segments follow the control height and padding.
- **Picker, radio group:** a column of radios, each a 16 px (`--spar-radio-size`) circle in the field color with the field border before its title; the checked one has the switch-on border and a dot of the switch-on color, and the focus ring is on the circle.
  An unavailable radio reads in secondary text, and its dot too when checked.
- **Text field:** a bordered field, 32 px tall and at least 200 px wide, with a placeholder color that meets AA.
- **Search field:** the text field with a magnifier at its start in the placeholder color and a round clear button at its end in secondary text, which hovers to the control-hover color and takes the focus ring; the engines' own cancel button and decoration are hidden.
  In a sidebar column, or under `.searchable(placement: .sidebar)`, the field is on the control color instead of the field color, so it shows on a sidebar that is clear.
  `--spar-search-width` (220 px) is the width of a toolbar's field.
- **List:** rows at least `--spar-list-row-height` (32 px) tall, with `--spar-space-3` of padding.
  A selected row is on `--spar-color-selection` with the text color; the focused row, and the row a context menu is about to act on (`data-spar-context`), have the focus ring inside them.
  Plain rows have a divider under each in `--spar-color-divider`.
  The sidebar style, which is also the automatic style inside a split view's sidebar, has rounded rows (`--spar-radius-md`) a `--spar-space-1` apart, painted inside a transparent border so every row keeps one stride, no dividers, and no background, so the window's vibrancy shows.
  Section headers are in the caption size, semibold, in secondary text.
  A windowed list's rows are exactly `--spar-list-row-height` tall, from the modifier or the token, and clip their content.
- **Secure field:** the text field with its text masked; the engines' own reveal and fill buttons are hidden.
- **Text editor:** the text field as tall as its text between the fewest and most lines (three to eight unless `.lineLimit` says otherwise), then scrolling; the line height is `--spar-line-height-body` and the vertical padding `--spar-space-2`.
  Where the engine has `field-sizing: content` the stylesheet sizes it; elsewhere the renderer sets its height from the text (see "Text editors" in `docs/protocol.md`).
- **Disabled controls:** secondary text on the control color; a disabled switch's track takes the control color too.
- **Divider:** `--spar-color-divider`, a decorative color with no contrast pair.
- **DisclosureGroup:** a quiet label row the width of what's beside it, with a chevron drawn in the text color that points along the line while collapsed and turns down while expanded, over `--spar-duration-fast`, so at once with reduced motion; the hover color behind it, and the focus ring.
- **GroupBox:** the surface color, a divider-colored border, the large radius, and 16 px of padding; no shadow, since a card is part of the page rather than above it. Text on it is checked against the surface.
- **Icon:** a Lucide drawing from the sprite the renderer adds to the page (`Renderer/icons/`), as large as the text style it sits in and in the text color (`currentColor`), so foreground styles tint it and forced colors keep it.
  The line is `--spar-icon-stroke` wide at every size, with round caps and joins and no fill.
  A frame around an icon alone sizes it.
  Arrows and chevrons mirror in right-to-left text.
- **Label:** an icon and a title one `--spar-space-2` apart, centered on one line; `.iconOnly` moves the title out of sight with `spar-visually-hidden` (one pixel, clipped, not `display: none`) so it still names the icon.
- **Tooltip:** `.help`'s text in the caption size on the elevated color, with the divider border, the medium radius and the second shadow, at most `--spar-tooltip-max-width` wide and `--spar-popover-offset` from its element.
  It fades in over `--spar-duration-fast`, so at once with reduced motion, and the text is checked against the elevated color like a sheet's.
- **Popover:** the content in a column on the elevated color with the divider border, the large radius, the second shadow and `--spar-space-4` of padding, at most `--spar-popover-max-width` wide and `--spar-popover-offset` from its anchor.
  The arrow is a square of `--spar-popover-arrow-size`, turned 45 degrees, with the popover's background and the divider border on its two outer edges.
  The text is checked against the elevated color like a sheet's.
- **Toolbar:** a row of at least `--spar-toolbar-height`, with `--spar-space-3` of padding along its sides, `--spar-space-2` between items, the background color and a `--spar-border-width` divider line below it.
  It is `position: sticky` at the top of its column and above the content (`z-index: 1`); a menu from it is in the top layer, above that.
  In a sidebar column it takes the surface color, on the desktop page too, where the column itself is clear: content scrolls under a sticky bar and never shows through it.
  Its buttons are borderless, and an icon-only one is a `Label` with `.iconOnly`.
- **Layout overlay:** pink outlines and highlight, decorative, and a label whose text and background are a contrast pair; pink so it can't be mistaken for the app's own colors.
- **Sheets and alerts:** the elevated color, the large radius and the third shadow, over the page dimmed by `--spar-color-backdrop`, which is decorative like the divider.
  The elevated color is white in light mode and lifted from the background in dark mode, and text, field borders and the focus ring are checked against it.
- **Corner radius, clip and border:** `.cornerRadius` and `.clipShape` take the small, medium and large radii and the full radius; `.border` draws a `--spar-border-width` inset outline in the divider, field, accent or destructive color.
  The accent and destructive borders are checked at 3:1 on the background and the surfaces.
- **Tint:** `.tint(.destructive)` sets `--spar-color-accent`, its hover and pressed states, `--spar-color-text-on-accent` and `--spar-color-switch-on` to the destructive tokens, so every pair it produces is already checked.
  The focus ring is not remapped.
  `.tint(.accent)` restores the theme's accent from `--spar-tint-base-*`, which hold the root's values under other names, since a custom property cannot refer to itself.
  A tint between a `.borderedProminent` style and its buttons applies, since the prominent style leaves the accent to be resolved on each button.
- **Background styles:** `.background(.surface)`, `.elevated`, `.control`, `.selection`, `.accent`, `.destructive` and `.category(_:)` each set the background color and the text color that is checked against it (`--spar-color-text`, or `-text-on-accent`, `-text-on-destructive` and `-text-on-category-N`), so the pair on screen is the pair the theme test checks.
  The accent, destructive and category styles also set `--spar-foreground`, so a caption inside follows.
  `.category(_:)` takes any integer and wraps it onto the six colors (0 is the first, 6 is the first again, -1 is the sixth), so an app can pass a category's index or a stable number for it.
  The six backgrounds are soft tints for pills, with dark text in the light scheme and muted dark tints with light text in the dark scheme.
  Because the accent follows a tint, `.background(.accent)` inside `.tint(.destructive)` is the destructive color.
- **Focus:** keyboard focus shows a 2 px ring in the focus color on every control: offset from buttons and the switch, and over the border of a field.
  Inside a scroll view, which clips at its frame, every ring is drawn at its control's own edge instead (`outline-offset` of minus `--spar-focus-ring-width`), so a control at the edge keeps its whole ring.
  Just inside the ring is a band of `--spar-color-bg` (an inset shadow as wide as the ring's width plus its offset), so it reads ring, gap, fill, as the outer ring does, and stays visible on a fill of the ring's own color, such as a default button's.
  A control keeps its own shadow behind the band while focused.
  The scroll view sets `--spar-focus-ring-outset` and `--spar-focus-ring-band`, which each ring rule reads, so a new control's ring gets the inset form by reading them too; a sheet, an alert or a popover opened from inside one sets them back and has the usual ring.
  The scroll view's own ring, when it has the keyboard focus, is inside its box with no band.
  A `Link` and a link run in text keep the outer ring inside a scroll view too, with no band: a link's box is only as tall as its text, so a ring inside it would cross the letters, and the scroll view cuts the ring only where a link is flush with its edge.
- **Hover:** every `:hover` rule, in the controls' rules and in `.hoverEffect(_:)`'s, is inside `@media (hover: hover) and (pointer: fine)`, so a tap on a touch screen leaves nothing looking hovered.
  A rule that also answered keyboard focus is split: the focus half stays outside the media query, so the keyboard looks the same everywhere.
  `Renderer/test/theme.test.ts` fails on a `:hover` rule outside the media query.
- **Hover effects:** `.hoverEffect(.highlight)`, which `.automatic` is, adds the class `spar-hover-highlight`: the background becomes `--spar-color-control-hover` over `--spar-duration-fast`.
  `.hoverEffect(.lift)` adds `spar-hover-lift`: the view rests on `--spar-shadow-1` and takes `--spar-shadow-2` while hovered.
  Both are CSS only, use tokens only, and ignore keyboard focus, which has its ring.

## Screenshots

`Renderer/browser/searchfields.spec.ts` renders `searchfields.bin`, search fields plain, with text, disabled, at a toolbar's width, as a sidebar's and in a split view's sidebar, in light and dark in Chromium and WebKit, with keyboard focus on one, and checks the clear button, Escape, the debounce, Enter and the geometry.

`Renderer/browser/sliders.spec.ts` renders `sliders.bin`, sliders in light and dark in Chromium and WebKit, with keyboard focus on one, checks the fill, the heights, keyboard stepping and the order of editing events, and drags a real slider with and without answers from a page that plays a slow Swift.

`Renderer/browser/inputs.spec.ts` renders `inputs.bin`, toggle styles, control sizes, steppers and progress views, in light and dark in Chromium and WebKit, with keyboard focus on a checkbox and a stepper button, and a reduced-motion run that checks the bar's stripe and the ring's arc.

`Renderer/browser/toolbars.spec.ts` renders `toolbar.bin`, a bar with an item in each placement, and `toolbar-split.bin`, a bar over each column of a split view, in light and dark in Chromium and WebKit, also scrolled and with keyboard focus on a button; and checks that the bar stays below a column's title-bar padding while it scrolls, that the focus ring clears the bar's edge, the arrow, Home, End and Tab keys, right-to-left text, a text field's keys, and a menu from the bar.

`Renderer/browser/radios.spec.ts` renders `radios.bin`, segmented pickers and a radio group, checked, empty, with an unavailable option, disabled and in small and large sizes, in light and dark in Chromium and WebKit, with keyboard focus on a segment and on a radio; and checks the arrow, Home, End and Tab keys, right-to-left text, and the geometry.

`Renderer/browser/pickers.spec.ts` renders `pickers.bin`, menu-style pickers closed, with nothing chosen, disabled and in each control size, and their menus open, in light and dark in Chromium and WebKit, with keyboard focus on a picker's button; and checks the button's width, the menu's focus, scrolling and fit.

`Renderer/browser/modifiers.spec.ts` renders `modifiers.bin`, the small visual modifiers and the accessibility modifiers, in light and dark, with keyboard focus on a bordered button, and checks their geometry, paint and accessible names.

`Renderer/browser/theme.spec.ts` renders `Tests/VisualFixtures/gallery.bin`, every primitive in its usual states, in Chromium and WebKit, in light and dark, at rest and with keyboard focus on each kind of control.
It also renders `sheet.bin` and `alert.bin`, a sheet and an alert over a page, shooting the whole viewport, since dialogs sit in the top layer.
`Renderer/browser/icons.spec.ts` draws a sheet of every icon in the manifest, and `labels.bin`, labels beside each text style and in buttons, in the same engines and schemes; it also checks that icons draw, mirror in right-to-left text, keep their stroke in forced colors, and that an icon-only label names its button.
Baselines live in `Renderer/browser/__screenshots__/<platform>/`, since font rendering differs by platform.

A change to how anything looks fails until its screenshots are reviewed and committed:

```
cd Renderer
npm run build
npx playwright test browser/theme.spec.ts --update-snapshots
```

CI runs on Linux and never accepts a baseline by itself.
A screenshot with no Linux baseline yet is written by the run and then fails the job, which uploads the new images as `new-screenshot-baselines`; after review, commit them into `browser/__screenshots__/linux/`.
A changed screenshot fails too, and the job uploads the actual and diff images as `browser-test-results`; after review, copy the actual images over the baselines.
