/**
 * The Charts plugin's geometry, apart from the DOM so it can be tested exactly: what a chart
 * holds, its scales and ticks, and the shapes of its marks.
 */

/** How values are written: `scientific` forces a mantissa and a power of ten. */
export interface ValueFormat {
  style: "number" | "percent" | "currency" | "scientific";
  currency?: string;
  fractionDigits?: number;
}

/** A chart as Swift sends it, in the element's `spec` property. */
export interface ChartSpec {
  title?: string;
  /**
   * How values are formatted: `number`, `percent` (of a fraction), `scientific`, or `currency` with
   * a code and, optionally, how many fraction digits to show instead of the currency's own.
   */
  format?: ValueFormat;
  /** How a numeric x axis's values are written, when the app sets it; without it they are written plainly. */
  xFormat?: ValueFormat;
  /**
   * `hidden` drops an axis's labels, and the x axis's baseline or the y axis's gridlines. `titled`
   * draws the axis's `label` as its title. `domain` fixes the axis's ends: a numeric or date x
   * axis in numbers or milliseconds, the y axis in values; `scale` is the y axis's: `log` or `linear`.
   */
  x: { label: string; kind: "category" | "number" | "date"; hidden?: boolean; titled?: boolean; domain?: [number, number] };
  y: { label: string; hidden?: boolean; titled?: boolean; domain?: [number, number]; scale?: "linear" | "log" };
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
  /** A line's point marker, which it has only when asked. */
  symbol?: "circle" | "square";
  /** A line's or rule's dash pattern: lengths of dashes and gaps, in pixels. */
  dash?: number[];
  /** A line's or rule's width, in pixels. */
  width?: number;
  /** A rule's color: the name of a text style, such as `secondary`. */
  style?: string;
}

/** Whether a mark is a rule: a line across the plot at an x, marking an event there. */
export function isRule(mark: ChartMark): boolean {
  return mark.type === "rule";
}

/** Whether a mark is a range: a band's span at its x, from `y0` to `y`. */
export function isRange(mark: ChartMark): boolean {
  return mark.y0 !== undefined;
}

/** Whether the y axis is logarithmic. */
export function isLog(spec: ChartSpec): boolean {
  return spec.y.scale === "log";
}

/** A numeric or date x axis's fixed ends, if the chart has them. */
export function xDomain(spec: ChartSpec): [number, number] | undefined {
  const domain = spec.x.domain;
  if (spec.x.kind === "category" || domain === undefined || !Number.isFinite(domain[0]) || !Number.isFinite(domain[1])) {
    return undefined;
  }
  return domain[0] <= domain[1] ? [domain[0], domain[1]] : [domain[1], domain[0]];
}

/** The marks inside the x domain, if it has one: the others are neither read nor listed, and rules outside it are dropped. */
export function visibleMarks(spec: ChartSpec): ChartMark[] {
  const domain = xDomain(spec);
  return domain === undefined ? spec.marks : spec.marks.filter((mark) => Number(mark.x) >= domain[0] && Number(mark.x) <= domain[1]);
}

/** The lowest and highest of some numbers, without spreading them into a call. */
export function extent(values: readonly number[]): [number, number] {
  let low = Infinity;
  let high = -Infinity;
  for (const value of values) {
    if (value < low) low = value;
    if (value > high) high = value;
  }
  return [low, high];
}

/** The chart's x positions, in order: its categories, or its numbers or dates sorted. */
export function xValues(spec: ChartSpec): (string | number)[] {
  const seen = new Map<string, string | number>();
  for (const mark of visibleMarks(spec)) {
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
  const first = Math.floor(low / step + 1e-9);
  const last = Math.ceil(high / step - 1e-9);
  const ticks: number[] = [];
  // Whole multiples of the step, so the tick at zero is exactly zero, not a residue of adding.
  for (let multiple = first; multiple <= last; multiple += 1) {
    // Round away the float error of the product, at the step's precision.
    ticks.push(multiple === 0 ? 0 : Number((multiple * step).toPrecision(12)));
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

/** Whether the marks sit in bands, as a category axis's and a bar chart's do, rather than at their values. */
export function isBanded(spec: ChartSpec): boolean {
  return spec.x.kind === "category" || spec.marks.some((mark) => mark.type === "bar");
}

/**
 * The values a chart's value axis must reach: each mark's, both ends of a range, and each bar's
 * end as it's stacked. Marks outside the x domain don't count, and a line or area that crosses
 * its edge counts where it meets it.
 */
export function extentValues(spec: ChartSpec): number[] {
  const spans = barSpans(spec);
  const domain = xDomain(spec);
  const inside = new Set(visibleMarks(spec));
  const values = spec.marks
    .filter((mark) => !isRule(mark) && inside.has(mark))
    .flatMap((mark) => spans.get(mark) ?? (mark.y0 === undefined ? [Number(mark.y)] : [Number(mark.y0), Number(mark.y)]));
  if (domain !== undefined && !isBanded(spec)) {
    for (const type of ["line", "area"] as const) {
      spec.series.forEach((_, series) => {
        for (const point of seriesData(spec, series, type)) {
          if (point.edge === true) {
            values.push(point.y);
            if (point.y0 !== undefined) values.push(point.y0);
          }
        }
      });
    }
  }
  return values.filter(Number.isFinite);
}

/**
 * Whether the value axis must include zero: bars and areas measure from it, so their size means
 * what it shows. Lines and ranges show where values are, not how big they are. A logarithmic
 * axis has no zero.
 */
export function includesZero(spec: ChartSpec): boolean {
  return !isLog(spec) && spec.marks.some((mark) => (mark.type === "bar" || mark.type === "area") && !isRange(mark));
}

/** The y axis's ticks and the domain they label. */
export interface YAxis {
  ticks: number[];
  domain: [number, number];
}

/** The y axis's fixed ends, if it has them and they make sense for its scale. */
export function yDomain(spec: ChartSpec): [number, number] | undefined {
  const domain = spec.y.domain;
  if (domain === undefined || !Number.isFinite(domain[0]) || !Number.isFinite(domain[1])) {
    return undefined;
  }
  const [low, high] = domain[0] <= domain[1] ? domain : [domain[1], domain[0]];
  return isLog(spec) && low <= 0 ? undefined : [low, high];
}

/**
 * The ticks of a logarithmic axis from `low` to `high` (both above zero): at each power of 10,
 * and at 2 and 5 times it when the decades are tall enough for their labels, `height` pixels
 * across the whole domain with `gap` pixels the least between two labels. A domain that isn't
 * fixed is rounded out to whole decades; when the decades are too short even for those labels,
 * every few are labelled.
 */
export function logAxis(low: number, high: number, height = 0, gap = 0, fixed = false): YAxis {
  const first = Math.floor(Math.log10(low) + 1e-12);
  let last = Math.ceil(Math.log10(high) - 1e-12);
  if (last <= first) {
    last = first + 1;
  }
  const domain: [number, number] = fixed ? (low === high ? [low, low * 10] : [low, high]) : [Number(`1e${first}`), Number(`1e${last}`)];
  const room = height / Math.max(1e-9, Math.log10(domain[1] / domain[0]));
  // The nearest two labels of 1, 2 and 5 are log10(2), a third of a decade, apart.
  const mantissas = room * Math.log10(2) >= gap ? [1, 2, 5] : [1];
  const every = mantissas.length === 1 && room > 0 ? Math.max(1, Math.ceil(gap / room)) : 1;
  const ticks: number[] = [];
  for (let power = first; power <= last; power += every) {
    for (const mantissa of mantissas) {
      const value = Number(`${mantissa}e${power}`);
      if (value >= domain[0] * (1 - 1e-9) && value <= domain[1] * (1 + 1e-9)) {
        ticks.push(value);
      }
    }
  }
  return { ticks, domain };
}

/**
 * The y axis: ticks at round values for a linear scale, where bars and areas always include
 * zero, so their size means what it shows; at powers of 10, and 2 and 5 times them where there's
 * room, for a logarithmic one, which never includes zero. `height` and `gap` size the log axis's
 * labels. A fixed domain sets the axis's ends.
 */
export function yAxis(spec: ChartSpec, height = 0, gap = 0): YAxis {
  const values = extentValues(spec);
  const fixed = yDomain(spec);
  if (isLog(spec)) {
    const [low, high] = fixed ?? extent(values.filter((value) => value > 0));
    return Number.isFinite(low) ? logAxis(low, high, height, gap, fixed !== undefined) : logAxis(1, 10, height, gap);
  }
  if (fixed !== undefined) {
    return { ticks: niceTicks(fixed[0], fixed[1]).filter((tick) => tick >= fixed[0] && tick <= fixed[1]), domain: fixed };
  }
  if (values.length === 0) {
    return { ticks: [0, 1], domain: [0, 1] };
  }
  let [low, high] = extent(values);
  if (includesZero(spec)) {
    low = Math.min(low, 0);
    high = Math.max(high, 0);
  }
  const ticks = niceTicks(low, high);
  return { ticks, domain: [ticks[0] ?? 0, ticks[ticks.length - 1] ?? 1] };
}

/** The y axis's ticks. */
export function yTicks(spec: ChartSpec): number[] {
  return yAxis(spec).ticks;
}

/** The values a chart's value axis spans without labels to round to: its data, or its fixed ends. */
export function dataDomain(spec: ChartSpec): [number, number] {
  const fixed = yDomain(spec);
  if (fixed !== undefined) {
    return fixed;
  }
  const values = extentValues(spec);
  if (isLog(spec)) {
    const [low, high] = extent(values.filter((value) => value > 0));
    if (!Number.isFinite(low)) return [1, 10];
    return low === high ? [low / 10, high * 10] : [low, high];
  }
  if (includesZero(spec)) {
    values.push(0);
  }
  const [low, high] = extent(values);
  // A flat line sits in the middle.
  return low === high ? [low - 1, high + 1] : [low, high];
}

/** A linear map from a domain to a range of pixels. */
export function linear(domain: [number, number], range: [number, number]): (value: number) => number {
  const [d0, d1] = domain;
  const [r0, r1] = range;
  const span = d1 - d0 || 1;
  return (value) => r0 + ((value - d0) / span) * (r1 - r0);
}

/** A map from a domain to a range of pixels, along a logarithmic scale when `log`: a value at or below zero has no place, so it maps to NaN. */
export function valueScale(domain: [number, number], range: [number, number], log: boolean): (value: number) => number {
  if (!log) {
    return linear(domain, range);
  }
  const [d0, d1] = [Math.log10(domain[0]), Math.log10(domain[1])];
  const [r0, r1] = range;
  const span = d1 - d0 || 1;
  return (value) => (value > 0 ? r0 + ((Math.log10(value) - d0) / span) * (r1 - r0) : NaN);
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
  if (isBanded(spec)) {
    const band = plot.width / Math.max(1, values.length);
    const index = new Map(values.map((value, position) => [String(value), position]));
    return { band, center: (value) => plot.left + band * ((index.get(String(value)) ?? 0) + 0.5) };
  }
  const [low, high] = xDomain(spec) ?? extent(values.map(Number));
  const map = linear([low, high === low ? low + 1 : high], [plot.left, plot.left + plot.width]);
  return { band: plot.width / Math.max(1, values.length), center: (value) => map(Number(value)) };
}

/** A series' mark in numbers: where it is along x (a category's index, else its value), and its values. */
export interface DataPoint {
  x: number;
  y: number;
  y0?: number;
  mark: ChartMark;
  /** Set where the point is only the place a line meets the edge of the x domain. */
  edge?: true;
}

/**
 * A series' points of one kind, in x order. Inside a fixed x domain a line or area runs on to the
 * domain's edge, where the segment that leaves it meets it, and the points outside are left out;
 * a logarithmic axis interpolates in its logarithms, and no segment runs to a value at or below zero.
 */
export function seriesData(spec: ChartSpec, series: number, type: ChartMark["type"]): DataPoint[] {
  const numeric = spec.x.kind !== "category";
  const order = numeric ? undefined : new Map(xValues(spec).map((value, index) => [String(value), index]));
  const points: DataPoint[] = spec.marks
    .filter((mark) => mark.series === series && mark.type === type)
    .map((mark) => ({
      x: order === undefined ? Number(mark.x) : (order.get(String(mark.x)) ?? 0),
      y: Number(mark.y),
      ...(mark.y0 === undefined ? {} : { y0: Number(mark.y0) }),
      mark,
    }))
    .sort((a, b) => a.x - b.x);
  const domain = xDomain(spec);
  if (domain === undefined) {
    return points;
  }
  if (isBanded(spec)) {
    return points.filter((point) => point.x >= domain[0] && point.x <= domain[1]);
  }
  const log = isLog(spec);
  const clipped: DataPoint[] = [];
  const meet = (from: DataPoint, to: DataPoint, at: number): DataPoint | undefined => {
    const t = (at - from.x) / (to.x - from.x);
    const between = (a: number, b: number): number | undefined => {
      if (!(Number.isFinite(a) && Number.isFinite(b))) return undefined;
      if (!log) return a + t * (b - a);
      return a > 0 && b > 0 ? 10 ** (Math.log10(a) + t * (Math.log10(b) - Math.log10(a))) : undefined;
    };
    const y = between(from.y, to.y);
    const y0 = from.y0 === undefined || to.y0 === undefined ? undefined : between(from.y0, to.y0);
    if (y === undefined || (from.y0 !== undefined && y0 === undefined)) {
      return undefined;
    }
    return { x: at, y, ...(y0 === undefined ? {} : { y0 }), mark: { ...from.mark, x: at, y: String(y), ...(y0 === undefined ? {} : { y0: String(y0) }) }, edge: true };
  };
  points.forEach((point, index) => {
    const before = points[index - 1];
    if (before !== undefined && before.x < point.x) {
      for (const at of domain) {
        if (before.x < at && point.x > at) {
          const edge = meet(before, point, at);
          if (edge !== undefined) clipped.push(edge);
        }
      }
    }
    if (point.x >= domain[0] && point.x <= domain[1]) {
      clipped.push(point);
    }
  });
  return clipped;
}

/** A point of a series, in pixels; `y` is NaN where the value has no place on the scale. */
export interface SeriesPoint {
  x: number;
  y: number;
  y0?: number;
  mark: ChartMark;
  edge?: true;
}

/** A series' points, in x order, with their pixel positions. */
export function seriesPoints(
  spec: ChartSpec,
  series: number,
  type: ChartMark["type"],
  x: XScale,
  y: (value: number) => number,
): SeriesPoint[] {
  return seriesData(spec, series, type).map((point) => ({
    x: x.center(point.mark.x),
    y: y(point.y),
    ...(point.y0 === undefined ? {} : { y0: y(point.y0) }),
    mark: point.mark,
    ...(point.edge === true ? { edge: true as const } : {}),
  }));
}

/**
 * Thins a line's points to what its pixels can show. A run of points with no gap that has more
 * points than the plot has pixels across is drawn from each pixel column's first, lowest, highest
 * and last points, in x order; a run with fewer is left alone. `left` is the plot's left edge and
 * `width` its width, in device-independent pixels; a range's start counts as a second value.
 */
export function decimate<T extends { x: number; y: number; y0?: number }>(points: readonly T[], left: number, width: number): T[] {
  const out: T[] = [];
  let start = 0;
  const flush = (end: number): void => {
    if (end - start <= width) {
      for (let index = start; index < end; index += 1) out.push(points[index]!);
      return;
    }
    let column = NaN;
    let kept: number[] = [];
    const emit = (): void => {
      for (const index of [...new Set(kept)].sort((a, b) => a - b)) out.push(points[index]!);
      kept = [];
    };
    let [lowest, highest, lowest0, highest0, first] = [0, 0, 0, 0, 0];
    for (let index = start; index < end; index += 1) {
      const point = points[index]!;
      const here = Math.floor(point.x - left);
      if (here !== column) {
        if (index > start) {
          kept.push(first, lowest, highest, lowest0, highest0, index - 1);
          emit();
        }
        column = here;
        [lowest, highest, lowest0, highest0, first] = [index, index, index, index, index];
        continue;
      }
      if (point.y < points[lowest]!.y) lowest = index;
      if (point.y > points[highest]!.y) highest = index;
      if (point.y0 !== undefined) {
        if (point.y0 < (points[lowest0]!.y0 ?? Infinity)) lowest0 = index;
        if (point.y0 > (points[highest0]!.y0 ?? -Infinity)) highest0 = index;
      }
    }
    kept.push(first, lowest, highest, lowest0, highest0, end - 1);
    emit();
  };
  for (let index = 0; index < points.length; index += 1) {
    if (!Number.isFinite(points[index]!.y) || (points[index]!.y0 !== undefined && !Number.isFinite(points[index]!.y0))) {
      flush(index);
      out.push(points[index]!);
      start = index + 1;
    }
  }
  flush(points.length);
  return out;
}

/** The runs of points that have a place on the scale, between the gaps where one has none. */
function runsOf<T extends { x: number; y: number; y0?: number }>(points: readonly T[]): T[][] {
  const runs: T[][] = [];
  let run: T[] = [];
  for (const point of points) {
    if (Number.isFinite(point.y) && Number.isFinite(point.x) && (point.y0 === undefined || Number.isFinite(point.y0))) {
      run.push(point);
    } else if (run.length > 0) {
      runs.push(run);
      run = [];
    }
  }
  if (run.length > 0) {
    runs.push(run);
  }
  return runs;
}

/** An SVG path through points, in order, lifting the pen at a point with no place on the scale. */
export function linePath(points: readonly { x: number; y: number }[]): string {
  return runsOf(points)
    .map((run) => run.map((point, index) => `${index === 0 ? "M" : "L"}${round(point.x)},${round(point.y)}`).join(""))
    .join("");
}

/** An SVG path filling a band: along its ends, then back along its starts; a gap splits it. */
export function bandPath(points: readonly { x: number; y: number; y0: number }[]): string {
  return runsOf(points)
    .map((run) => `${linePath(run)}${[...run].reverse().map((point) => `L${round(point.x)},${round(point.y0)}`).join("")}Z`)
    .join("");
}

/** An SVG path filling from a line down (or up) to the baseline; a gap splits it. */
export function areaPath(points: readonly { x: number; y: number }[], baseline: number): string {
  return runsOf(points)
    .map((run) => {
      const first = run[0]!;
      const last = run[run.length - 1]!;
      return `${linePath(run)}L${round(last.x)},${round(baseline)}L${round(first.x)},${round(baseline)}Z`;
    })
    .join("");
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

/** The x value nearest a pixel position, among `values` (the chart's x values, which it works out if not given). */
export function nearestX(spec: ChartSpec, x: XScale, pixel: number, values: readonly (string | number)[] = xValues(spec)): string | number | undefined {
  let best: string | number | undefined;
  let distance = Infinity;
  for (const value of values) {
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
  const keys = new Set<string>();
  for (const mark of visibleMarks(spec)) {
    const key = columnKey(spec, mark);
    if (keys.has(key)) {
      continue;
    }
    keys.add(key);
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

/** A row of the table: an x value and a value for each of its columns, `null` where there is none. */
export interface TableRow {
  x: string | number;
  values: (string | null)[];
}

/** The data as a table: one row per x value, a value for each of `tableColumns`, empty where none. */
export function tableRows(spec: ChartSpec): TableRow[] {
  const columns = tableColumns(spec);
  // The marks at each x, by column, found once rather than once for each row and column.
  const marksAt = new Map<string, Map<string, ChartMark[]>>();
  for (const mark of visibleMarks(spec)) {
    const at = String(mark.x);
    let byColumn = marksAt.get(at);
    if (byColumn === undefined) {
      byColumn = new Map();
      marksAt.set(at, byColumn);
    }
    const key = columnKey(spec, mark);
    const list = byColumn.get(key);
    if (list === undefined) {
      byColumn.set(key, [mark]);
    } else {
      list.push(mark);
    }
  }
  return xValues(spec).map((value) => ({
    x: value,
    values: columns.map((column) => {
      const marks = marksAt.get(String(value))?.get(column.key) ?? [];
      if (column.value === "text") {
        // Several rules at one x read as one, in order.
        return marks.length === 0 ? null : marks.map((mark) => mark.text ?? "").join("; ");
      }
      const mark = marks[0];
      return (column.value === "y0" ? mark?.y0 : mark?.y) ?? null;
    }),
  }));
}

/** The most rows the table shows; a chart with more shows a sample of them. */
export const TABLE_ROW_LIMIT = 500;

/**
 * The rows of a table that has more than `limit`: an evenly spaced sample that always keeps the
 * first and last rows and the rows with each value column's lowest and highest value. At or
 * below `limit` rows there is no sample, and this is `undefined`. The indices are in order.
 */
export function sampleRows(rows: readonly TableRow[], columns: readonly TableColumn[], limit = TABLE_ROW_LIMIT): number[] | undefined {
  const count = rows.length;
  if (count <= limit) {
    return undefined;
  }
  const kept = new Set<number>([0, count - 1]);
  columns.forEach((column, position) => {
    if (column.value === "text") {
      return;
    }
    let [lowest, highest] = [-1, -1];
    rows.forEach((row, index) => {
      const value = Number(row.values[position]);
      if (row.values[position] === null || row.values[position] === undefined || !Number.isFinite(value)) {
        return;
      }
      if (lowest < 0 || value < Number(rows[lowest]!.values[position])) lowest = index;
      if (highest < 0 || value > Number(rows[highest]!.values[position])) highest = index;
    });
    if (lowest >= 0) kept.add(lowest);
    if (highest >= 0) kept.add(highest);
  });
  // As many evenly spaced rows as fit beside those, so the table has at most `limit` rows.
  let picks = limit;
  let chosen = kept;
  for (; picks >= 2; picks -= 1) {
    chosen = new Set(kept);
    for (let pick = 0; pick < picks; pick += 1) {
      chosen.add(Math.round((pick * (count - 1)) / (picks - 1)));
    }
    if (chosen.size <= limit) {
      break;
    }
  }
  return [...chosen].sort((a, b) => a - b);
}

function round(value: number): number {
  return Math.round(value * 100) / 100;
}

/** A rule as the label layout sees it: where its line is and how long its label is. */
export interface RuleLabel {
  center: number;
  /** The label's width; unused when the rule has none. */
  length: number;
  /** Whether the rule has a label to place. */
  labelled: boolean;
  /** Whether its line keeps other labels out of the rows it runs through. */
  blocks: boolean;
}

/** Where a rule's label goes: a row, and before or after its line. `row` is -1 for none. */
export interface LabelPlacement {
  row: number;
  after: boolean;
  start: number;
  end: number;
}

/**
 * Places the rules' labels above the plot, each beside its rule, after it or before it, and
 * inside `[0, width]`. A rule's line runs down from its label's row, so a label goes in the first
 * row where it overlaps no other label, no line from a row above runs through it, and its own
 * line runs through no label below; on the side with room, else the other side. Only a labelled
 * rule's line that `blocks` counts, so rules with no label, and dim ones, never keep another label
 * out of a row. A label with no clear row takes a new one, if there are fewer than `maxRows`;
 * with none to spare it gets no place (row -1), and its rule is a line over the plot alone.
 */
export function layOutRuleLabels(rules: readonly RuleLabel[], space: number, width: number, maxRows: number): { placements: LabelPlacement[]; rows: number } {
  const placements: LabelPlacement[] = rules.map(() => ({ row: -1, after: true, start: 0, end: 0 }));
  const spans = (rule: RuleLabel, after: boolean): [number, number] =>
    after ? [rule.center + space, rule.center + space + rule.length] : [rule.center - space - rule.length, rule.center - space];
  const inside = (rule: RuleLabel, after: boolean): boolean => (after ? spans(rule, after)[1] <= width : spans(rule, after)[0] >= 0);
  const placed: number[] = [];
  const fits = (index: number, row: number, [start, end]: [number, number]): boolean =>
    placed.every((other) => {
      const [here, there] = [rules[index]!, rules[other]!];
      const at = placements[other]!;
      if (at.row === row) {
        return end + space * 2 <= at.start || start >= at.end + space * 2;
      }
      // The upper label's line runs down through the lower label's row, so it must miss the lower label.
      const clear = (center: number, from: number, to: number) => center < from - space || center > to + space;
      return at.row < row ? !there.blocks || clear(there.center, start, end) : !here.blocks || clear(here.center, at.start, at.end);
    });
  let rows = 0;
  const order = rules.map((_, index) => index).filter((index) => rules[index]!.labelled).sort((a, b) => rules[a]!.center - rules[b]!.center);
  for (const index of order) {
    const rule = rules[index]!;
    // After the rule where the chart has room, else before it.
    const sides = rule.center + space + rule.length <= width ? [true, false] : [false, true];
    let choice: { row: number; after: boolean } | undefined;
    for (let row = 0; row <= rows && row < maxRows && choice === undefined; row += 1) {
      const after = sides.find((side) => inside(rule, side) && fits(index, row, spans(rule, side)));
      if (after !== undefined) {
        choice = { row, after };
      }
    }
    // Too crowded for any row to keep clear: a new row, on a side with room, if the plot can spare one.
    const room = sides.find((side) => inside(rule, side));
    if (choice === undefined && rows < maxRows && room !== undefined) {
      choice = { row: rows, after: room };
    }
    if (choice === undefined) {
      continue;
    }
    const [start, end] = spans(rule, choice.after);
    placements[index] = { row: choice.row, after: choice.after, start, end };
    rows = Math.max(rows, choice.row + 1);
    placed.push(index);
  }
  return { placements, rows };
}
