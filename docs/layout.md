# Layout

The layout rules every backend must follow.
They are Spar's own rules, not "whatever CSS does": the DOM backend implements them with the CSS in `Renderer/css/layout.css`, and the browser tests check them against hand-worked geometry.

Lengths are CSS pixels.
Leading and trailing follow the reading direction: in left-to-right text, leading is left.

## Flexibility

A view is either as large as its content along an axis, or **flexible** along it: it takes all the space its parent offers there.
Flexibility comes from a few views and spreads outward through every container, up to the root or to a frame that fixes that axis.

| View | Horizontally flexible | Vertically flexible |
| --- | --- | --- |
| `Spacer` | in an `HStack` | in a `VStack` |
| `HStack` | if a child is; a `Spacer` child counts | if a child other than a `Spacer` is |
| `VStack` | if a child other than a `Spacer` is | if a child is; a `Spacer` child counts |
| `.padding` | if its content is | if its content is |
| `Button` | if its label is | if its label is |
| `.frame(width:height:)` | no, when it gives a width; otherwise if its content is | the same, for the height |
| `.frame(minWidth:maxWidth:...)` | yes, when it gives a maximum width; otherwise if its content is | the same, for the height |
| `.fixedSize()` | no, when it fixes the width; otherwise if its content is | no, when it fixes the height; otherwise if its content is |
| `Divider` | in a `VStack`, as the stack is flexible across | in an `HStack`, likewise |
| `ZStack` | if a child is | if a child is |
| `Grid` | if a column has a cell that spans one column and is | if a row has a cell that is |
| `.overlay`, `.background` with a view | if the modified view is; the layer never counts | if the modified view is |
| `TextField`, `SecureField`, `TextEditor` | yes | no |
| `Slider` | yes | no |
| `ProgressView`, linear | yes | no |
| `ProgressView`, circular | no | no |
| `SizeReader` | yes | yes |
| `ViewThatFits` | on each axis it measures; otherwise if a child is | the same, for the height |
| `ScrollView(.vertical)` | if its content is | yes |
| `ScrollView(.horizontal)` | yes | if its content is |
| `ScrollView([.horizontal, .vertical])` | yes | yes |
| `Text`, `Toggle`, `Picker` | no | no |
| `Image` | no | no |
| `Image` with `.resizable()` | yes | yes |
| `Image` with `.resizable()` and a ratio | yes | no |

The runtime works flexibility out and sends it to the renderer as the classes `spar-fill-h` and `spar-fill-v`, so the CSS only ever looks at an element's direct children.
The one exception is the anchor of a `.contextMenu` or a `.popover`, which takes no box (`display: contents`): the rules reach through it, so a flexible view under one grows and fills exactly as it does without the anchor.
When a change makes an element gain or lose flexibility, the runtime updates that element and each container around it whose flexibility changes as a result, in the same frame.

A `Button` lays out its label as an `HStack` does, in every button style: a label that is flexible fills the button along that axis and lays out inside it, so `HStack { Text(title); Spacer(minLength: 0) }` or `.frame(maxWidth: .infinity, alignment: .leading)` puts the title at the button's leading edge, and a label flexible vertically fills a button that its row makes taller.
A label that isn't flexible stays centered in the button.
The visual fixture `button-label-fill` covers it, checked by `Renderer/browser/buttons.spec.ts`.

### Unbounded axes

A scroll view offers its content no bound along its scroll axes, as SwiftUI proposes no height (or width) there.
On such an axis a view is never flexible: it is as large as its content, however deep it sits in stacks, paddings, frames and anchors, and whatever its siblings are.
So in a vertical `ScrollView`, an `HStack(alignment: .top)` beside a tall sidebar does not stretch a column that holds a scroll view or a `.frame(maxHeight: .infinity)` to the sidebar's height; the column is as tall as its content, and a scroll view in it is as tall as its own content.
The axis is bounded again inside:

- a frame that gives a size, or a finite maximum, on that axis;
- a `SizeReader`, a split view's column, a popover and a sheet or alert, which have their own size.

A frame with only a minimum, or with an infinite maximum, does not bound the axis.
A scroll view along the other axis leaves the axis unbounded, and one along the same axis keeps it so.
The runtime leaves `spar-fill-h`, `spar-fill-v`, `spar-shrink-h` and `spar-shrink-v` off every element on an unbounded axis, so the CSS needs no rule of its own, and a frame that starts or stops bounding updates the classes of the elements inside it in the same frame.
The visual fixtures `scroll-unbounded-row` and `scroll-unbounded-column` cover the rule on each axis, checked by `Renderer/browser/scroll.spec.ts`, and `Tests/SparRuntimeTests/ScrollViewTests.swift` the classes the runtime sends.

## Stacks

- A stack places its children in a line, with its spacing between each pair: the `spacing` argument, or 8 px (`--spar-space-2`) when it's `nil`.
- Across the line, the stack's alignment places each child: `leading`, `center` or `trailing` for a `VStack`, and `top`, `center` or `bottom` for an `HStack`.
  A child that is flexible across the line fills it instead.
- A stack that isn't flexible along its line is exactly as long as its children and spacing.
- When a flexible `VStack` is longer than that, the leftover space is shared equally among its children that are flexible along the line, on top of each child's own height.
- In a flexible `HStack`, the space its other children and spacing leave is shared equally among its children that are flexible along the line, whatever their content, as in SwiftUI.
  A flexible child is never narrower than its content's narrowest width: its fixed-width content, or its longest word, so text in it wraps to its share rather than widening it to the text's width on one line.
- A stack that has leftover space and no flexible child to give it to centers its children.
- A row whose children fit is laid out by the rules above: each child that isn't flexible keeps its width.
  Spar does not copy SwiftUI's equal shares when there is room, so a text beside a text field keeps its line.
- When a row's children (their widths, the spacing and each `Spacer`'s minimum) are wider than the row, the children that can give up width do so, sharing the deficit in proportion to their widths, each down to its own minimum:
  - a `ScrollView` along its axis, and the containers around it marked `spar-shrink-h` (see "ScrollView" below), to zero;
  - a `Text` with a line limit (see "Text" below) to zero, cut with an ellipsis;
  - any other **compressible** child (see the table below) to its narrowest width: its longest word or its fixed content, whichever is wider.
- A flexible child is unchanged: it starts from zero and is never narrower than its narrowest width, so it is already at its minimum when a row overflows.
- Otherwise children never shrink: a `Button`, a `Toggle` and the other controls keep their width, and a `Spacer` keeps its minimum.
  What still doesn't fit overflows the stack, centered.
- In a column, a child that isn't flexible is never wider than the column, down to its narrowest width: a `Text` wraps to the column, and a menu `Picker` is cut.

A view is compressible along a row when it can be narrower than its content on one line:

| View | Compressible along a row |
| --- | --- |
| `Text` | yes |
| `Picker`, menu style | yes, down to its chrome; one with too many options to size by keeps its width (see "Frame") |
| `HStack`, `VStack`, `ZStack`, `.padding`, `Section`, `GroupBox`, `.overlay` and `.background` (the base), `.contextMenu`, `.popover` | if a child is |
| `Grid` | if a cell is; its columns give up width toward their narrowest cells, never below them (see "Grid") |
| `.frame(width:)` | no |
| `.fixedSize()`, horizontally | no |
| `.fixedSize()`, vertically only | if its content is |
| `.frame(minWidth:maxWidth:)` | if its content is; a minimum width wins over its content's narrowest width, so the frame can compress to that minimum and its content then overflows it |
| `Button`, `Toggle`, `Menu`, `Picker` segmented or radio group | no |
| `ViewThatFits`, on a measured axis | no, since it is flexible there; across an axis it does not measure, if a child is |
| `Image`, `Spacer`, `Divider`, `ProgressView` circular | no |

The runtime works compressibility out as it does flexibility and sends it as the class `spar-compress-h`.
A view that is both flexible and compressible follows the flexible rules.
The layout fixtures `text-compresses-beside-a-spacer-and-a-box`, `stack-of-text-compresses-in-a-row`, `compression-stops-at-the-narrowest-width`, `fixed-frame-blocks-compression` and `context-menu-and-popover-content-in-a-row` cover the rule, and `Renderer/browser/rows.spec.ts` the cases that depend on the font.

## ScrollView

A `ScrollView` scrolls its content along its axes (vertical by default).
Its content is laid out like the root: a column with the default spacing, at the top leading corner.

- Along a scroll axis the view is flexible: it takes its share of leftover space like any flexible child.
  Across a scroll axis it is flexible if its content is.
- It is the one view that shrinks below its content, and only along its scroll axes.
  Its basis is its content's size, so where the parent is as large as its content (a sheet's column, a root with no height) it is as large as its content and nothing scrolls.
  Where the parent has a size, the view takes the space left after the siblings that do not shrink, and scrolls the rest.
  Every container between the view and the first frame that fixes that size gives way the same way: they are marked `spar-shrink-h` or `spar-shrink-v`, and their other children that are not compressible keep their size.
  Along a row, a scroll view and its containers share a deficit with their compressible siblings (see "Stacks").
- Across a scroll axis the content is laid out at the view's width (vertical) or height (horizontal); what is wider is clipped, not scrolled.
- Along a scroll axis the content is unbounded (see "Unbounded axes"): a `Spacer` or `.frame(maxHeight: .infinity)` in a vertical scroll view is as large as its minimum, not the view's size, and no view inside is flexible along that axis until a frame bounds it again.
- A scroll view on an unbounded axis, inside another scroll view's content, is as large as its content along it, so nothing scrolls on that axis.
- The region takes keyboard focus (`tabindex="0"`), because WebKit and Gecko do not focus a scroller on their own, and the arrow, page and space keys then scroll it.
- The box clips exactly at its place in the layout, on every side, as SwiftUI's does: it has no padding or margin, so scrolled content never shows over a `Divider` or a bar beside it.
  A control's focus ring would be cut at that edge, so every ring inside a scroll view is drawn inside the control's own box instead of outside it, except a link's, which keeps the outer ring and is cut only where the link is flush with the edge (`docs/theme.md`, "Focus").
  The scroll view's own ring, when it has the keyboard focus, is inside its box too.
  `scrollTo` with the top (or bottom) anchor puts a row flush with that edge.
  `Renderer/browser/scroll.spec.ts` checks that each scroll view's clip is its layout frame, that scrolled content draws nothing over the dividers around one, that a focused control at each edge shows its whole ring, and, with the `scroll-root` and `scroll-panes` fixtures, that a scroll view at the root or reaching the window's edge makes the page neither wider nor taller than the window.
- `ScrollViewReader` adds no element and does not affect layout.
  `ScrollViewProxy.scrollTo` moves only the nearest scrolling ancestor of its target, never the page (`docs/protocol.md`, "call").
- `.scrollPosition(id:anchor:)` on a `ScrollView` keeps a binding at the id of the view at the scroll view's anchor, and scrolls to a view when the app sets it (`docs/protocol.md`, "Scroll position").
  Every view inside the scroll view with an `.id`, or a `ForEach` id, of the binding's type is a target, outside any scroll view of its own, and no `scrollTargetLayout()` is needed.
  The anchor is the top, or the leading edge of a horizontal scroll view, unless a `UnitPoint` says otherwise; the target chosen is the one whose frame contains the line there, else the last before it, else `nil`.
  The page works it out and reports a change at most once per frame, and once after the scroll view first shows; `Renderer/test/scrollposition.test.ts` checks the rule, `Tests/SparRuntimeTests/ScrollPositionTests.swift` the runtime, and `Renderer/browser/examples.spec.ts` and `Renderer/browser/server-scroll.spec.ts` the page in a browser and on a server.
- A scroll offset is kept while the content changes, because the element stays.
  It is also kept while a navigation stack hides the screen the view is on (`display: none`): Chromium and WebKit restore the offset when the screen is shown again, which `Renderer/browser/scroll.spec.ts` checks.

## Image

- An image that is not `.resizable()` is its picture's pixel size in CSS pixels divided by its `scale`, and is not flexible.
  A frame smaller than it does not shrink it; the picture overflows the frame, as any content does, and the development diagnostics warn about that case.
- A resizable image is flexible on both axes and takes its share like any flexible child.
  It shrinks below its pixel size when its parent is smaller, and its height follows its width, in the picture's own proportions, until something fixes the height.
- A resizable image with neither of the next two stretches to its box, as in SwiftUI.
- `.scaledToFit()` draws the whole picture inside the box, letterboxed where the shapes differ.
  Unlike SwiftUI the box is not shrunk to the picture's shape, so a background fills the whole box; give the image a frame, or a ratio, to get a box of the right shape.
- `.scaledToFill()` covers the box with the picture and clips what overhangs inside the image's own box.
- `.aspectRatio(_:contentMode:)` with a ratio makes the box that shape: it takes the width it is offered, so it is flexible horizontally and not vertically, and its height is the width divided by the ratio.
  In a frame that fixes both sizes the box is still that shape, as wide as the frame, centered in it; a ratio taller than the frame is not shrunk to fit.
  The box is never wider than the width it is offered, so the content mode only decides how the picture fills the box.
  A ratio that is not a positive, finite number is reported and ignored.
- `.scaledToFit()`, `.scaledToFill()` and `.aspectRatio` change nothing about an image that is not resizable.
- An SVG whose size cannot be read has no box until it loads; give it a frame.

## Divider

- A `Divider` is a line `--spar-border-width` thick that spans the stack it's in: horizontal in a `VStack`, vertical in an `HStack`.
- It makes its stack flexible across its axis, the way a `Spacer` makes it flexible along it, so the line can reach the edges.

## GroupBox

- A `GroupBox` is a leading `VStack` of its label and then its content, so it lays out as that stack does, with the padding and border of its card around it.
- Its children are 12 px apart (`--spar-space-3`) rather than a stack's 8, and its padding is 16 px (`--spar-space-4`).
- It's as wide as its content; give cards side by side `.frame(maxWidth: .infinity)` to share a row.

## ZStack

- A `ZStack` puts every child in one cell, so it is as large as its largest child on each axis, and flexible along an axis if a child is.
  Later children paint above earlier ones, in document order.
- Each child sits in the cell by the stack's alignment (center by default).
  A child that is flexible along an axis takes the whole cell along it instead.
- A `Spacer` has no size in a `ZStack`, as outside any stack, and a `Divider` draws nothing: its thickness applies only in stacks, paddings and frames.

## Grid

A `Grid` lines up the cells of its `GridRow`s in columns.

- The column count is the greatest sum of cell spans over the rows: a cell spans one column, or the count given to `.gridCellColumns(_:)`.
  A row with fewer cells leaves the cells after them empty; the next row still starts at the first column.
- A view in a grid that is not in a row is a row of one cell across every column.
  A `Divider` there is a line across the grid, `--spar-border-width` thick.
- A column is `auto` (as wide as its widest cell) unless a cell in it that spans one column is horizontally flexible, then it is `1fr`: the leftover width, shared equally among the flexible columns, and never below the column's content width.
  Rows work the same way vertically.
  A flexible cell that spans several columns makes the last of them `1fr` unless one already is.
  A cell that spans several columns does not otherwise size them, except that the browser widens `auto` columns to fit it.
- The grid is horizontally flexible if a column is `1fr`, vertically likewise, so it fills its parent's space as any flexible view does.
- The runtime works the tracks out, as it works flexibility out, and sends them as the styles `grid-template-columns` and `grid-template-rows` on the grid, recomputed in the same pass as the flexibility classes: a row that gains or loses a cell is one changed style on the grid.
- Spacing is `--spar-space-2` (8 px) between columns and between rows, or the `horizontalSpacing` and `verticalSpacing` the app passes.
- A cell is placed in the space its column and row give it by the grid's `alignment`; a cell that is flexible fills the space on that axis instead.
  `columnAlignments:` replaces the horizontal alignment for the columns it lists, from the first; a column not listed uses the grid's.
  There is no `gridColumnAlignment` modifier.
  A cell that spans several columns belongs to none of them and uses the grid's alignment.
- Text in a `1fr` column wraps to the column's share, down to its longest word.
- A column never goes below its cells' longest words, the floor a row gives a compressible child.
  The runtime marks the cells with `spar-compress-h` as it marks a row's children, and the stylesheet reaches a `Text` in a marked cell, through a context menu or popover anchor, as it does in a row, so the `Text` breaks only between words.
  A `Text` in a cell whose frame fixes the width still breaks to that width, and a `Text` in a flexible column breaks to the space the column has.
- A `Text` with a line limit of one in a cell is cut with an ellipsis, and its column keeps room for that ellipsis at least.
  A cell is never wider than its column, so no cell is drawn over by its neighbour.
- When the columns cannot fit at those widths, the grid is wider than its container and overflows it; it does not squeeze its columns further or overlap its cells.
  Put the grid in a `ScrollView(.horizontal)` to scroll it; the grid itself does not scroll.
- `Form` does not use a `Grid`: each field builds its label and input inside one element, so a grid cannot line the labels of fields up.

## Overlay and background

- `.overlay { }` and `.background { }` wrap the modified view in an element that has the view's own box, and put the layer in a second element that is exactly that box: the layer is offered the view's size and never changes it.
  The wrapper is flexible where the modified view is.
  The layer is never flexible, so what is inside it cannot change the wrapper.
- Inside the layer, content is placed by the alignment as a frame places its content, centered by default, and content larger than the box overflows it equally on every side.
- A background is before the view in the document and paints below it, an overlay after it and above.
  The layer receives pointer events, so an overlay covers the view's own controls, as in SwiftUI.
- `.background(_ style:)` with a `BackgroundStyle` adds no element: it is a class on the first elements of the modified view, so `.background(.surface).padding()` backs the content tightly and `.padding().background(.surface)` backs the padding.

## Section

- A `Section` is a leading `VStack` of its header, its content and its footer, with the stack's default spacing between them, so it lays out and is flexible as that stack is.
  An absent header or footer adds nothing, not even a gap.
- A section that follows another section in the same container has `margin-block-start: var(--spar-space-4)` (16 px), on top of the container's gap.
  Between two sections in a stack that is 24 px with the default spacing.
  This is the one place a layout rule uses a margin; the layout fixture `section-adds-space-above-the-next-section` covers it.
  The sections must be adjacent elements: another view between them leaves each without the margin.

## List

- A list fills the width it is offered and is as tall as its rows, so it has no scroller of its own: in a split view's sidebar the column scrolls it, and elsewhere the page or a `ScrollView` does.
  It is `fixed` horizontally, so what its rows hold never changes how a stack counts it.
- A row is a line of its views, at least `--spar-list-row-height` (32 px) tall; it takes the layout of an `HStack`, so a `Spacer` in it pushes the views after it to the trailing edge.
- A list given `.listRowHeight(_:)` renders only the rows in view (a list of data with no sections), is the height of the space it is offered, and scrolls inside it as a `Table` does; every row is that height, and content taller than it is clipped.
  It is `fixed` along both axes, with size containment, so what it renders never changes its size.
- Inside a split view's sidebar, `.automatic` is the sidebar style (a CSS descendant selector, not the environment); anywhere else it is plain.

## Spacer

- In a stack, a `Spacer` is at least its minimum length along the stack's line: `minLength`, or 8 px (`--spar-space-2`) when it's `nil`.
  It has no size across the line.
- Leftover space makes it longer, as for any flexible child.
- Outside a stack, a `Spacer` has no size.

## Padding

- `.padding` adds space inside a wrapping element, on the chosen edges: the given length, or 16 px (`--spar-space-4`) when none is given.
- The padded view is as large as its content plus the padding, unless the content is flexible.
- A length that is negative, infinite or NaN is reported as a warning and ignored: the modifier adds no space.

## Frame

- `.frame(width:height:alignment:)` gives the view exactly the width, the height or both.
  An axis left `nil` is as large as the content.
- `.frame(minWidth:maxWidth:minHeight:maxHeight:alignment:)` limits the size:
  - with a maximum, the frame is flexible along that axis, up to the maximum (`.infinity` for no limit), and its parent's alignment places it;
  - with only a minimum, the frame is as large as its content but no smaller than the minimum.
- The frame places its content with `alignment`, centered by default.
- Content larger than the frame overflows it equally on both sides around the alignment point, and doesn't change the frame's size.
  It isn't clipped.
- A control whose ideal width is 200 px (`--spar-field-min-width`) is bounded by a frame that gives it a width or a finite maximum width: a `Slider`, a `TextField`, a `SecureField`, a `SearchField`, a `Picker` with too many options to size by, and the input of a `CurrencyField`, `PercentField`, `NumberField` or `DateField`.
  It is never wider than the frame, so a frame narrower than 200 px gives the control the frame's width and nothing spills into its neighbors.
  In a frame of 200 px or more it keeps its 200 px, and a control that is flexible fills the frame.
  A `Picker` or a forms field is not flexible, so a wider frame leaves it 200 px wide and its alignment places it.
  Only a frame that holds the control directly bounds it; the layout fixtures `slider-fills-a-narrower-or-wider-frame` and its siblings cover each control.
- A menu `Picker` with options to size by is as wide as its widest option when there is room, and is never wider than its column, with or without a flexible frame around it: its narrowest width is its chrome (padding, gap and chevron), and a title wider than the button is cut at the end with an ellipsis.
  Its accessible name keeps the full title, and its menu lists every title.
  The layout fixtures `menu-picker-fits-its-column` and `menu-picker-fills-a-narrower-flexible-frame` cover it.
  In a row it is compressible (see "Stacks"): when the row's children don't fit it gives up width, down to its chrome, 46 px with the default tokens.
  The layout fixtures `menu-picker-compresses-in-a-row` and `menu-picker-stops-at-its-chrome` cover it.
- A linear `ProgressView` has no minimum of its own: it is as narrow as its title, and a frame, a stack or a grid cell gives it the width it offers.
- Outside such a frame the other controls keep their 200 px as a minimum: a flexible one in a row or column narrower than that is no narrower than its content's narrowest width (see "Stacks").
- A size or minimum that is negative, infinite or NaN, a maximum that is negative or NaN, or a minimum above the maximum, is reported as a warning, and that axis is left unconstrained.

## Fixed size

- `.fixedSize()` makes the view its ideal size on both axes, whatever it is offered, and `.fixedSize(horizontal:vertical:)` on the axes that are `true`.
  Like a frame it is a wrapper element, `spar-fixed-size`, with `spar-fixed-h` and `spar-fixed-v` for the axes it fixes.
- Horizontally the wrapper is as wide as its content on one line (`width: max-content`), so a `Text` stays on its line and a menu `Picker` keeps its widest option.
  Vertically it is as tall as its content (`height: max-content`), so a `Text` keeps every line it wraps to at the width it is offered.
- On a fixed axis the wrapper blocks flexibility, so a `Spacer`, a `TextField` or a flexible frame inside is as large as its ideal size and the wrapper does not fill its parent.
  Horizontally it also blocks compression, so a row whose children don't fit does not take width from it, and a scroll view inside does not give way.
  An axis that is not fixed passes both through as without the modifier, so `.fixedSize(horizontal: false, vertical: true)` on a text lets it compress in a row.
- Its siblings absorb the difference.
  When the view does not fit, it overflows its parent, centered as any overflow is, and is not clipped.
- Unlike SwiftUI, a `Button` and the other controls beside a fixed view do not give up width: in SwiftUI `Text(long).fixedSize()` in a row beside a `Button` keeps its line and the button is narrowed, where in Spar the button keeps its width and the row overflows.
  A `Button` that compresses is not yet specified.
- The layout fixtures `fixed-size-keeps-a-row-at-its-ideal-width`, `fixed-size-keeps-a-column-at-its-ideal-height`, `fixed-size-vertical-leaves-the-row-flexible`, `fixed-size-horizontal-leaves-the-column-flexible` and `fixed-size-blocks-a-text-field-from-a-narrower-frame` cover the rules that don't depend on the font, and `Renderer/browser/fixedsize.spec.ts` the text and picker cases.

## SizeReader

A `SizeReader` is flexible along both axes, and its size never depends on its content: it is exactly the space it's offered, as if it were empty, and content larger than that overflows it.
The CSS gives it size containment, so the browser sizes it without looking at its content, even where an ancestor is sized by its content.
It lays out its content like the root: a column with the default spacing, at the top leading corner.
Its content is built from its content-box size, which the renderer reports; see "Sizes" in `docs/protocol.md`.

## ViewThatFits

A `ViewThatFits` shows the first of its children that fits the space it is offered, so a row can change its layout as its width shrinks, also inside a vertical `ScrollView`.
`ViewThatFits(in: axes)` measures the axes it is given, both by default.

- On each axis it measures, it is flexible: it takes all the space it is offered, since that is what it measures.
  Along the others it is as large as the child shown.
  The runtime cannot know which child is shown, since the page chooses, so along an axis it does not measure it is flexible if any child is.
- The space offered on an axis is the container's own size there.
  Where nothing gives it room on an axis (a vertical `ScrollView`'s height, or a parent that is as large as its content), it has no bound, and every child fits that axis.
  A container squeezed to no size on an axis is the same case.
- A child's ideal size is its max-content size: as wide as it wants, a `Text` on one line, and as tall as it is at that width.
  A child that wraps text therefore asks for the width of the unwrapped text; give it a line limit, or a frame, to ask for less.
  A flexible child, such as a `Spacer` or a flexible frame, asks only for its content.
- A child fits when its ideal size is at most the space offered on every axis measured (within 1/32 px).
  The first that fits is shown, and the last when none does, so the last child is the one to make narrowest.
- The child shown is placed at the container's top leading corner, as the root places its content, and a child that is flexible fills the container along that axis.
  The other children are `hidden`: they take no space, are not read by assistive technology and do not take the focus.
  They stay mounted, so their state is kept; see `Lifecycle` below.
- The page chooses, with no message to the app, and chooses again whenever the container's size changes or a child's content does, before the next paint, so the choice is never a frame late and, over a server, costs no round trip (`docs/protocol.md`, "The view that fits").
  Choosing never shortens the page, even for the moment it measures, so a scroll view around the container keeps its offset, and the child shown keeps the focus.
- The container is a flex column; a row can hold it as a flexible child like any other.
  A `ViewThatFits` inside a candidate of another is measured at its ideal width, where it shows its first child that fits there.

Lifecycle: every child is mounted as long as the container is, so `onAppear`, `onDisappear` and `.task` of a child that is not shown run when the container appears and disappears, not when the child is shown or hidden.
This differs from SwiftUI, where only the chosen child is in the tree.
A presentation modifier in a child, such as `.confirmationDialog` or `.sheet`, is mounted once per child, so one state change presents it once for each child that has it.
Put a presentation on the `ViewThatFits` itself, or outside it, rather than in its children.

`Tests/SparRuntimeTests/ViewThatFitsTests.swift` covers what the runtime sends, `Renderer/test/fits.test.ts` the choice, and `Renderer/browser/fits.spec.ts` the choice in Chromium and WebKit, on the frames of the `fits` and `fits-longer-city` visual fixtures.

## Content with several views

The root, a padding and a frame each lay out content made of several views in a column with the default spacing, like a `VStack`.
The root and a padding align that column to the leading edge, and a frame uses its own alignment.

## Root

The renderer's container, `spar-root`, is as large as the page makes it.
It places its content at the top leading corner; flexible content fills it.
To center content, give it `.frame(maxWidth: .infinity, maxHeight: .infinity)`.

## Text

An unlimited `Text` is as wide as its line where there is room.
It wraps where a container offers it less: a flexible child of a stack, a frame, a column narrower than its line, or a row whose children don't fit, where it is compressible down to its longest word (see "Stacks").

A word too long for the width a `Text` is offered is broken where it no longer fits, as in SwiftUI (`overflow-wrap: anywhere`), so an unbroken token wraps inside its column rather than widening the view.
The break also lowers the `Text`'s narrowest width, so a column or a frame can give it less than its longest word.
Under a row (`HStack`) a compressible child keeps its narrowest width, its longest word, as "Stacks" says: the word is broken only when it is wider than the box it is in, and the row overflows rather than squeezing a `Text` to a few characters.
A flexible child, and a view with a fixed width, are not compressible, so a `Text` in a column of its own width or in a flexible column breaks to the space it has.
A `Text` that keeps its line is unaffected: `.fixedSize()` and a limit of 1 do not wrap.

A `Text` keeps the newlines and spaces of its string, as in SwiftUI: `\n` ends a line, and a run of spaces (an indent, a column of an ASCII table) stays a run (`white-space: pre-wrap`).
The runtime marks a `Text` whose string has a newline, a tab, two spaces in a row, or a space at either end with `spar-text-pre`; any other `Text` collapses white space as before, so its lines, and the ellipsis of a limit of two or more, are unchanged (under `pre-wrap` the space before a cut would stay in front of the ellipsis).
It still wraps at spaces where a container offers it less, and a space at a wrap hangs past the line's end, so it does not shift a centered or trailing line.
A space that ends a line of its own, before a `\n` or at the end of the string, takes part in the alignment of that line.
A `Text` kept to its line by `.fixedSize()` is as wide as its longest line and as tall as its lines.

A `Text` of several runs (`Text("a") + Text("b").bold()`, or an `AttributedString`) lays out as one: its runs are inline elements inside its span, so they wrap as one paragraph, a line breaks between runs or inside one, a long word in a run breaks under the rules above, and a line limit cuts the whole `Text`.
Its narrowest width is its longest word across all its runs, wherever one run ends and the next begins.

`.lineLimit(_:)` changes this for the `Text` it reaches, which is every `Text` below the view it is applied to (the nearest limit wins, and `lineLimit(nil)` lifts one):

- A limited `Text` compresses along a row down to zero rather than to its longest word.
  It is as wide as its content when there is room.
  When the row's children overflow, it gives up width with the other compressible children, sharing the deficit in proportion to their widths.
  A `Text` is never flexible: it does not take leftover space.
- In a column, a limited `Text` is never wider than the column.
  It wraps to the width the column is offered and ends in an ellipsis at its limit; a limit of 1 keeps one line and cuts it at a character.
- A limit of 1 on a `Text` with newlines shows its first line, as in SwiftUI (`white-space: pre`, with the box held to one line height, which clips the rest).
  The ellipsis marks a first line too wide for the box; it does not mark the lines cut after a `\n`, which SwiftUI ends with one and CSS cannot.
  Such a `Text` is as wide as its longest line, not its first.
  The hover title still holds the whole string, so the cut lines can be read.
- A limited `Text` is cut to the width its parent has, and a limit of 1 does not wrap, so its whole line counts as its narrowest width when a stack's size is worked out from its content.
  A stack that holds one and is sized by its content, even inside a flexible frame, is as wide as the line and nothing is cut.
  Give the stack its width from outside, as a flexible child of its parent (a column's child, or a row child with `.frame(maxWidth: .infinity)` as in the fixture), or put the `Text` directly in the frame or flexible stack that has it.
- `.multilineTextAlignment(_:)` aligns the lines of a `Text` that wraps.
  A `Text` is as wide as its longest line, so it only shows when text wraps to more than one line.

### Known limit: the ellipsis of a trailing or centered `Text` in Chromium

In Chromium (Chrome and the Windows WebView2 host), a `Text` with a line limit of 2 or more and trailing or centered alignment can draw its ellipsis about one ellipsis width past the right edge of the lines above.
This happens when the cut line had room for the ellipsis.
Chromium aligns the cut line without the ellipsis, then draws the ellipsis after it.
WebKit and Firefox are exact.
No CSS can correct it for every text.

## Not yet specified

Truncation from the head or the middle, stack priorities (`.layoutPriority`), and a `Button` that compresses by cutting its label.

## Tests

The cases in `Tests/LayoutFixtures/` are frames rendered by the Swift runtime, with every layout element's rectangle worked out by hand from these rules.
`LayoutFixtureTests` keeps the frames and the rectangles in step with the runtime, and `Renderer/browser/layout.spec.ts` applies each frame in Chromium and WebKit and compares the geometry.
After an intended change, regenerate the files with `SPAR_REGENERATE_FIXTURES=1 swift test --filter LayoutFixtureTests` and review the diff.
