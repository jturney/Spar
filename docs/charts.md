# Charts

`SparCharts` is a plugin module (`docs/plugins.md`): line, area, band and bar charts, with rules marking events, with axes, tooltips, a legend and a table of their data.
An app imports `SparCharts` and lists `ChartsPlugin` in `App.plugins`.
The Ledger example has a bar chart of each month's money in and out, and a line chart of the balance.

## A chart

```swift
Chart(months) { month in
    BarMark(x: .value("Month", month.name), y: .value("Spent", month.spent))
        .foregroundStyle(by: .value("Kind", month.kind))
}
.chartTitle("Spending by month")
.chartValueFormat(.currency("USD"))
.frame(height: 240)
```

The API is a subset of Swift Charts'.

- `LineMark`, `AreaMark` and `BarMark` each take `x:` and `y:` as `.value(label, value)`; the labels name the axes and the table's columns.
- `x` is a `String` (categories, in the order they first appear), a number, or a `Date` (time).
  `y` is an `Int`, a `Double` or a `Decimal`, sent to the page as exact decimal text, so an amount is never rounded through a binary float on its way to a label.
- `AreaMark(x:yStart:yEnd:)` is a range: a series' ranges fill a band between their starts and their ends, under every line, bar and other area, with no edge line of its own.
  The y axis covers both ends without reaching to zero, since a band shows where values are rather than how big they are; a plain area still reaches to zero.
  A band and a line in the same series share its color and its entry in the legend, so a median drawn over the band between two percentiles reads as one series:

  ```swift
  Chart(years) { year in
      AreaMark(
          x: .value("Year", year.number),
          yStart: .value("10th percentile", year.low),
          yEnd: .value("90th percentile", year.high))
      LineMark(x: .value("Year", year.number), y: .value("Median", year.median))
  }
  ```
- `RuleMark(x:)` draws a line across the plot at an x value, a category, a number or a date, marking an event there, and `.annotation(position: .top) { Text("Office moved") }` labels it; the label is text alone, since it's drawn in the chart.
  Rules are drawn over the other marks in the axis color, each with its label above the plot beside it, after the rule or before it where the chart ends first.
  Each label takes the first row where it overlaps no other label and no other rule's line runs through it, since a line runs down from its own label; crowded events step down in rows, which come out of the chart's height.
  Only the line of a labelled rule blocks a row: a rule with no text, and one styled `.foregroundStyle(.secondary)`, labelled or not, never keeps another label out of a row, though a dim rule's own label still takes a place.
  The rows never take more than half the chart's height: a label with no free row inside that limit, or wider than the chart, is not drawn on the plot, its rule's line still is, and the table still lists it.
  A label is always drawn inside the chart, before its rule or after it, and the chart's drawing is clipped to its own box.
  The x axis reaches every rule, rules don't change the y axis, and they're in no series and no legend:

  ```swift
  Chart {
      for year in years {
          LineMark(x: .value("Year", year.number), y: .value("Balance", year.balance))
      }
      RuleMark(x: .value("Event", 2042))
          .annotation(position: .top) { Text("Office moved") }
  }
  ```
- A `LineMark` draws no point markers, as in Swift Charts, unless `.symbol(.circle)` or `.symbol(.square)` asks.
  A line with more points than its plot has pixels across is drawn from fewer (see Drawing), and only those get markers.
- `.lineStyle(StrokeStyle(lineWidth:dash:))` on a `LineMark` or a `RuleMark` sets its width in points and its dash pattern, the lengths of dashes and gaps.
  The style of a series' first point that has one is the line's.
  `StrokeStyle` is in `SparCharts`, with SwiftUI's `lineWidth` and `dash` only, since charts are the only thing that strokes with it so far.
- `.foregroundStyle(.secondary)` on a `RuleMark` draws it dimmer than a default rule, in the divider color, so a chart with many rules can tell them apart.
  `.primary`, `.positive`, `.negative`, `.accent` and `.destructive` draw it in that text style's color from the theme's tokens, in place of the axis color.
- `.foregroundStyle(by:)` splits the marks into series: each has a color, a dash for its line, and an entry in the legend.
  Several series' bars in a category stack, as in Swift Charts: in the series' order, the positive ones up from zero and the negative ones down, and the y axis covers the stacks.
  `.position(by:)` stands them side by side instead.
- `BarMark(x: .value("Spent", amount), y: .value("Kind", kind))`, with the value as `x` and a category as `y`, draws the bars sideways, with the categories down the left in the order they first appear; a chart of these alone is drawn that way, and a chart that mixes them with other marks stands upright.
  The pointer and the arrow keys read it by row.
- `Chart { ... }` takes marks directly, with `for` loops and `if`s; `Chart(data) { element in ... }` makes marks for each element.
- `.chartTitle(_:)` labels the chart for assistive technology and captions its table.
- `.chartValueFormat(_:)` writes values as `.number`, `.percent` (of a fraction) or `.currency(code)`, in the user's locale, as the Forms fields do.
  `.currency(code, fractionDigits:)` shows that many fraction digits instead of the currency's own: `.currency("USD", fractionDigits: 0)` writes `$1,187,649`.
  The count applies to the table, the tooltips and the live region, and the value axis alike, and rounds only what is shown; the data stays exact.
  On the axis it is also the most digits a tick shows, so a count of 0 never puts a fraction on a tick, and a currency left to its own digits writes exactly what it always did.
  A count below 0 or above 10 is reported as a warning in the console, once, and ignored.
- Under `.number`, a value that isn't zero and is below 0.001 in magnitude, or is at least 1,000,000, is written in scientific notation, as `2×10⁻⁵`, with the mantissa in the locale and up to six significant digits, in ticks, tooltips and the table.
  The ticks of one axis share a style: if any needs scientific notation, all of that axis's ticks use it, so a 1e-5 axis never reads `0, 0, 0`.
  A log y axis under `.number` is the exception: each tick is written on its own, plainly if it can be (`0.1`, `0.002`, `1`, `1,000`), as a bare power of ten if it needs scientific notation and is one (`10⁻⁴`, `10⁷`), and otherwise with its mantissa (`2×10⁻⁵`).
  An explicit scientific style writes `1×10⁰` on every axis.
  `.percent` and `.currency` never switch, and `ChartValueFormat.scientific` writes every value this way.
- `.chartValueFormat(_:axis:)` sets one axis's format, with SwiftUI's `Axis`: `.vertical` is the y axis, which is what `.chartValueFormat(_:)` has always set, and `.horizontal` a numeric x axis's.
  Without a format of its own a numeric x axis writes its numbers plainly, as before, so a year still reads `2026`; with one, its ticks, tooltips and table write them as the format does.
  A category or date x axis ignores it.
- `.chartYScale(type: .log)` spaces the y axis by logarithms, for values over several powers of 10.
  Its ticks are at each power of 10, and at 2 and 5 times it when the decades are tall enough for the labels; when even the powers are too close, every few are labelled.
  The axis is rounded out to whole decades, and zero is not forced into it, not even for bars and areas.
  A value at or below zero has no place on it: a line or area breaks there, leaving a gap, and a bar is not drawn; nothing is clamped.
  Bars grow from the bottom of the axis, and a stacked bar's later segments start where the one below ends.
  Rules are vertical lines at x values, so a log y axis leaves them as they are, and they don't change the y axis.
  `.chartYScale(type: .linear)` is the default.
- `.chartXScale(domain:)` fixes a numeric or date x axis's ends, a `ClosedRange` of numbers or dates, whatever the data.
  Lines and areas are clipped at the plot's edges, and a line runs on to the edge where the segment that leaves the domain meets it rather than stopping at the last point inside; the markers of points outside are not drawn, rules outside are dropped and don't widen the axis, and the table, the tooltips and the arrow keys list only the x positions inside.
  The y axis fits what is inside, including where a line meets an edge.
  A category x axis has no domain and ignores it.
- `.chartYScale(domain:)`, and `.chartYScale(domain:type:)` for both, fixes the y axis's ends the same way: its ticks are the round values inside, and marks past them are cut at the plot's edge.
  A log axis ignores a domain that reaches zero.
- `.chartXAxisLabel(_:)` and `.chartYAxisLabel(_:)` title the axes: the x title is under the x labels, centered on the plot, and the y title beside the y labels, turned to read upward.
  They take their size from the caption text tokens and take their room from the plot.
  The label also replaces the value label that names the axis's column in the table and the tooltips, so `.chartTableColumns(_:)` names the column by it; marks whose own label differs keep it.
  A hidden axis draws no title.
- In a chart of horizontal bars, where the marks' `x` is the value, the x modifiers above address the value axis (under the plot) and the y ones the categories (down the left), as in Swift Charts, whichever axis the page draws where.
  `.chartYScale(type:)` has no effect there, since the y axis is categories.
- `.chartTableColumns(_:)` puts the named columns first in the table, in the order given, naming each by the heading the table shows: a series with one column is headed by the series' name, or by the value's label when it has no name; a series with several by "Series, label", with a range's start and end two of them; the rules' column last, by their label.
  Columns not named keep their order after the named ones, a name that several columns share takes all of them in their order, and a name that matches no column is ignored, with a console warning, once.
  The tooltips and the live region read the columns in the same order as the table.
  A median over a band between two percentiles, ordered low to high:

  ```swift
  .chartTableColumns(["10th percentile", "Median", "90th percentile"])
  ```
- A chart fills the space it's offered, so size it with a frame.
- `.chartXAxis(.hidden)` drops the x axis's labels and baseline, `.chartYAxis(.hidden)` the y axis's labels and gridlines, and `.chartLegend(.hidden)` the legend; `.visible` and `.automatic` show them.

## Sparklines

A chart with both axes hidden is a sparkline, small enough for a row:

```swift
Chart(days) { day in
    LineMark(x: .value("Day", day.date), y: .value("Balance", day.balance))
}
.chartXAxis(.hidden)
.chartYAxis(.hidden)
.chartTitle("Balance this quarter")
.frame(width: 90, height: 24)
```

- It draws only its marks, with points on its lines only where they ask, and keeps only enough margin that a line at its edge isn't cut off.
- Its y axis spans its data, and zero for bars and plain areas, rather than rounding out to labels it doesn't show, so its marks use its height.
- It has no "Show data" button, which wouldn't fit, but assistive technology reads its table as any chart's, and its values show under the pointer and with the arrow keys.
- Give it a title: it's the chart's accessible name, and its table's caption.

A proportion bar is one horizontal bar split into series, with its axes hidden and its legend shown:

```swift
Chart(budget) { part in
    BarMark(x: .value("Amount", part.amount), y: .value("Budget", "This month"))
        .foregroundStyle(by: .value("Part", part.name))
}
.chartXAxis(.hidden)
.chartYAxis(.hidden)
.chartTitle("This month's budget")
```

It's as tall as its legend and its bar, whatever height it's offered: the bar is `--spar-chart-proportion-thickness` thick, and a legend that wraps makes the chart taller, so proportion bars side by side or stacked match.

## Drawing

Swift sends the chart as one value, a JSON `spec` property on a `charts/chart` element:

```json
{
  "title": "Spending",
  "format": { "style": "currency", "currency": "USD" },
  "x": { "label": "Month", "kind": "category" },
  "y": { "label": "Spent" },
  "series": ["Food", "Rent"],
  "marks": [{ "type": "bar", "series": 0, "x": "Jan", "y": "120.1" }]
}
```

`x` is a category's name, a number, or a date in milliseconds since 1970; `series` is an index into `series`, whose one name is empty when the marks aren't split.
`format` is `{ "style": "number" }`, `{ "style": "percent" }`, or `{ "style": "currency", "currency": "USD" }`, which may add `"fractionDigits": 0` to show that many digits; a spec without it, as older apps sent, keeps the currency's own.
The renderer ignores a `fractionDigits` that isn't a whole number from 0 to 10, with a console warning, as Swift's `.chartValueFormat` does before it sends one.
`"tableColumns": ["10th percentile", "Median"]` names the table's first columns, by heading, as `.chartTableColumns` does; a spec without it has the columns in the order their marks appear, and the renderer ignores a name that matches no heading, with a console warning.
`"hidden": true` in `x` or `y` hides that axis, and `"legend": false` the legend.
A mark whose value has a label other than the y axis's carries it as `"label"`, and a range carries its start as `"y0"`, with its label as `"label0"`: `{ "type": "area", "series": 0, "x": 2030, "y": "180", "y0": "120", "label0": "Low" }`.
A rule is `{ "type": "rule", "x": 2042, "label": "Event", "text": "Office moved" }`, with no series and no value: `label` names its x value and heads its table column, and `text` is its annotation.
`"format": { "style": "scientific" }` writes every value in scientific notation, and `"xFormat"`, a format of the same shape, is a numeric x axis's; without it the x axis writes plain numbers.
`x` and `y` may also carry `"titled": true`, which draws their `label` as the axis's title, and `"domain": [low, high]`, which fixes the axis's ends, in numbers, or in milliseconds for a date x axis; `y` may carry `"scale": "log"`.
A line mark may carry `"symbol": "circle"` or `"square"`, and a line or rule mark `"dash": [4, 3]` and `"width": 1`, in pixels; a rule may carry `"style": "secondary"`, the name of a text style, drawn in that style's token color (`secondary` draws in the divider color, dimmer than a default rule).
`"bars": "grouped"` stands a category's bars side by side rather than stacking them, and `"orientation": "horizontal"` draws the bars sideways, with `x` still the categories and `y` the values.

The page draws it as SVG, and redraws it whenever its size changes or a font finishes loading, so resizing never waits on Swift:

- The y axis has ticks at round values, steps of 1, 2 or 5 times a power of 10; bars and areas always include zero, so their size means what it shows, and ranges cover both their ends.
- Categories have equal bands; numbers and dates are placed by value, with date ticks at the starts of days, months or years in the user's time zone.
- A line, area or band with more points than the plot has device-independent pixels across is drawn from each pixel column's first, lowest, highest and last points, in x order, so it has at most four vertices a column however many points there are, and draws the same peaks and troughs as the full line; it is worked out again whenever the plot is resized.
  Points at the same x keep the order they were given in, so a series that goes up and back down at one x draws its vertical segments, and a thinned column keeps the points in that order too.
  A gap (a value at or below zero on a log axis) splits the line into runs, each thinned on its own.
  Only the drawing is thinned: the pointer, the arrow keys, the tooltip and the table read the real points.
- X labels that would overlap are thinned out, and the left margin fits the widest y label.
  On a number or date axis the first and last labels are centered on their ticks, so the plot leaves room for half of each past its ends and no label is cut off at the chart's edge.
- Moving the pointer over the plot shows the nearest x position's values in every series, as the table's columns read them: both ends of a range, by their labels.
  When the plot has the focus, the arrow keys, Home and End step through the x positions and show the same, which is also announced; Escape hides it.

The geometry and formatting are in `Renderer/src/charts/`, tested on their own in `Renderer/test/charts.test.ts`; the element is `Renderer/src/plugins/charts.ts`.

## Color and access

- The palette is `--spar-color-chart-1` to `--spar-color-chart-6`: the Okabe-Ito colors, chosen to stay distinguishable under the common kinds of color blindness, without yellow, which fails against white.
  In the light theme, orange, sky blue and purple are darkened, keeping their hue, so every color is at least 3:1 against the background, the minimum for graphics; the theme test checks each one in both themes.
- Each series' line also has its own dash, so series don't rely on color alone.
- The chart is a `figure` labelled by its title.
  The SVG is hidden from assistive technology, which reads a table of the data instead: one row per x position and one column per series, or, for a series with several measures, one for each measure and two for a range, its start and its end, headed "Series, label"; the rules' labels come last, in a column headed by the rules' value label, several rules at one x joined by semicolons; captioned with the title and formatted as the axes are.
  The table is visually hidden until "Show data" shows it.
  A table of more than 500 rows shows a sample of them instead, so a series of thousands of points doesn't put thousands of rows in the page: an evenly spaced sample that always keeps the first and last rows and the rows with each value column's lowest and highest value, at most 500 rows in all, and the caption says how many, as "Showing 500 of 4,000 values", with the numbers in the user's locale.
  A table of 500 rows or fewer is whole.
- "Show data" swaps the plot for the table inside the chart's own box; it doesn't add to it.
  The chart keeps the height its frame, or the space it's offered, gives it, so the views after it never move or get drawn over.
  The table takes the plot's place, under the legend and above the button, and scrolls inside that space when it has more rows than fit; with no fixed height the space is simply whatever the chart is offered, as for the plot, so there is no separate bound to learn.
  The table spans the chart's width: the first, category column takes its content's width and the value columns share the rest.
  Numbers align to the end of their cells and so do their headers; a text column, such as the rules' labels, and its header align to the start, as the category column does.
  The button stays below it, reads "Hide data" while the table shows, and keeps the keyboard focus it had, with `aria-expanded` and `aria-controls` pointing at the table.
  Its header row stays at the top of the scrolling box, on the page's background, with its divider; the caption scrolls away above it, since the region's name already says what the table is.
  The scrolling table is a focusable region named "<title> data", so the keyboard can scroll it; "Hide data" brings the plot back and removes the region from the tab order.
  The layout rules in `docs/layout.md` are unchanged: the chart is a flexible view, and its box is the same in both states.

## Screenshots

`Renderer/browser/charts.spec.ts` draws a gallery of a grouped bar, a line and an area chart, then stacked bars, horizontal bars and a proportion bar, then a band under a line and a line with rules marking events, in Chromium and WebKit, light and dark, and a second sheet of a log-scale spectrum with titled axes and dim and dashed rules, a thousands-of-points series in a fixed x window, and a 1e-5 axis with point markers, with baselines in `browser/__screenshots__/<platform>/`, as `docs/theme.md` describes.
