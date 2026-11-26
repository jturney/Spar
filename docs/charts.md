# Charts

`SparCharts` is a plugin module (`docs/plugins.md`): line, area and bar charts with axes, tooltips, a legend and a table of their data.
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
- `.foregroundStyle(by:)` splits the marks into series: each has a color, a dash for its line, and an entry in the legend.
  Several series' bars stand side by side; stacked bars aren't built yet.
- `Chart { ... }` takes marks directly, with `for` loops and `if`s; `Chart(data) { element in ... }` makes marks for each element.
- `.chartTitle(_:)` labels the chart for assistive technology and captions its table.
- `.chartValueFormat(_:)` writes values as `.number`, `.percent` (of a fraction) or `.currency(code)`, in the user's locale, as the Forms fields do.
- A chart fills the space it's offered, so size it with a frame.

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

The page draws it as SVG, and redraws it whenever its size changes or a font finishes loading, so resizing never waits on Swift:

- The y axis has ticks at round values, steps of 1, 2 or 5 times a power of 10; bars and areas always include zero, so their size means what it shows.
- Categories have equal bands; numbers and dates are placed by value, with date ticks at the starts of days, months or years in the user's time zone.
- X labels that would overlap are thinned out, and the left margin fits the widest y label.
- Moving the pointer over the plot shows the nearest x position's value in every series.
  When the plot has the focus, the arrow keys, Home and End step through the x positions and show the same, which is also announced; Escape hides it.

The geometry and formatting are in `Renderer/src/charts/`, tested on their own in `Renderer/test/charts.test.ts`; the element is `Renderer/src/plugins/charts.ts`.

## Color and access

- The palette is `--spar-color-chart-1` to `--spar-color-chart-6`: the Okabe-Ito colors, chosen to stay distinguishable under the common kinds of color blindness, without yellow, which fails against white.
  In the light theme, orange, sky blue and purple are darkened, keeping their hue, so every color is at least 3:1 against the background, the minimum for graphics; the theme test checks each one in both themes.
- Each series' line also has its own dash, so series don't rely on color alone.
- The chart is a `figure` labelled by its title.
  The SVG is hidden from assistive technology, which reads a table of the data instead: one row per x position and one column per series, captioned with the title and formatted as the axes are.
  The table is visually hidden until "Show data" shows it.

## Screenshots

`Renderer/browser/charts.spec.ts` draws a gallery of a grouped bar, a line and an area chart in Chromium and WebKit, light and dark, with baselines in `browser/__screenshots__/<platform>/`, as `docs/theme.md` describes.
