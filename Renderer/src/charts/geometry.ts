/**
 * The Charts plugin's geometry, apart from the DOM so it can be tested exactly: what a chart
 * holds, its scales and ticks, and the shapes of its marks.
 */

/** A chart as Swift sends it, in the element's `spec` property. */
export interface ChartSpec {
  title?: string;
  /**
   * How values are formatted: `number`, `percent` (of a fraction), or `currency` with a code and,
   * optionally, how many fraction digits to show instead of the currency's own.
   */
  format?: { style: "number" | "percent" | "currency"; currency?: string; fractionDigits?: number };
  /** `hidden` drops an axis's labels, and the x axis's baseline or the y axis's gridlines. */
  x: { label: string; kind: "category" | "number" | "date"; hidden?: boolean };
  y: { label: string; hidden?: boolean };
  /** `false` hides the legend of the series. */
  legend?: boolean;
  /** Several series' bars in a category stack, unless they're `grouped` side by side. */
  bars?: "stacked" | "grouped";
  /** `horizontal` bars run along the x axis, with the categories down the y axis. */
  orientation?: "vertical" | "horizontal";
  /** The series' names, in order; one unnamed series when the marks aren't split. */
  series: string[];
  /** The headings of the table's columns that come first, in this order. */
  tableColumns?: string[];
  marks: ChartMark[];
}

export interface ChartMark {
  type: "line" | "area" | "bar" | "rule";
  /** The index of the mark's series; a rule, which measures nothing, has none. */
  series?: number;
  /** A category's name, a number as text, or a date in milliseconds since 1970. */
  x: string | number;
  /** The value, as exact decimal text: money never becomes a binary float until it's drawn. A rule has none. */
  y?: string;
  /** A range's start, as exact decimal text: an area with one is a band from `y0` to `y`. */
  y0?: string;
  /** What the value is, when it isn't the chart's `y.label`. */
  label?: string;
  /** What a range's start is. */
  label0?: string;
  /** A rule's label, drawn at its top. */
  text?: string;
}

/** Whether a mark is a rule: a line across the plot at an x, marking an event there. */
export function isRule(mark: ChartMark): boolean {
  return mark.type === "rule";
}

/** Whether a mark is a range: a band's span at its x, from `y0` to `y`. */
export function isRange(mark: ChartMark): boolean {
  return mark.y0 !== undefined;
}

/** The chart's x positions, in order: its categories, or its numbers or dates sorted. */
export function xValues(spec: ChartSpec): (string | number)[] {
  const seen = new Map<string, string | number>();
  for (const mark of spec.marks) {
    seen.set(String(mark.x), mark.x);
  }
  const values = [...seen.values()];
  if (spec.x.kind !== "category") {
    values.sort((a, b) => Number(a) - Number(b));
  }
  return values;
}

/**
 * Ticks at round values covering `low` to `high`: steps of 1, 2 or 5 times a power of 10,
 * about `count` of them.
 */
export function niceTicks(low: number, high: number, count = 5): number[] {
  if (!Number.isFinite(low) || !Number.isFinite(high)) {
    return [0];
  }
  if (low === high) {
    if (low === 0) {
      return [0, 1];
    }
    [low, high] = low > 0 ? [0, low] : [low, 0];
  }
  const step = niceStep((high - low) / Math.max(1, count));
  const first = Math.floor(low / step + 1e-9) * step;
  const last = Math.ceil(high / step - 1e-9) * step;
  const ticks: number[] = [];
  for (let value = first; value <= last + step / 2; value += step) {
    // Round away the float error that accumulates, at the step's precision.
    ticks.push(Number(value.toPrecision(12)));
  }
  return ticks;
}

/** The round step, 1, 2 or 5 times a power of 10, nearest above `rough`. */
export function niceStep(rough: number): number {
  if (!(rough > 0)) {
    return 1;
  }
  const power = 10 ** Math.floor(Math.log10(rough));
  const fraction = rough / power;
  const nice = fraction <= 1 ? 1 : fraction <= 2 ? 2 : fraction <= 5 ? 5 : 10;
  return nice * power;
}

/** The values a chart's value axis must reach: each mark's, both ends of a range, and each bar's end as it's stacked. */
export function extentValues(spec: ChartSpec): number[] {
  const spans = barSpans(spec);
  return spec.marks
    .filter((mark) => !isRule(mark))
    .flatMap((mark) => spans.get(mark) ?? (mark.y0 === undefined ? [Number(mark.y)] : [Number(mark.y0), Number(mark.y)]))
    .filter(Number.isFinite);
}

/**
 * Whether the value axis must include zero: bars and areas measure from it, so their size means
 * what it shows. Lines and ranges show where values are, not how big they are.
 */
export function includesZero(spec: ChartSpec): boolean {
  return spec.marks.some((mark) => (mark.type === "bar" || mark.type === "area") && !isRange(mark));
}

/** The y axis's ticks: bars and areas always include zero, so their size means what it shows. */
export function yTicks(spec: ChartSpec): number[] {
  const values = extentValues(spec);
  if (values.length === 0) {
    return [0, 1];
  }
  let low = Math.min(...values);
  let high = Math.max(...values);
  if (includesZero(spec)) {
    low = Math.min(low, 0);
    high = Math.max(high, 0);
  }
  return niceTicks(low, high);
}

/** A linear map from a domain to a range of pixels. */
export function linear(domain: [number, number], range: [number, number]): (value: number) => number {
  const [d0, d1] = domain;
  const [r0, r1] = range;
  const span = d1 - d0 || 1;
  return (value) => r0 + ((value - d0) / span) * (r1 - r0);
}

/** Where the plot is in the chart, in pixels. */
export interface Plot {
  left: number;
  top: number;
  width: number;
  height: number;
}

/** The x positions of a chart's values: each category's band, or each number's or date's point. */
export interface XScale {
  /** The center of a value. */
  center(value: string | number): number;
  /** The width of a category's band, for bars; for numbers and dates, a share of the plot. */
  band: number;
}

export function xScale(spec: ChartSpec, plot: Plot): XScale {
  const values = xValues(spec);
  if (spec.x.kind === "category" || spec.marks.some((mark) => mark.type === "bar")) {
    const band = plot.width / Math.max(1, values.length);
    const index = new Map(values.map((value, position) => [String(value), position]));
    return { band, center: (value) => plot.left + band * ((index.get(String(value)) ?? 0) + 0.5) };
  }
  const numbers = values.map(Number);
  const low = Math.min(...numbers);
  const high = Math.max(...numbers);
  const map = linear([low, high === low ? low + 1 : high], [plot.left, plot.left + plot.width]);
  return { band: plot.width / Math.max(1, values.length), center: (value) => map(Number(value)) };
}

/** A series' points, in x order, with their pixel positions. */
export function seriesPoints(
  spec: ChartSpec,
  series: number,
  type: ChartMark["type"],
  x: XScale,
  y: (value: number) => number,
): { x: number; y: number; mark: ChartMark }[] {
  const order = new Map(xValues(spec).map((value, index) => [String(value), index]));
  return spec.marks
    .filter((mark) => mark.series === series && mark.type === type)
    .sort((a, b) => (order.get(String(a.x)) ?? 0) - (order.get(String(b.x)) ?? 0))
    .map((mark) => ({ x: x.center(mark.x), y: y(Number(mark.y)), mark }));
}

/** An SVG path through points, in order. */
export function linePath(points: readonly { x: number; y: number }[]): string {
  return points.map((point, index) => `${index === 0 ? "M" : "L"}${round(point.x)},${round(point.y)}`).join("");
}

/** An SVG path filling a band: along its ends, then back along its starts. */
export function bandPath(points: readonly { x: number; y: number; y0: number }[]): string {
  if (points.length === 0) {
    return "";
  }
  const back = [...points].reverse().map((point) => `L${round(point.x)},${round(point.y0)}`);
  return `${linePath(points)}${back.join("")}Z`;
}

/** An SVG path filling from a line down (or up) to the baseline. */
export function areaPath(points: readonly { x: number; y: number }[], baseline: number): string {
  if (points.length === 0) {
    return "";
  }
  const first = points[0]!;
  const last = points[points.length - 1]!;
  return `${linePath(points)}L${round(last.x)},${round(baseline)}L${round(first.x)},${round(baseline)}Z`;
}

/**
 * Each bar's start and end along the value axis. Within a category, bars stack in series order,
 * the positive ones up from zero and the negative ones down, unless the chart's bars are grouped,
 * when each runs from zero.
 */
export function barSpans(spec: ChartSpec): Map<ChartMark, [number, number]> {
  const spans = new Map<ChartMark, [number, number]>();
  const grouped = spec.bars === "grouped";
  const above = new Map<string, number>();
  const below = new Map<string, number>();
  const bars = spec.marks.filter((mark) => mark.type === "bar").sort((a, b) => (a.series ?? 0) - (b.series ?? 0));
  for (const bar of bars) {
    const value = Number(bar.y);
    if (!Number.isFinite(value)) {
      continue;
    }
    if (grouped) {
      spans.set(bar, [0, value]);
      continue;
    }
    const totals = value < 0 ? below : above;
    const start = totals.get(String(bar.x)) ?? 0;
    totals.set(String(bar.x), start + value);
    spans.set(bar, [start, start + value]);
  }
  return spans;
}

/** A bar's rectangle: in its slot of the category's band, from the baseline. */
export function barRect(
  center: number,
  band: number,
  series: number,
  seriesCount: number,
  value: number,
  baseline: number,
): { x: number; y: number; width: number; height: number } {
  const inner = band * 0.8;
  const width = inner / Math.max(1, seriesCount);
  const x = center - inner / 2 + width * series;
  return {
    x: round(x + width * 0.05),
    y: round(Math.min(value, baseline)),
    width: round(width * 0.9),
    height: round(Math.abs(baseline - value)),
  };
}

/** The x value nearest a pixel position. */
export function nearestX(spec: ChartSpec, x: XScale, pixel: number): string | number | undefined {
  let best: string | number | undefined;
  let distance = Infinity;
  for (const value of xValues(spec)) {
    const gap = Math.abs(x.center(value) - pixel);
    if (gap < distance) {
      distance = gap;
      best = value;
    }
  }
  return best;
}

/** The dash pattern that tells a line's series apart without its color. */
export function dash(series: number): string {
  return ["", "6 3", "2 3", "8 3 2 3", "1 3", "10 4"][series % 6] ?? "";
}

/** A column of the chart's table: one measure of one series, one end of a range, or the rules' labels. */
export interface TableColumn {
  /** The column's series; none for the rules' labels. */
  series: number | undefined;
  /** The column's heading: the series' name, the measure's label, or both. */
  heading: string;
  /** Which marks fill it. */
  key: string;
  /** Which of a mark's values it shows: a range's start, the value (a range's end), or a rule's label. */
  value: "y0" | "y" | "text";
}

function columnKey(spec: ChartSpec, mark: ChartMark): string {
  return isRule(mark) ? JSON.stringify(["rule", mark.label ?? ""]) : JSON.stringify([mark.series, mark.label0 ?? null, mark.label ?? spec.y.label]);
}

/**
 * The table's columns, in the order their marks first appear: one for each series and measure,
 * and two for a range, its start and its end. A series' one column is headed with its name, and
 * an unnamed series' columns with their measures' labels. The rules' labels come last, in a
 * column for each of the rules' value labels. Columns the spec's `tableColumns` names, by
 * heading, come first in its order, and a heading several columns share takes them all.
 */
export function tableColumns(spec: ChartSpec): TableColumn[] {
  const found: { series: number | undefined; key: string; labels: [string, TableColumn["value"]][] }[] = [];
  for (const mark of spec.marks) {
    const key = columnKey(spec, mark);
    if (found.some((each) => each.key === key)) {
      continue;
    }
    const label = mark.label ?? spec.y.label;
    const labels: [string, TableColumn["value"]][] = isRule(mark) ? [[label, "text"]] : isRange(mark) ? [[mark.label0 ?? "", "y0"], [label, "y"]] : [[label, "y"]];
    found.push({ series: mark.series, key, labels });
  }
  const counts = new Map<number | undefined, number>();
  for (const each of found) {
    counts.set(each.series, (counts.get(each.series) ?? 0) + each.labels.length);
  }
  const columns: TableColumn[] = found.flatMap((each) =>
    each.labels.map(([label, value]) => {
      const name = each.series === undefined ? "" : (spec.series[each.series] ?? "");
      const heading = name === "" ? label : counts.get(each.series) === 1 ? name : `${name}, ${label}`;
      return { series: each.series, heading, key: each.key, value };
    }),
  );
  // Each series' columns together, in the series' order, then the rules'.
  columns.sort((a, b) => (a.series ?? Infinity) - (b.series ?? Infinity));
  // The columns the spec names come first, in its order; the rest follow as they were.
  const named = [...new Set(spec.tableColumns ?? [])].flatMap((name) => columns.filter((column) => column.heading === name));
  const taken = new Set(named);
  return [...named, ...columns.filter((column) => !taken.has(column))];
}

/** The headings `spec.tableColumns` names that no column of the table has. */
export function unmatchedTableColumns(spec: ChartSpec): string[] {
  const headings = new Set(tableColumns(spec).map((column) => column.heading));
  return [...new Set(spec.tableColumns ?? [])].filter((name) => !headings.has(name));
}

/** The data as a table: one row per x value, a value for each of `tableColumns`, empty where none. */
export function tableRows(spec: ChartSpec): { x: string | number; values: (string | null)[] }[] {
  const columns = tableColumns(spec);
  return xValues(spec).map((value) => ({
    x: value,
    values: columns.map((column) => {
      const marks = spec.marks.filter((each) => String(each.x) === String(value) && columnKey(spec, each) === column.key);
      if (column.value === "text") {
        // Several rules at one x read as one, in order.
        return marks.length === 0 ? null : marks.map((mark) => mark.text ?? "").join("; ");
      }
      const mark = marks[0];
      return (column.value === "y0" ? mark?.y0 : mark?.y) ?? null;
    }),
  }));
}

function round(value: number): number {
  return Math.round(value * 100) / 100;
}
