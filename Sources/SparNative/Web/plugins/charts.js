// src/charts/format.ts
var MAX_FRACTION_DIGITS = 10;
var warned = /* @__PURE__ */ new Set();
function warnOnce(message) {
  if (!warned.has(message)) {
    warned.add(message);
    console.warn(`[Spar] warning: ${message}`);
  }
}
function currencyFractionDigits(spec) {
  const digits = spec.format?.fractionDigits;
  if (spec.format?.style !== "currency" || digits === void 0 || digits === null) {
    return void 0;
  }
  if (!Number.isInteger(digits) || digits < 0 || digits > MAX_FRACTION_DIGITS) {
    warnOnce(`a chart's currency fractionDigits is ${String(digits)}, not a whole number from 0 to ${MAX_FRACTION_DIGITS}; using the currency's own`);
    return void 0;
  }
  return digits;
}
function valueFormatter(spec, locale) {
  const style = spec.format?.style ?? "number";
  const digits = currencyFractionDigits(spec);
  const format = new Intl.NumberFormat(locale, {
    numberingSystem: "latn",
    ...style === "currency" ? {
      style: "currency",
      currency: spec.format?.currency ?? "USD",
      ...digits === void 0 ? {} : { minimumFractionDigits: digits, maximumFractionDigits: digits }
    } : style === "percent" ? { style: "percent", maximumFractionDigits: 2 } : { maximumFractionDigits: 6 }
  });
  return (value) => format.format(value);
}
function tickFormatter(spec, locale, ticks) {
  const step = ticks.length > 1 ? Math.abs((ticks[1] ?? 0) - (ticks[0] ?? 0)) : 1;
  const style = spec.format?.style ?? "number";
  const scaled = style === "percent" ? step * 100 : step;
  const decimals = scaled >= 1 || scaled === 0 ? 0 : Math.min(6, Math.ceil(-Math.log10(scaled)));
  const digits = currencyFractionDigits(spec);
  const format = new Intl.NumberFormat(locale, {
    numberingSystem: "latn",
    minimumFractionDigits: 0,
    // A currency set to show some digits never shows more on its axis, however fine the ticks.
    maximumFractionDigits: digits ?? decimals,
    ...style === "currency" ? { style: "currency", currency: spec.format?.currency ?? "USD" } : style === "percent" ? { style: "percent" } : {}
  });
  return (value) => format.format(value);
}
function dateTicks(low, high, count = 5) {
  const day = 864e5;
  const span = Math.max(high - low, day);
  if (span <= day * 62) {
    const step2 = Math.max(1, Math.ceil(span / day / count));
    const start = new Date(low);
    const ticks2 = [];
    for (let offset = 0; ; offset += step2) {
      const time = new Date(start.getFullYear(), start.getMonth(), start.getDate() + offset).getTime();
      if (time > high) break;
      if (time >= low) ticks2.push(time);
    }
    return { ticks: ticks2, unit: "day" };
  }
  const months = span / (day * 30.44);
  const useYears = months > count * 12;
  const step = useYears ? Math.max(1, Math.ceil(months / 12 / count)) : [1, 2, 3, 6, 12].find((each) => months / each <= count) ?? 12;
  const first = new Date(low);
  let year = first.getFullYear();
  let month = useYears ? 0 : first.getMonth();
  const ticks = [];
  for (; ; ) {
    const time = new Date(year, month, 1).getTime();
    if (time > high) break;
    if (time >= low) ticks.push(time);
    if (useYears) {
      year += step;
    } else {
      month += step;
      year += Math.floor(month / 12);
      month %= 12;
    }
  }
  return { ticks, unit: useYears ? "year" : "month" };
}
function xFormatter(spec, locale, unit = "day") {
  if (spec.x.kind === "category") {
    return (value) => String(value);
  }
  if (spec.x.kind === "number") {
    const format2 = new Intl.NumberFormat(locale, {
      numberingSystem: "latn",
      maximumFractionDigits: 6,
      useGrouping: "min2"
      // TypeScript's library predates the string values of `useGrouping`.
    });
    return (value) => format2.format(Number(value));
  }
  const options = unit === "year" ? { year: "numeric" } : unit === "month" ? { year: "numeric", month: "short" } : { month: "short", day: "numeric" };
  const format = new Intl.DateTimeFormat(locale, options);
  return (value) => format.format(new Date(Number(value)));
}

// src/charts/geometry.ts
function isRule(mark) {
  return mark.type === "rule";
}
function isRange(mark) {
  return mark.y0 !== void 0;
}
function xValues(spec) {
  const seen = /* @__PURE__ */ new Map();
  for (const mark of spec.marks) {
    seen.set(String(mark.x), mark.x);
  }
  const values = [...seen.values()];
  if (spec.x.kind !== "category") {
    values.sort((a, b) => Number(a) - Number(b));
  }
  return values;
}
function niceTicks(low, high, count = 5) {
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
  const ticks = [];
  for (let value = first; value <= last + step / 2; value += step) {
    ticks.push(Number(value.toPrecision(12)));
  }
  return ticks;
}
function niceStep(rough) {
  if (!(rough > 0)) {
    return 1;
  }
  const power = 10 ** Math.floor(Math.log10(rough));
  const fraction = rough / power;
  const nice = fraction <= 1 ? 1 : fraction <= 2 ? 2 : fraction <= 5 ? 5 : 10;
  return nice * power;
}
function extentValues(spec) {
  const spans = barSpans(spec);
  return spec.marks.filter((mark) => !isRule(mark)).flatMap((mark) => spans.get(mark) ?? (mark.y0 === void 0 ? [Number(mark.y)] : [Number(mark.y0), Number(mark.y)])).filter(Number.isFinite);
}
function includesZero(spec) {
  return spec.marks.some((mark) => (mark.type === "bar" || mark.type === "area") && !isRange(mark));
}
function yTicks(spec) {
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
function linear(domain, range) {
  const [d0, d1] = domain;
  const [r0, r1] = range;
  const span = d1 - d0 || 1;
  return (value) => r0 + (value - d0) / span * (r1 - r0);
}
function xScale(spec, plot) {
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
function seriesPoints(spec, series, type, x, y) {
  const order = new Map(xValues(spec).map((value, index) => [String(value), index]));
  return spec.marks.filter((mark) => mark.series === series && mark.type === type).sort((a, b) => (order.get(String(a.x)) ?? 0) - (order.get(String(b.x)) ?? 0)).map((mark) => ({ x: x.center(mark.x), y: y(Number(mark.y)), mark }));
}
function linePath(points) {
  return points.map((point, index) => `${index === 0 ? "M" : "L"}${round(point.x)},${round(point.y)}`).join("");
}
function bandPath(points) {
  if (points.length === 0) {
    return "";
  }
  const back = [...points].reverse().map((point) => `L${round(point.x)},${round(point.y0)}`);
  return `${linePath(points)}${back.join("")}Z`;
}
function areaPath(points, baseline) {
  if (points.length === 0) {
    return "";
  }
  const first = points[0];
  const last = points[points.length - 1];
  return `${linePath(points)}L${round(last.x)},${round(baseline)}L${round(first.x)},${round(baseline)}Z`;
}
function barSpans(spec) {
  const spans = /* @__PURE__ */ new Map();
  const grouped = spec.bars === "grouped";
  const above = /* @__PURE__ */ new Map();
  const below = /* @__PURE__ */ new Map();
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
function barRect(center, band, series, seriesCount, value, baseline) {
  const inner = band * 0.8;
  const width = inner / Math.max(1, seriesCount);
  const x = center - inner / 2 + width * series;
  return {
    x: round(x + width * 0.05),
    y: round(Math.min(value, baseline)),
    width: round(width * 0.9),
    height: round(Math.abs(baseline - value))
  };
}
function nearestX(spec, x, pixel) {
  let best;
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
function dash(series) {
  return ["", "6 3", "2 3", "8 3 2 3", "1 3", "10 4"][series % 6] ?? "";
}
function columnKey(spec, mark) {
  return isRule(mark) ? JSON.stringify(["rule", mark.label ?? ""]) : JSON.stringify([mark.series, mark.label0 ?? null, mark.label ?? spec.y.label]);
}
function tableColumns(spec) {
  const found = [];
  for (const mark of spec.marks) {
    const key = columnKey(spec, mark);
    if (found.some((each) => each.key === key)) {
      continue;
    }
    const label = mark.label ?? spec.y.label;
    const labels = isRule(mark) ? [[label, "text"]] : isRange(mark) ? [[mark.label0 ?? "", "y0"], [label, "y"]] : [[label, "y"]];
    found.push({ series: mark.series, key, labels });
  }
  const counts = /* @__PURE__ */ new Map();
  for (const each of found) {
    counts.set(each.series, (counts.get(each.series) ?? 0) + each.labels.length);
  }
  const columns = found.flatMap(
    (each) => each.labels.map(([label, value]) => {
      const name = each.series === void 0 ? "" : spec.series[each.series] ?? "";
      const heading = name === "" ? label : counts.get(each.series) === 1 ? name : `${name}, ${label}`;
      return { series: each.series, heading, key: each.key, value };
    })
  );
  columns.sort((a, b) => (a.series ?? Infinity) - (b.series ?? Infinity));
  const named = [...new Set(spec.tableColumns ?? [])].flatMap((name) => columns.filter((column) => column.heading === name));
  const taken = new Set(named);
  return [...named, ...columns.filter((column) => !taken.has(column))];
}
function unmatchedTableColumns(spec) {
  const headings = new Set(tableColumns(spec).map((column) => column.heading));
  return [...new Set(spec.tableColumns ?? [])].filter((name) => !headings.has(name));
}
function tableRows(spec) {
  const columns = tableColumns(spec);
  return xValues(spec).map((value) => ({
    x: value,
    values: columns.map((column) => {
      const marks = spec.marks.filter((each) => String(each.x) === String(value) && columnKey(spec, each) === column.key);
      if (column.value === "text") {
        return marks.length === 0 ? null : marks.map((mark2) => mark2.text ?? "").join("; ");
      }
      const mark = marks[0];
      return (column.value === "y0" ? mark?.y0 : mark?.y) ?? null;
    })
  }));
}
function round(value) {
  return Math.round(value * 100) / 100;
}

// src/locale.ts
function localeOf(element) {
  return element.getAttribute("locale") ?? element.ownerDocument.documentElement.getAttribute("data-spar-locale") ?? element.ownerDocument.defaultView?.navigator.language ?? "en-US";
}

// src/plugin.ts
var SparElement = class extends HTMLElement {
  /** Re-sets properties assigned before the element was defined, so the class's setters see them. */
  adoptProperties(...names) {
    for (const name of names) {
      if (Object.hasOwn(this, name)) {
        const value = this[name];
        delete this[name];
        this[name] = value;
      }
    }
  }
};

// src/plugins/charts.ts
var SVG = "http://www.w3.org/2000/svg";
var EMPTY = { x: { label: "", kind: "category" }, y: { label: "" }, series: [], marks: [] };
var nextID = 1;
function svg(document, name, attributes) {
  const element = document.createElementNS(SVG, name);
  for (const [key, value] of Object.entries(attributes)) {
    element.setAttribute(key, String(value));
  }
  return element;
}
var Chart = class extends SparElement {
  parsed = EMPTY;
  specText = "";
  legend;
  plotElement;
  svgElement;
  tooltip;
  live;
  toggle;
  table;
  /** Holds the table, hidden on screen until "Show data": a table can't be narrower than its content. */
  tableHolder;
  drawn;
  /** The x position the keyboard is reading, by index. */
  reading = -1;
  frameRequested = false;
  resizeObserver;
  constructor() {
    super();
    const document = this.ownerDocument;
    const id = `spar-chart-${nextID++}`;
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
  showData(shown) {
    this.toggle.setAttribute("aria-expanded", String(shown));
    this.toggle.textContent = shown ? "Hide data" : "Show data";
    this.classList.toggle("spar-chart-data-shown", shown);
    this.tableHolder.classList.toggle("spar-chart-hidden", !shown);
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
  get spec() {
    return this.specText;
  }
  set spec(value) {
    this.specText = String(value ?? "");
    try {
      this.parsed = { ...EMPTY, ...JSON.parse(this.specText) };
    } catch {
      this.parsed = EMPTY;
    }
    this.reading = -1;
    this.build();
  }
  connectedCallback() {
    if (this.plotElement.parentNode === null) {
      this.append(this.legend, this.plotElement, this.tableHolder, this.live, this.toggle);
    }
    this.adoptProperties("spec");
    const Observer = this.ownerDocument.defaultView?.ResizeObserver;
    if (Observer !== void 0 && this.resizeObserver === void 0) {
      this.resizeObserver = new Observer(() => this.scheduleDraw());
      this.resizeObserver.observe(this.plotElement);
    }
    this.ownerDocument.fonts?.addEventListener("loadingdone", this.fontsLoaded);
    void this.ownerDocument.fonts?.ready.then(this.fontsLoaded);
    this.build();
  }
  disconnectedCallback() {
    this.resizeObserver?.disconnect();
    this.resizeObserver = void 0;
    this.ownerDocument.fonts?.removeEventListener("loadingdone", this.fontsLoaded);
  }
  fontsLoaded = () => this.scheduleDraw();
  get locale() {
    return localeOf(this);
  }
  /** A length token's value in pixels, read from the theme, so the plot's spacing follows it. */
  token(name) {
    return parseFloat(getComputedStyle(this).getPropertyValue(name)) || 0;
  }
  /** Everything but the plot: the label, the legend and the table. Then the plot. */
  build() {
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
      `${title || "Chart"}: the arrow keys read its values`
    );
    this.buildLegend(spec);
    this.buildTable(spec);
    this.toggle.hidden = isSparkline(spec);
    if (this.toggle.hidden && this.toggle.getAttribute("aria-expanded") === "true") {
      this.showData(false);
    }
    this.classList.toggle("spar-chart-proportion", isProportion(spec));
    this.scheduleDraw();
  }
  buildLegend(spec) {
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
      const swatch = svg(document, "svg", { class: `spar-chart-swatch spar-chart-series-${series % 6 + 1}`, "aria-hidden": "true", viewBox: "0 0 16 8" });
      swatch.append(
        type === "line" ? svg(document, "line", { class: "spar-chart-line", x1: 0, y1: 4, x2: 16, y2: 4, "stroke-dasharray": dash(series) }) : svg(document, "rect", { class: "spar-chart-bar", x: 0, y: 0, width: 16, height: 8 })
      );
      item.append(swatch, document.createTextNode(name));
      this.legend.append(item);
    });
  }
  buildTable(spec) {
    const document = this.ownerDocument;
    const value = valueFormatter(spec, this.locale);
    const x = xFormatter(spec, this.locale);
    const caption = document.createElement("caption");
    caption.textContent = spec.title ?? "";
    const head = document.createElement("thead");
    const headRow = document.createElement("tr");
    const columns = tableColumns(spec);
    for (const name of unmatchedTableColumns(spec)) {
      warnOnce(`a chart's tableColumns names "${name}", which is no column's heading; ignoring it`);
    }
    for (const [index, label] of [spec.x.label, ...columns.map((column) => column.heading)].entries()) {
      const cell = document.createElement("th");
      cell.scope = "col";
      cell.textContent = label;
      cell.classList.toggle("spar-chart-table-text", index > 0 && columns[index - 1]?.value === "text");
      headRow.append(cell);
    }
    head.append(headRow);
    const body = document.createElement("tbody");
    for (const row of tableRows(spec)) {
      const tr = document.createElement("tr");
      const th = document.createElement("th");
      th.scope = "row";
      th.textContent = x(row.x);
      tr.append(th);
      for (const [index, each] of row.values.entries()) {
        const td = document.createElement("td");
        const isText = columns[index]?.value === "text";
        td.textContent = each === null ? "" : isText ? each : value(each);
        td.classList.toggle("spar-chart-table-text", isText);
        tr.append(td);
      }
      body.append(tr);
    }
    this.table.replaceChildren(caption, head, body);
  }
  scheduleDraw() {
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
  draw() {
    const spec = this.parsed;
    const document = this.ownerDocument;
    const width = this.plotElement.clientWidth;
    const height = this.plotElement.clientHeight;
    this.svgElement.replaceChildren();
    this.svgElement.setAttribute("viewBox", `0 0 ${width} ${height}`);
    if (width === 0 || height === 0 || spec.marks.length === 0) {
      this.drawn = void 0;
      return;
    }
    if (spec.orientation === "horizontal") {
      this.drawHorizontal(width, height);
      return;
    }
    const ticks = yTicks(spec);
    const tickText = tickFormatter(spec, this.locale, ticks);
    const showsX = spec.x.hidden !== true;
    const showsY = spec.y.hidden !== true;
    const labels = svg(document, "g", { class: "spar-chart-ticks" });
    this.svgElement.append(labels);
    let labelWidth = 0;
    const yLabels = (showsY ? ticks : []).map((tick) => {
      const text = svg(document, "text", { class: "spar-chart-tick", "text-anchor": "end", "dominant-baseline": "middle" });
      text.textContent = tickText(tick);
      labels.append(text);
      labelWidth = Math.max(labelWidth, text.getComputedTextLength?.() ?? 0);
      return text;
    });
    const [gap, margin, line] = ["--spar-space-2", "--spar-space-3", "--spar-line-height-caption"].map((name) => this.token(name));
    const edge = Math.ceil(this.token("--spar-chart-line-width") / 2 + this.token("--spar-chart-point-radius"));
    const [firstHalf, lastHalf] = showsX ? this.xLabelOverhang(spec, labels) : [0, 0];
    const plot = { left: Math.max(showsY ? Math.ceil(labelWidth) + margin : edge, firstHalf), top: showsY ? gap : edge, width: 0, height: 0 };
    plot.width = Math.max(1, width - plot.left - (showsX ? Math.max(margin, lastHalf) : edge));
    const x = xScale(spec, plot);
    const rules = this.layOutRules(spec, plot, x, width, line);
    plot.top += rules.rows * line;
    plot.height = Math.max(1, height - plot.top - (showsX ? line + margin : edge));
    const [low, high] = showsY ? [ticks[0] ?? 0, ticks[ticks.length - 1] ?? 1] : dataRange(spec);
    const y = linear([low, high], [plot.top + plot.height, plot.top]);
    const baseline = y(Math.min(Math.max(0, low), high));
    this.drawn = { plot, x, y, horizontal: false };
    const grid = svg(document, "g", { class: "spar-chart-grid" });
    (showsY ? ticks : []).forEach((tick, index) => {
      const at = Math.round(y(tick)) + 0.5;
      grid.append(svg(document, "line", { x1: plot.left, x2: plot.left + plot.width, y1: at, y2: at }));
      yLabels[index]?.setAttribute("x", String(plot.left - gap));
      yLabels[index]?.setAttribute("y", String(at));
    });
    this.svgElement.insertBefore(grid, labels);
    if (showsX) {
      this.drawXAxis(spec, plot, x, line, gap);
    }
    const marks = svg(document, "g", { class: "spar-chart-marks" });
    spec.series.forEach((_, series) => {
      const bands = seriesPoints(spec, series, "area", x, y).filter((point) => isRange(point.mark)).map((point) => ({ ...point, y0: y(Number(point.mark.y0)) }));
      if (bands.length > 0) {
        const group = svg(document, "g", { class: `spar-chart-series-${series % 6 + 1}` });
        group.append(svg(document, "path", { class: "spar-chart-area spar-chart-band", d: bandPath(bands) }));
        marks.append(group);
      }
    });
    const spans = barSpans(spec);
    const slot = (series) => spec.bars === "grouped" ? [series, spec.series.length] : [0, 1];
    spec.series.forEach((_, series) => {
      const group = svg(document, "g", { class: `spar-chart-series-${series % 6 + 1}` });
      for (const bar of seriesPoints(spec, series, "bar", x, y)) {
        const [start, end] = spans.get(bar.mark) ?? [0, 0];
        group.append(svg(document, "rect", { class: "spar-chart-bar", ...barRect(bar.x, x.band, ...slot(series), y(end), y(start)) }));
      }
      const areas = seriesPoints(spec, series, "area", x, y).filter((point) => !isRange(point.mark));
      if (areas.length > 0) {
        group.append(svg(document, "path", { class: "spar-chart-area", d: areaPath(areas, baseline) }));
        group.append(svg(document, "path", { class: "spar-chart-line", d: linePath(areas), "stroke-dasharray": dash(series) }));
      }
      const lines = seriesPoints(spec, series, "line", x, y);
      if (lines.length > 0) {
        group.append(svg(document, "path", { class: "spar-chart-line", d: linePath(lines), "stroke-dasharray": dash(series) }));
        for (const point of isSparkline(spec) ? [] : lines) {
          group.append(svg(document, "circle", { class: "spar-chart-point", cx: point.x, cy: point.y }));
        }
      }
      marks.append(group);
    });
    this.svgElement.append(marks);
    for (const rule of rules.placed) {
      const at = Math.round(rule.x) + 0.5;
      rules.group.append(svg(document, "line", { class: "spar-chart-rule", x1: at, x2: at, y1: rule.row * line, y2: plot.top + plot.height }));
    }
    this.svgElement.append(rules.group);
    if (showsX) {
      this.svgElement.append(svg(document, "line", { class: "spar-chart-axis", x1: plot.left, x2: plot.left + plot.width, y1: Math.round(baseline) + 0.5, y2: Math.round(baseline) + 0.5 }));
    }
    if (this.reading >= 0) {
      this.showIndex(this.reading);
    }
  }
  /**
   * Draws horizontal bars: the categories down the left, each a band of the plot's height, and
   * the values along the bottom, with gridlines up from their ticks.
   */
  drawHorizontal(width, height) {
    const spec = this.parsed;
    const document = this.ownerDocument;
    const showsCategories = spec.x.hidden !== true;
    const showsValues = spec.y.hidden !== true;
    const [gap, margin, line] = ["--spar-space-2", "--spar-space-3", "--spar-line-height-caption"].map((name) => this.token(name));
    const edge = Math.ceil(this.token("--spar-chart-line-width") / 2 + this.token("--spar-chart-point-radius"));
    const ticks = showsValues ? yTicks(spec) : [];
    const [low, high] = showsValues ? [ticks[0] ?? 0, ticks[ticks.length - 1] ?? 1] : dataRange(spec);
    const categories = xValues(spec);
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
    const lastHalf = Math.ceil((valueLabels[valueLabels.length - 1]?.getComputedTextLength?.() ?? 0) / 2);
    const plot = { left: showsCategories ? Math.ceil(labelWidth) + margin : edge, top: showsValues ? gap : edge, width: 0, height: 0 };
    plot.width = Math.max(1, width - plot.left - (showsValues ? Math.max(margin, lastHalf) : edge));
    plot.height = Math.max(1, height - plot.top - (showsValues ? line + margin : edge));
    const proportion = isProportion(spec);
    if (proportion) {
      Object.assign(plot, { left: 0, top: 0, width, height });
    }
    const value = linear([low, high], [plot.left, plot.left + plot.width]);
    const band = plot.height / Math.max(1, categories.length);
    const order = new Map(categories.map((category, index) => [String(category), index]));
    const across = { band, center: (category) => plot.top + band * ((order.get(String(category)) ?? 0) + 0.5) };
    this.drawn = { plot, x: across, y: value, horizontal: true };
    const grid = svg(document, "g", { class: "spar-chart-grid" });
    ticks.forEach((tick, index) => {
      const at = Math.round(value(tick)) + 0.5;
      grid.append(svg(document, "line", { x1: at, x2: at, y1: plot.top, y2: plot.top + plot.height }));
      valueLabels[index]?.setAttribute("x", String(at));
      valueLabels[index]?.setAttribute("y", String(plot.top + plot.height + gap));
    });
    this.svgElement.insertBefore(grid, labels);
    const every = Math.max(1, Math.ceil(line / Math.max(1, band)));
    categoryLabels.forEach((text, index) => {
      if (index % every !== 0) {
        text.remove();
        return;
      }
      text.setAttribute("x", String(plot.left - gap));
      text.setAttribute("y", String(across.center(categories[index] ?? "")));
    });
    const marks = svg(document, "g", { class: "spar-chart-marks" });
    const spans = barSpans(spec);
    spec.series.forEach((_, series) => {
      const group = svg(document, "g", { class: `spar-chart-series-${series % 6 + 1}` });
      for (const mark of spec.marks) {
        if (mark.series !== series || mark.type !== "bar") {
          continue;
        }
        const [start, end] = spans.get(mark) ?? [0, 0];
        const [index, count] = spec.bars === "grouped" ? [series, spec.series.length] : [0, 1];
        const upright = proportion ? { x: plot.top, y: Math.min(value(start), value(end)), width: plot.height, height: Math.abs(value(end) - value(start)) } : barRect(across.center(mark.x), band, index, count, value(end), value(start));
        group.append(svg(document, "rect", { class: "spar-chart-bar", x: upright.y, y: upright.x, width: upright.height, height: upright.width }));
      }
      marks.append(group);
    });
    this.svgElement.append(marks);
    if (showsCategories) {
      const zero = Math.round(value(Math.min(Math.max(0, low), high))) + 0.5;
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
  layOutRules(spec, plot, x, width, line) {
    const document = this.ownerDocument;
    const group = svg(document, "g", { class: "spar-chart-rules" });
    this.svgElement.append(group);
    const space = this.token("--spar-space-1");
    const labels = spec.marks.filter(isRule).map((rule) => {
      const text = svg(document, "text", { class: "spar-chart-rule-label", "dominant-baseline": "hanging" });
      text.textContent = rule.text ?? "";
      group.append(text);
      return { text, center: x.center(rule.x), length: text.getComputedTextLength?.() ?? 0, row: 0, start: 0, end: 0 };
    });
    const spans = (label, after) => after ? [label.center + space, label.center + space + label.length] : [label.center - space - label.length, label.center - space];
    const placed = [];
    const fits = (label, row, [start, end]) => placed.every((other) => {
      if (other.row === row) {
        return end + space * 2 <= other.start || start >= other.end + space * 2;
      }
      const clear = (center, from, to) => center < from - space || center > to + space;
      return other.row < row ? clear(other.center, start, end) : clear(label.center, other.start, other.end);
    });
    let rows = 0;
    for (const label of [...labels].sort((a, b) => a.center - b.center)) {
      const sides = label.center + space + label.length <= width ? [true, false] : [false, true];
      let choice;
      for (let row = 0; row <= rows && choice === void 0; row += 1) {
        const after = sides.find((side) => (side || spans(label, side)[0] >= 0) && fits(label, row, spans(label, side)));
        if (after !== void 0) {
          choice = { row, after };
        }
      }
      choice ??= { row: rows, after: sides[0] };
      [label.start, label.end] = spans(label, choice.after);
      label.row = choice.row;
      rows = Math.max(rows, choice.row + 1);
      placed.push(label);
      label.text.setAttribute("x", String(choice.after ? label.start : label.end));
      label.text.setAttribute("y", String(choice.row * line));
      label.text.setAttribute("text-anchor", choice.after ? "start" : "end");
    }
    return { group, placed: labels.map((label) => ({ x: label.center, row: label.row })), rows };
  }
  /**
   * How far the first and last x labels reach past the ends of the plot, which are centered on
   * their ticks: half of each, for a numeric or date axis. A category's label is in its band.
   */
  xLabelOverhang(spec, labels) {
    const { positions, unit } = xTicks(spec);
    if (spec.x.kind === "category" || spec.marks.some((mark) => mark.type === "bar") || positions.length === 0) {
      return [0, 0];
    }
    const label = xFormatter(spec, this.locale, unit);
    const [first, last] = [positions[0], positions[positions.length - 1]].map((position) => {
      const text = svg(this.ownerDocument, "text", { class: "spar-chart-tick" });
      text.textContent = label(position);
      labels.append(text);
      const width = text.getComputedTextLength?.() ?? 0;
      text.remove();
      return Math.ceil(width / 2);
    });
    return [first, last];
  }
  drawXAxis(spec, plot, x, line, gap) {
    const document = this.ownerDocument;
    const group = svg(document, "g", { class: "spar-chart-ticks" });
    const { positions, unit } = xTicks(spec);
    const label = xFormatter(spec, this.locale, unit);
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
  showAt(pixel) {
    if (this.drawn === void 0) {
      return;
    }
    const value = nearestX(this.parsed, this.drawn.x, pixel);
    const index = xValues(this.parsed).findIndex((each) => String(each) === String(value));
    this.showIndex(index);
  }
  /** Shows the tooltip at an x position: its label and each series' value there. */
  showIndex(index) {
    const spec = this.parsed;
    const values = xValues(spec);
    const position = values[index];
    if (this.drawn === void 0 || position === void 0) {
      this.hideTooltip();
      return "";
    }
    const document = this.ownerDocument;
    const row = tableRows(spec)[index];
    const format = valueFormatter(spec, this.locale);
    const unit = spec.x.kind === "date" ? dateTicks(Number(values[0]), Number(values[values.length - 1])).unit : "day";
    const heading = xFormatter(spec, this.locale, unit === "year" || unit === "month" ? unit : "day")(position);
    const lines = [];
    const title = document.createElement("div");
    title.className = "spar-chart-tooltip-title";
    title.textContent = heading;
    const columns = tableColumns(spec);
    const items = (row?.values ?? []).flatMap((value, index2) => {
      const column = columns[index2];
      if (value === null || column === void 0) {
        return [];
      }
      const name = column.heading;
      const shown = column.value === "text" ? value : format(value);
      lines.push(`${name} ${shown}`);
      const item = document.createElement("div");
      item.className = `spar-chart-tooltip-item ${column.series === void 0 ? "spar-chart-tooltip-rule" : `spar-chart-series-${column.series % 6 + 1}`}`;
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
      const tooltipHeight = this.tooltip.offsetHeight;
      const below = center + x.band / 2;
      const top = below + tooltipHeight > plot.top + plot.height + offset ? center - x.band / 2 - tooltipHeight : below;
      this.tooltip.style.left = `${plot.left}px`;
      this.tooltip.style.top = `${Math.max(0, top)}px`;
      this.svgElement.append(svg(document, "line", { class: "spar-chart-guide", x1: plot.left, x2: plot.left + plot.width, y1: center, y2: center }));
      return `${heading}: ${lines.join(", ")}`;
    }
    const tooltipWidth = this.tooltip.offsetWidth;
    const left = center + offset + tooltipWidth > plot.left + plot.width ? center - offset - tooltipWidth : center + offset;
    this.tooltip.style.left = `${Math.max(0, left)}px`;
    this.tooltip.style.top = `${plot.top}px`;
    this.svgElement.append(svg(document, "line", { class: "spar-chart-guide", x1: center, x2: center, y1: plot.top, y2: plot.top + plot.height }));
    return `${heading}: ${lines.join(", ")}`;
  }
  hideTooltip() {
    this.tooltip.hidden = true;
    this.svgElement.querySelector(".spar-chart-guide")?.remove();
  }
  onKey(event) {
    const count = xValues(this.parsed).length;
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
};
customElements.define("spar-charts-chart", Chart);
function xTicks(spec) {
  if (spec.x.kind === "category" || spec.marks.some((mark) => mark.type === "bar")) {
    return { positions: xValues(spec), unit: "day" };
  }
  const values = xValues(spec).map(Number);
  const [low, high] = [Math.min(...values), Math.max(...values)];
  if (spec.x.kind === "date") {
    const dates = dateTicks(low, high);
    return { positions: dates.ticks, unit: dates.unit };
  }
  return { positions: niceTicks(low, high).filter((tick) => tick >= low && tick <= high), unit: "day" };
}
function isSparkline(spec) {
  return spec.x.hidden === true && spec.y.hidden === true;
}
function dataRange(spec) {
  const values = extentValues(spec);
  if (includesZero(spec)) {
    values.push(0);
  }
  const low = Math.min(...values);
  const high = Math.max(...values);
  return low === high ? [low - 1, high + 1] : [low, high];
}
function isProportion(spec) {
  return spec.orientation === "horizontal" && isSparkline(spec) && xValues(spec).length === 1;
}
