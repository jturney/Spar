/**
 * The Charts plugin's renderer: `charts/chart`, a line, area, band or bar chart, with rules marking events, drawn as SVG from the
 * spec Swift sends.
 *
 * The chart redraws itself when its size changes, so resizing never waits on Swift. Moving the
 * pointer over the plot, or the arrow keys when it has the focus, shows every series' value at
 * the nearest x; the keyboard's reading is also announced. The SVG is hidden from assistive
 * technology, which reads the data from a table instead, and "Show data" shows the table to
 * anyone. `docs/charts.md` describes the chart.
 */
import { dateTicks, tickFormatter, valueFormatter, warnOnce, xFormatter, xTickFormatter } from "../charts/format.ts";
import {
  areaPath,
  bandPath,
  barRect,
  barSpans,
  type ChartMark,
  type ChartSpec,
  dash,
  dataDomain,
  decimate,
  extent,
  isBanded,
  isLog,
  isRange,
  isRule,
  layOutRuleLabels,
  linePath,
  nearestX,
  niceTicks,
  type Plot,
  sampleRows,
  seriesPoints,
  tableColumns,
  type TableRow,
  tableRows,
  unmatchedTableColumns,
  valueScale,
  visibleMarks,
  xDomain,
  xScale,
  type XScale,
  xValues,
  yAxis,
  yDomain,
} from "../charts/geometry.ts";
import { localeOf } from "../locale.ts";
import { SparElement } from "../plugin.ts";

const SVG = "http://www.w3.org/2000/svg";
const EMPTY: ChartSpec = { x: { label: "", kind: "category" }, y: { label: "" }, series: [], marks: [] };
let nextID = 1;

function svg<K extends keyof SVGElementTagNameMap>(
  document: Document,
  name: K,
  attributes: Record<string, string | number>,
): SVGElementTagNameMap[K] {
  const element = document.createElementNS(SVG, name);
  for (const [key, value] of Object.entries(attributes)) {
    element.setAttribute(key, String(value));
  }
  return element;
}

/** What the plot shows, kept from the last drawing for the pointer and the keyboard. */
interface Drawn {
  plot: Plot;
  /** The categories' or x values' positions: across the plot, or down it for horizontal bars. */
  x: XScale;
  /** The values' positions: up the plot, or across it for horizontal bars. */
  y: (value: number) => number;
  horizontal: boolean;
}

class Chart extends SparElement {
  private parsed: ChartSpec = EMPTY;
  private specText = "";
  private readonly legend: HTMLUListElement;
  private readonly plotElement: HTMLDivElement;
  private readonly svgElement: SVGSVGElement;
  private readonly tooltip: HTMLDivElement;
  private readonly live: HTMLDivElement;
  private readonly toggle: HTMLButtonElement;
  private readonly table: HTMLTableElement;
  /** Holds the table, hidden on screen until "Show data": a table can't be narrower than its content. */
  private readonly tableHolder: HTMLDivElement;
  private drawn: Drawn | undefined;
  /** The x positions and every row of the data, worked out once for the pointer and the keyboard, which read them as they move. */
  private xs: (string | number)[] = [];
  private rows: TableRow[] = [];
  /** The x position the keyboard is reading, by index. */
  private reading = -1;
  private frameRequested = false;
  /** The id of the clip a fixed y domain cuts the marks with. */
  private readonly clipID: string;
  private resizeObserver: ResizeObserver | undefined;

  constructor() {
    super();
    const document = this.ownerDocument;
    const id = `spar-chart-${nextID++}`;
    this.clipID = `${id}-clip`;
    this.legend = document.createElement("ul");
    this.legend.className = "spar-chart-legend";
    this.plotElement = document.createElement("div");
    this.plotElement.className = "spar-chart-plot";
    this.plotElement.tabIndex = 0;
    this.svgElement = svg(document, "svg", { "aria-hidden": "true" });
    this.tooltip = document.createElement("div");
    this.tooltip.className = "spar-chart-tooltip";
    this.tooltip.hidden = true;
    this.tooltip.setAttribute("aria-hidden", "true");
    this.plotElement.append(this.svgElement, this.tooltip);
    this.live = document.createElement("div");
    this.live.className = "spar-chart-hidden";
    this.live.setAttribute("aria-live", "polite");
    this.toggle = document.createElement("button");
    this.toggle.type = "button";
    // Quiet, as a cancel button is: it's secondary to the chart.
    this.toggle.className = "spar-button spar-button-cancel spar-chart-toggle";
    this.toggle.textContent = "Show data";
    this.toggle.setAttribute("aria-expanded", "false");
    this.toggle.setAttribute("aria-controls", `${id}-table`);
    this.table = document.createElement("table");
    this.table.className = "spar-chart-table";
    this.tableHolder = document.createElement("div");
    this.tableHolder.id = `${id}-table`;
    this.tableHolder.className = "spar-chart-data spar-chart-hidden";
    this.tableHolder.append(this.table);

    this.toggle.addEventListener("click", () => this.showData(this.toggle.getAttribute("aria-expanded") !== "true"));
    this.plotElement.addEventListener("pointermove", (event) => {
      const bounds = this.plotElement.getBoundingClientRect();
      // Horizontal bars' categories run down the plot.
      this.showAt(this.drawn?.horizontal === true ? event.clientY - bounds.top : event.clientX - bounds.left);
    });
    this.plotElement.addEventListener("pointerleave", () => this.hideTooltip());
    this.plotElement.addEventListener("keydown", (event) => this.onKey(event));
    this.plotElement.addEventListener("blur", () => this.hideTooltip());
  }

  /**
   * Shows the table in place of the plot, inside the chart's own box, where it scrolls, or brings
   * the plot back. The chart keeps its size either way, so a frame's height means what it says.
   */
  private showData(shown: boolean): void {
    this.toggle.setAttribute("aria-expanded", String(shown));
    this.toggle.textContent = shown ? "Hide data" : "Show data";
    this.classList.toggle("spar-chart-data-shown", shown);
    this.tableHolder.classList.toggle("spar-chart-hidden", !shown);
    // A scrolling region is reached by the keyboard, so its content can be scrolled without a
    // pointer; hidden, it's out of the tab order.
    if (shown) {
      this.tableHolder.tabIndex = 0;
      this.tableHolder.setAttribute("role", "region");
      this.tableHolder.setAttribute("aria-label", `${this.parsed.title || "Chart"} data`);
    } else {
      this.tableHolder.removeAttribute("tabindex");
      this.tableHolder.removeAttribute("role");
      this.tableHolder.removeAttribute("aria-label");
    }
    this.hideTooltip();
    this.scheduleDraw();
  }

  /** The chart, as JSON text. */
  get spec(): string {
    return this.specText;
  }

  set spec(value: string) {
    this.specText = String(value ?? "");
    try {
      this.parsed = { ...EMPTY, ...(JSON.parse(this.specText) as Partial<ChartSpec>) };
    } catch {
      this.parsed = EMPTY;
    }
    this.reading = -1;
    this.build();
  }

  connectedCallback(): void {
    if (this.plotElement.parentNode === null) {
      this.append(this.legend, this.plotElement, this.tableHolder, this.live, this.toggle);
    }
    this.adoptProperties("spec");
    const Observer = this.ownerDocument.defaultView?.ResizeObserver;
    if (Observer !== undefined && this.resizeObserver === undefined) {
      this.resizeObserver = new Observer(() => this.scheduleDraw());
      this.resizeObserver.observe(this.plotElement);
    }
    // The margins come from the labels' measured widths, so a font that finishes loading after
    // the first drawing redraws the chart with its real widths.
    this.ownerDocument.fonts?.addEventListener("loadingdone", this.fontsLoaded);
    void this.ownerDocument.fonts?.ready.then(this.fontsLoaded);
    this.build();
  }

  disconnectedCallback(): void {
    this.resizeObserver?.disconnect();
    this.resizeObserver = undefined;
    this.ownerDocument.fonts?.removeEventListener("loadingdone", this.fontsLoaded);
  }

  private readonly fontsLoaded = (): void => this.scheduleDraw();

  private get locale(): string {
    return localeOf(this);
  }

  /** A length token's value in pixels, read from the theme, so the plot's spacing follows it. */
  private token(name: string): number {
    return parseFloat(getComputedStyle(this).getPropertyValue(name)) || 0;
  }

  /** Everything but the plot: the label, the legend and the table. Then the plot. */
  private build(): void {
    if (!this.isConnected) {
      return;
    }
    const spec = this.parsed;
    const title = spec.title ?? "";
    this.setAttribute("role", "figure");
    if (title === "") {
      this.removeAttribute("aria-label");
    } else {
      this.setAttribute("aria-label", title);
    }
    this.plotElement.setAttribute(
      "aria-label",
      `${title || "Chart"}: the arrow keys read its values`,
    );
    this.xs = xValues(spec);
    this.rows = tableRows(spec);
    this.buildLegend(spec);
    this.buildTable(spec);
    // A sparkline has no room for the button; its table is still there for assistive technology.
    this.toggle.hidden = isSparkline(spec);
    if (this.toggle.hidden && this.toggle.getAttribute("aria-expanded") === "true") {
      this.showData(false);
    }
    this.classList.toggle("spar-chart-proportion", isProportion(spec));
    this.scheduleDraw();
  }

  private buildLegend(spec: ChartSpec): void {
    const document = this.ownerDocument;
    this.legend.replaceChildren();
    const named = spec.series.length > 1 || (spec.series[0] ?? "") !== "";
    this.legend.hidden = !named || spec.legend === false;
    if (this.legend.hidden) {
      return;
    }
    spec.series.forEach((name, series) => {
      const item = document.createElement("li");
      const type = spec.marks.find((mark) => mark.series === series)?.type ?? "bar";
      const swatch = svg(document, "svg", { class: `spar-chart-swatch spar-chart-series-${(series % 6) + 1}`, "aria-hidden": "true", viewBox: "0 0 16 8" });
      swatch.append(
        type === "line"
          ? svg(document, "line", { class: "spar-chart-line", x1: 0, y1: 4, x2: 16, y2: 4, "stroke-dasharray": dash(series) })
          : svg(document, "rect", { class: "spar-chart-bar", x: 0, y: 0, width: 16, height: 8 }),
      );
      item.append(swatch, document.createTextNode(name));
      this.legend.append(item);
    });
  }

  private buildTable(spec: ChartSpec): void {
    const document = this.ownerDocument;
    const value = valueFormatter(spec, this.locale);
    const x = xFormatter(spec, this.locale);
    const caption = document.createElement("caption");
    caption.textContent = spec.title ?? "";
    const head = document.createElement("thead");
    const headRow = document.createElement("tr");
    const columns = tableColumns(spec);
    // A big series shows a sample of its rows, which say so, so the table stays small.
    const sample = sampleRows(this.rows, columns);
    if (sample !== undefined) {
      const counts = new Intl.NumberFormat(this.locale, { numberingSystem: "latn" });
      const note = document.createElement("span");
      note.className = "spar-chart-table-note";
      note.textContent = `Showing ${counts.format(sample.length)} of ${counts.format(this.rows.length)} values`;
      caption.append(note);
    }
    for (const name of unmatchedTableColumns(spec)) {
      warnOnce(`a chart's tableColumns names "${name}", which is no column's heading; ignoring it`);
    }
    for (const [index, label] of [spec.x.label, ...columns.map((column) => column.heading)].entries()) {
      const cell = document.createElement("th");
      cell.scope = "col";
      cell.textContent = label;
      // A text column, like the first, reads from the start; numbers read from the end.
      cell.classList.toggle("spar-chart-table-text", index > 0 && columns[index - 1]?.value === "text");
      headRow.append(cell);
    }
    head.append(headRow);
    const body = document.createElement("tbody");
    for (const row of sample === undefined ? this.rows : sample.map((index) => this.rows[index]!)) {
      const tr = document.createElement("tr");
      const th = document.createElement("th");
      th.scope = "row";
      th.textContent = x(row.x);
      tr.append(th);
      for (const [index, each] of row.values.entries()) {
        const td = document.createElement("td");
        // A rule's label is text, not a value.
        const isText = columns[index]?.value === "text";
        td.textContent = each === null ? "" : isText ? each : value(each);
        td.classList.toggle("spar-chart-table-text", isText);
        tr.append(td);
      }
      body.append(tr);
    }
    this.table.replaceChildren(caption, head, body);
  }

  private scheduleDraw(): void {
    if (this.frameRequested) {
      return;
    }
    this.frameRequested = true;
    requestAnimationFrame(() => {
      this.frameRequested = false;
      this.draw();
    });
  }

  /** Draws the plot at its current size: gridlines, axes, ticks and marks. */
  private draw(): void {
    const spec = this.parsed;
    const document = this.ownerDocument;
    const width = this.plotElement.clientWidth;
    const height = this.plotElement.clientHeight;
    this.svgElement.replaceChildren();
    this.svgElement.setAttribute("viewBox", `0 0 ${width} ${height}`);
    if (width === 0 || height === 0 || spec.marks.length === 0) {
      this.drawn = undefined;
      return;
    }
    if (spec.orientation === "horizontal") {
      this.drawHorizontal(width, height);
      return;
    }
    const [gap, margin, line] = ["--spar-space-2", "--spar-space-3", "--spar-line-height-caption"].map((name) => this.token(name)) as [number, number, number];
    const showsX = spec.x.hidden !== true;
    const showsY = spec.y.hidden !== true;
    // The y labels' height sets how many a logarithmic axis can fit.
    const axis = yAxis(spec, height - line * 2 - margin, line * 1.5);
    const ticks = showsY ? axis.ticks : [];
    const tickText = tickFormatter(spec, this.locale, axis.ticks);
    // The y labels' width sets the left margin, so long amounts are never cut off.
    const labels = svg(document, "g", { class: "spar-chart-ticks" });
    this.svgElement.append(labels);
    let labelWidth = 0;
    const yLabels = ticks.map((tick) => {
      const text = svg(document, "text", { class: "spar-chart-tick", "text-anchor": "end", "dominant-baseline": "middle" });
      text.textContent = tickText(tick);
      labels.append(text);
      labelWidth = Math.max(labelWidth, text.getComputedTextLength?.() ?? 0);
      return text;
    });
    // Without an axis, the plot keeps only enough room that a line at its edge isn't cut off.
    const edge = Math.ceil(this.token("--spar-chart-line-width") / 2 + this.token("--spar-chart-point-radius"));
    // An axis's title takes a row of its own: a line and a gap.
    const titleSize = line + gap;
    const titleY = showsY && spec.y.titled === true;
    const titleX = showsX && spec.x.titled === true;
    // The first and last x labels are centered on their ticks, so half of each needs room.
    const [firstHalf, lastHalf] = showsX ? this.xLabelOverhang(spec, labels) : [0, 0];
    const plot: Plot = {
      left: Math.max(showsY ? Math.ceil(labelWidth) + margin : edge, firstHalf) + (titleY ? titleSize : 0),
      top: showsY ? gap : edge,
      width: 0,
      height: 0,
    };
    plot.width = Math.max(1, width - plot.left - (showsX ? Math.max(margin, lastHalf) : edge));
    // The rules' labels take rows above the plot, as many as keep them from overlapping.
    const x = xScale(spec, plot);
    // They never take so many that the plot is left less than half the chart's height.
    const below = (showsX ? line + margin : edge) + (titleX ? titleSize : 0);
    const maxRows = Math.max(0, Math.floor((height / 2 - plot.top - below) / line));
    const rules = this.layOutRules(spec, x, width, line, maxRows);
    plot.top += rules.rows * line;
    plot.height = Math.max(1, height - plot.top - (showsX ? line + margin : edge) - (titleX ? titleSize : 0));
    // Without labels to round to, the y axis spans the data itself, so a sparkline uses its height.
    const domain = showsY ? axis.domain : dataDomain(spec);
    const log = isLog(spec);
    const y = valueScale(domain, [plot.top + plot.height, plot.top], log);
    const baseline = log ? y(domain[0]) : y(Math.min(Math.max(0, domain[0]), domain[1]));
    this.drawn = { plot, x, y, horizontal: false };

    const grid = svg(document, "g", { class: "spar-chart-grid" });
    ticks.forEach((tick, index) => {
      const at = Math.round(y(tick)) + 0.5;
      grid.append(svg(document, "line", { x1: plot.left, x2: plot.left + plot.width, y1: at, y2: at }));
      yLabels[index]?.setAttribute("x", String(plot.left - gap));
      yLabels[index]?.setAttribute("y", String(at));
    });
    this.svgElement.insertBefore(grid, labels);
    if (showsX) {
      this.drawXAxis(spec, plot, x, line, gap);
    }
    this.drawTitles(spec, plot, line, titleX, titleY);

    const marks = svg(document, "g", { class: "spar-chart-marks" });
    // A fixed y domain cuts what runs past it at the plot's edges.
    if (yDomain(spec) !== undefined) {
      this.clip(marks, plot.left - edge, plot.top - edge, plot.width + edge * 2, plot.height + edge * 2);
    }
    // Every series' bands first, so they lie under every line, area and bar.
    spec.series.forEach((_, series) => {
      const bands = decimate(
        seriesPoints(spec, series, "area", x, y).filter((point) => isRange(point.mark)),
        plot.left,
        plot.width,
      ).map((point) => ({ ...point, y0: point.y0 ?? NaN }));
      if (bands.length > 0) {
        const group = svg(document, "g", { class: `spar-chart-series-${(series % 6) + 1}` });
        group.append(svg(document, "path", { class: "spar-chart-area spar-chart-band", d: bandPath(bands) }));
        marks.append(group);
      }
    });
    const spans = barSpans(spec);
    // Grouped bars each have a slot of the band; stacked ones share it.
    const slot = (series: number): [number, number] => (spec.bars === "grouped" ? [series, spec.series.length] : [0, 1]);
    spec.series.forEach((_, series) => {
      const group = svg(document, "g", { class: `spar-chart-series-${(series % 6) + 1}` });
      for (const bar of seriesPoints(spec, series, "bar", x, y)) {
        const [start, end] = spans.get(bar.mark) ?? [0, 0];
        // A bar on a log scale grows from the bottom of the domain; one at or below zero has no place.
        const [top, bottom] = [y(end), Number.isFinite(y(start)) ? y(start) : baseline];
        if (Number.isFinite(top)) {
          group.append(svg(document, "rect", { class: "spar-chart-bar", ...barRect(bar.x, x.band, ...slot(series), top, bottom) }));
        }
      }
      const areas = decimate(
        seriesPoints(spec, series, "area", x, y).filter((point) => !isRange(point.mark)),
        plot.left,
        plot.width,
      );
      if (areas.length > 0) {
        group.append(svg(document, "path", { class: "spar-chart-area", d: areaPath(areas, baseline) }));
        group.append(svg(document, "path", { class: "spar-chart-line", d: linePath(areas), "stroke-dasharray": dash(series) }));
      }
      // Many points are drawn from each pixel column's first, lowest, highest and last, as many as the pixels can show.
      const lines = decimate(seriesPoints(spec, series, "line", x, y), plot.left, plot.width);
      if (lines.length > 0) {
        const styled = lines.find((point) => point.mark.dash !== undefined || point.mark.width !== undefined)?.mark;
        const path = svg(document, "path", { class: "spar-chart-line", d: linePath(lines), "stroke-dasharray": styled?.dash === undefined ? dash(series) : styled.dash.join(" ") });
        if (styled?.width !== undefined) {
          path.style.strokeWidth = `${styled.width}px`;
        }
        group.append(path);
        // A line has points only where it's asked to.
        for (const point of lines) {
          if (point.mark.symbol === undefined || point.edge === true || !Number.isFinite(point.y)) {
            continue;
          }
          group.append(
            point.mark.symbol === "square"
              ? svg(document, "rect", { class: "spar-chart-point spar-chart-point-square", x: point.x, y: point.y })
              : svg(document, "circle", { class: "spar-chart-point", cx: point.x, cy: point.y }),
          );
        }
      }
      marks.append(group);
    });
    this.svgElement.append(marks);
    // Over the marks: a rule from its label down through the plot.
    for (const rule of rules.placed) {
      const at = Math.round(rule.x) + 0.5;
      const element = svg(document, "line", { class: ruleClass(rule.mark), x1: at, x2: at, y1: rule.row < 0 ? plot.top : rule.row * line, y2: plot.top + plot.height });
      styleStroke(element, rule.mark);
      rules.group.append(element);
    }
    this.svgElement.append(rules.group);
    if (showsX) {
      this.svgElement.append(svg(document, "line", { class: "spar-chart-axis", x1: plot.left, x2: plot.left + plot.width, y1: Math.round(baseline) + 0.5, y2: Math.round(baseline) + 0.5 }));
    }
    if (this.reading >= 0) {
      this.showIndex(this.reading);
    }
  }

  /** Cuts what's drawn in `group` to a rectangle. */
  private clip(group: SVGElement, left: number, top: number, width: number, height: number): void {
    const clip = svg(this.ownerDocument, "clipPath", { id: this.clipID });
    clip.append(svg(this.ownerDocument, "rect", { x: left, y: top, width, height }));
    this.svgElement.append(clip);
    group.setAttribute("clip-path", `url(#${this.clipID})`);
  }

  /**
   * Draws the titles of the axes that have one: the x axis's under its labels, centered on the
   * plot, and the y axis's beside its labels, turned to read upward, centered on the plot.
   */
  private drawTitles(spec: ChartSpec, plot: Plot, line: number, below: boolean, beside: boolean): void {
    const document = this.ownerDocument;
    const margin = this.token("--spar-space-3");
    if (below) {
      const text = svg(document, "text", { class: "spar-chart-axis-title", x: plot.left + plot.width / 2, y: plot.top + plot.height + line + margin, "text-anchor": "middle", "dominant-baseline": "hanging" });
      text.textContent = spec.orientation === "horizontal" ? spec.y.label : spec.x.label;
      this.svgElement.append(text);
    }
    if (beside) {
      const [cx, cy] = [line / 2, plot.top + plot.height / 2];
      const text = svg(document, "text", { class: "spar-chart-axis-title", x: cx, y: cy, "text-anchor": "middle", "dominant-baseline": "middle", transform: `rotate(-90 ${cx} ${cy})` });
      text.textContent = spec.orientation === "horizontal" ? spec.x.label : spec.y.label;
      this.svgElement.append(text);
    }
  }

  /**
   * Draws horizontal bars: the categories down the left, each a band of the plot's height, and
   * the values along the bottom, with gridlines up from their ticks.
   */
  private drawHorizontal(width: number, height: number): void {
    const spec = this.parsed;
    const document = this.ownerDocument;
    // Here the "x" axis is the categories' and the "y" axis the values', as in the spec.
    const showsCategories = spec.x.hidden !== true;
    const showsValues = spec.y.hidden !== true;
    const [gap, margin, line] = ["--spar-space-2", "--spar-space-3", "--spar-line-height-caption"].map((name) => this.token(name)) as [number, number, number];
    const edge = Math.ceil(this.token("--spar-chart-line-width") / 2 + this.token("--spar-chart-point-radius"));
    // A value label is several lines wide, which sets how many a logarithmic axis can fit.
    const axis = yAxis(spec, width, line * 4);
    const ticks = showsValues ? axis.ticks : [];
    const domain = showsValues ? axis.domain : dataDomain(spec);
    const categories = xValues(spec);
    const titleSize = line + gap;
    const titleCategories = showsCategories && spec.x.titled === true;
    const titleValues = showsValues && spec.y.titled === true;

    const labels = svg(document, "g", { class: "spar-chart-ticks" });
    this.svgElement.append(labels);
    let labelWidth = 0;
    const label = xFormatter(spec, this.locale, "day");
    const categoryLabels = (showsCategories ? categories : []).map((category) => {
      const text = svg(document, "text", { class: "spar-chart-tick", "text-anchor": "end", "dominant-baseline": "middle" });
      text.textContent = label(category);
      labels.append(text);
      labelWidth = Math.max(labelWidth, text.getComputedTextLength?.() ?? 0);
      return text;
    });
    const tickText = tickFormatter(spec, this.locale, ticks);
    const valueLabels = ticks.map((tick) => {
      const text = svg(document, "text", { class: "spar-chart-tick", "text-anchor": "middle", "dominant-baseline": "hanging" });
      text.textContent = tickText(tick);
      labels.append(text);
      return text;
    });
    // The last value's label is centered on the plot's end, so half of it needs room past it.
    const lastHalf = Math.ceil((valueLabels[valueLabels.length - 1]?.getComputedTextLength?.() ?? 0) / 2);
    const plot: Plot = { left: (showsCategories ? Math.ceil(labelWidth) + margin : edge) + (titleCategories ? titleSize : 0), top: showsValues ? gap : edge, width: 0, height: 0 };
    plot.width = Math.max(1, width - plot.left - (showsValues ? Math.max(margin, lastHalf) : edge));
    plot.height = Math.max(1, height - plot.top - (showsValues ? line + margin : edge) - (titleValues ? titleSize : 0));
    // A proportion bar is its whole plot, edge to edge.
    const proportion = isProportion(spec);
    if (proportion) {
      Object.assign(plot, { left: 0, top: 0, width, height });
    }
    const log = isLog(spec);
    const value = valueScale(domain, [plot.left, plot.left + plot.width], log);
    const band = plot.height / Math.max(1, categories.length);
    const order = new Map(categories.map((category, index) => [String(category), index]));
    const across: XScale = { band, center: (category) => plot.top + band * ((order.get(String(category)) ?? 0) + 0.5) };
    this.drawn = { plot, x: across, y: value, horizontal: true };

    const grid = svg(document, "g", { class: "spar-chart-grid" });
    ticks.forEach((tick, index) => {
      const at = Math.round(value(tick)) + 0.5;
      grid.append(svg(document, "line", { x1: at, x2: at, y1: plot.top, y2: plot.top + plot.height }));
      valueLabels[index]?.setAttribute("x", String(at));
      valueLabels[index]?.setAttribute("y", String(plot.top + plot.height + gap));
    });
    this.svgElement.insertBefore(grid, labels);
    // Category labels that would overlap are thinned out, keeping every k-th.
    const every = Math.max(1, Math.ceil(line / Math.max(1, band)));
    categoryLabels.forEach((text, index) => {
      if (index % every !== 0) {
        text.remove();
        return;
      }
      text.setAttribute("x", String(plot.left - gap));
      text.setAttribute("y", String(across.center(categories[index] ?? "")));
    });
    this.drawTitles(spec, plot, line, titleValues, titleCategories);

    const marks = svg(document, "g", { class: "spar-chart-marks" });
    if (yDomain(spec) !== undefined) {
      this.clip(marks, plot.left - edge, plot.top - edge, plot.width + edge * 2, plot.height + edge * 2);
    }
    const spans = barSpans(spec);
    // A bar on a log scale grows from the bottom of the domain, the plot's left.
    const origin = log ? plot.left : NaN;
    spec.series.forEach((_, series) => {
      const group = svg(document, "g", { class: `spar-chart-series-${(series % 6) + 1}` });
      for (const mark of spec.marks) {
        if (mark.series !== series || mark.type !== "bar") {
          continue;
        }
        const [start, end] = spans.get(mark) ?? [0, 0];
        const [from, to] = [Number.isFinite(value(start)) ? value(start) : origin, value(end)];
        if (!Number.isFinite(to) || !Number.isFinite(from)) {
          continue;
        }
        const [index, count] = spec.bars === "grouped" ? [series, spec.series.length] : [0, 1];
        // The vertical bar's rectangle, turned on its side.
        const upright = proportion
          ? { x: plot.top, y: Math.min(from, to), width: plot.height, height: Math.abs(to - from) }
          : barRect(across.center(mark.x), band, index, count, to, from);
        group.append(svg(document, "rect", { class: "spar-chart-bar", x: upright.y, y: upright.x, width: upright.height, height: upright.width }));
      }
      marks.append(group);
    });
    this.svgElement.append(marks);
    if (showsCategories) {
      const zero = Math.round(log ? plot.left : value(Math.min(Math.max(0, domain[0]), domain[1]))) + 0.5;
      this.svgElement.append(svg(document, "line", { class: "spar-chart-axis", x1: zero, x2: zero, y1: plot.top, y2: plot.top + plot.height }));
    }
    if (this.reading >= 0) {
      this.showIndex(this.reading);
    }
  }

  /**
   * Places the rules' labels above the plot, each beside its rule, after it or before it. A
   * rule's line runs down from its label's row, so a label goes in the first row where it
   * overlaps no other label, no line from a row above runs through it, and its own line runs
   * through no label below; on the side with room, else the other side.
   */
  private layOutRules(
    spec: ChartSpec,
    x: XScale,
    width: number,
    line: number,
    maxRows: number,
  ): { group: SVGGElement; placed: { x: number; row: number; mark: ChartMark }[]; rows: number } {
    const document = this.ownerDocument;
    const group = svg(document, "g", { class: "spar-chart-rules" });
    // In the page while the labels are measured; appended again over the marks.
    this.svgElement.append(group);
    const space = this.token("--spar-space-1");
    // Rules outside a fixed x domain are dropped. A rule with no text has no label to place.
    const marks = visibleMarks(spec).filter(isRule);
    const texts = marks.map((rule) => {
      if ((rule.text ?? "") === "") {
        return undefined;
      }
      const text = svg(document, "text", { class: "spar-chart-rule-label", "dominant-baseline": "hanging" });
      text.textContent = rule.text ?? "";
      group.append(text);
      return text;
    });
    const { placements, rows } = layOutRuleLabels(
      marks.map((rule, index) => ({
        center: x.center(rule.x),
        length: texts[index]?.getComputedTextLength?.() ?? 0,
        labelled: texts[index] !== undefined,
        // A dim rule's line doesn't keep other labels out of the rows it runs through.
        blocks: rule.style !== "secondary",
      })),
      space,
      width,
      maxRows,
    );
    texts.forEach((text, index) => {
      const place = placements[index]!;
      if (place.row < 0) {
        // No row left: the label isn't drawn on the plot, and the table still has it.
        text?.remove();
        return;
      }
      text?.setAttribute("x", String(place.after ? place.start : place.end));
      text?.setAttribute("y", String(place.row * line));
      text?.setAttribute("text-anchor", place.after ? "start" : "end");
    });
    return { group, placed: marks.map((rule, index) => ({ x: x.center(rule.x), row: placements[index]!.row, mark: rule })), rows };
  }

  /**
   * How far the first and last x labels reach past the ends of the plot, which are centered on
   * their ticks: half of each, for a numeric or date axis. A category's label is in its band.
   */
  private xLabelOverhang(spec: ChartSpec, labels: SVGGElement): [number, number] {
    const { positions, unit } = xTicks(spec);
    if (isBanded(spec) || positions.length === 0) {
      return [0, 0];
    }
    const label = xTickFormatter(spec, this.locale, positions, unit);
    const [first, last] = [positions[0], positions[positions.length - 1]].map((position) => {
      const text = svg(this.ownerDocument, "text", { class: "spar-chart-tick" });
      text.textContent = label(position as string | number);
      labels.append(text);
      const width = text.getComputedTextLength?.() ?? 0;
      text.remove();
      return Math.ceil(width / 2);
    }) as [number, number];
    return [first, last];
  }

  private drawXAxis(spec: ChartSpec, plot: Plot, x: XScale, line: number, gap: number): void {
    const document = this.ownerDocument;
    const group = svg(document, "g", { class: "spar-chart-ticks" });
    const { positions, unit } = xTicks(spec);
    const label = xTickFormatter(spec, this.locale, positions, unit);
    // Labels that would overlap are thinned out, keeping every k-th.
    const texts = positions.map((position) => {
      const text = svg(document, "text", { class: "spar-chart-tick", x: x.center(position), y: plot.top + plot.height + gap, "text-anchor": "middle", "dominant-baseline": "hanging" });
      text.textContent = label(position);
      group.append(text);
      return text;
    });
    this.svgElement.append(group);
    const widest = Math.max(1, ...texts.map((text) => text.getComputedTextLength?.() ?? 0));
    const room = plot.width / Math.max(1, positions.length);
    const every = Math.max(1, Math.ceil((widest + gap) / room));
    texts.forEach((text, index) => {
      if (index % every !== 0) {
        text.remove();
      }
    });
  }

  // MARK: Reading values

  private showAt(pixel: number): void {
    if (this.drawn === undefined) {
      return;
    }
    const value = nearestX(this.parsed, this.drawn.x, pixel, this.xs);
    const index = this.xs.findIndex((each) => String(each) === String(value));
    this.showIndex(index);
  }

  /** Shows the tooltip at an x position: its label and each series' value there. */
  private showIndex(index: number): string {
    const spec = this.parsed;
    const values = this.xs;
    const position = values[index];
    if (this.drawn === undefined || position === undefined) {
      this.hideTooltip();
      return "";
    }
    const document = this.ownerDocument;
    const row = this.rows[index];
    const format = valueFormatter(spec, this.locale);
    const unit = spec.x.kind === "date" ? dateTicks(Number(values[0]), Number(values[values.length - 1])).unit : "day";
    const heading = xFormatter(spec, this.locale, unit === "year" || unit === "month" ? unit : "day")(position);
    const lines: string[] = [];
    const title = document.createElement("div");
    title.className = "spar-chart-tooltip-title";
    title.textContent = heading;
    const columns = tableColumns(spec);
    const items = (row?.values ?? []).flatMap((value, index) => {
      const column = columns[index];
      if (value === null || column === undefined) {
        return [];
      }
      const name = column.heading;
      const shown = column.value === "text" ? value : format(value);
      lines.push(`${name} ${shown}`);
      const item = document.createElement("div");
      item.className = `spar-chart-tooltip-item ${column.series === undefined ? "spar-chart-tooltip-rule" : `spar-chart-series-${(column.series % 6) + 1}`}`;
      const swatch = document.createElement("span");
      swatch.className = "spar-chart-tooltip-swatch";
      item.append(swatch, document.createTextNode(`${name}: ${shown}`));
      return [item];
    });
    this.tooltip.replaceChildren(title, ...items);
    this.tooltip.hidden = false;
    const { plot, x, horizontal } = this.drawn;
    const center = x.center(position);
    const offset = this.token("--spar-space-3");
    this.svgElement.querySelector(".spar-chart-guide")?.remove();
    if (horizontal) {
      // Below the category's band, or above it where there's no room below.
      const tooltipHeight = this.tooltip.offsetHeight;
      const below = center + x.band / 2;
      const top = below + tooltipHeight > plot.top + plot.height + offset ? center - x.band / 2 - tooltipHeight : below;
      this.tooltip.style.left = `${plot.left}px`;
      this.tooltip.style.top = `${Math.max(0, top)}px`;
      this.svgElement.append(svg(document, "line", { class: "spar-chart-guide", x1: plot.left, x2: plot.left + plot.width, y1: center, y2: center }));
      return `${heading}: ${lines.join(", ")}`;
    }
    // The tooltip sits beside the x position, on whichever side has room.
    const tooltipWidth = this.tooltip.offsetWidth;
    const left = center + offset + tooltipWidth > plot.left + plot.width ? center - offset - tooltipWidth : center + offset;
    this.tooltip.style.left = `${Math.max(0, left)}px`;
    this.tooltip.style.top = `${plot.top}px`;
    this.svgElement.append(svg(document, "line", { class: "spar-chart-guide", x1: center, x2: center, y1: plot.top, y2: plot.top + plot.height }));
    return `${heading}: ${lines.join(", ")}`;
  }

  private hideTooltip(): void {
    this.tooltip.hidden = true;
    this.svgElement.querySelector(".spar-chart-guide")?.remove();
  }

  private onKey(event: KeyboardEvent): void {
    const count = this.xs.length;
    if (count === 0) {
      return;
    }
    let next = this.reading;
    switch (event.key) {
      case "ArrowRight":
      case "ArrowDown":
        next = Math.min(count - 1, this.reading + 1);
        break;
      case "ArrowLeft":
      case "ArrowUp":
        next = Math.max(0, this.reading < 0 ? 0 : this.reading - 1);
        break;
      case "Home":
        next = 0;
        break;
      case "End":
        next = count - 1;
        break;
      case "Escape":
        this.reading = -1;
        this.hideTooltip();
        return;
      default:
        return;
    }
    event.preventDefault();
    this.reading = next;
    this.live.textContent = this.showIndex(next);
  }
}

customElements.define("spar-charts-chart", Chart);

/** Where the x axis has labels: each position of a category chart, or the round numbers or dates of the others. */
function xTicks(spec: ChartSpec): { positions: (string | number)[]; unit: "day" | "month" | "year" } {
  if (isBanded(spec)) {
    return { positions: xValues(spec), unit: "day" };
  }
  // A fixed domain's ends are the axis's, whatever the data.
  const [low, high] = xDomain(spec) ?? extent(xValues(spec).map(Number));
  if (!Number.isFinite(low)) {
    return { positions: [], unit: "day" };
  }
  if (spec.x.kind === "date") {
    const dates = dateTicks(low, high);
    return { positions: dates.ticks, unit: dates.unit };
  }
  return { positions: niceTicks(low, high).filter((tick) => tick >= low && tick <= high), unit: "day" };
}

/** Whether a chart is a sparkline: both its axes hidden, so it draws only its marks. */
function isSparkline(spec: ChartSpec): boolean {
  return spec.x.hidden === true && spec.y.hidden === true;
}

/** The class of a rule's line: its color is the named text style's, if it has one. */
function ruleClass(rule: ChartMark): string {
  return rule.style === undefined || !/^[a-z]+$/.test(rule.style) ? "spar-chart-rule" : `spar-chart-rule spar-chart-rule-${rule.style}`;
}

/** Gives a line the dash and width a mark asks for, over its class's. */
function styleStroke(element: SVGElement, mark: ChartMark): void {
  if (mark.dash !== undefined && mark.dash.length > 0) {
    element.setAttribute("stroke-dasharray", mark.dash.join(" "));
  }
  if (mark.width !== undefined) {
    element.style.strokeWidth = `${mark.width}px`;
  }
}

/** Whether a chart is a proportion bar: one category's bar on its side, split into series, with no axes. */
function isProportion(spec: ChartSpec): boolean {
  return spec.orientation === "horizontal" && isSparkline(spec) && xValues(spec).length === 1;
}
