// src/charts/geometry.ts
function isRule(mark) {
  return mark.type === "rule";
}
function isRange(mark) {
  return mark.y0 !== void 0;
}
function isLog(spec) {
  return spec.y.scale === "log";
}
function xDomain(spec) {
  const domain = spec.x.domain;
  if (spec.x.kind === "category" || domain === void 0 || !Number.isFinite(domain[0]) || !Number.isFinite(domain[1])) {
    return void 0;
  }
  return domain[0] <= domain[1] ? [domain[0], domain[1]] : [domain[1], domain[0]];
}
function visibleMarks(spec) {
  const domain = xDomain(spec);
  return domain === void 0 ? spec.marks : spec.marks.filter((mark) => Number(mark.x) >= domain[0] && Number(mark.x) <= domain[1]);
}
function extent(values) {
  let low = Infinity;
  let high = -Infinity;
  for (const value of values) {
    if (value < low) low = value;
    if (value > high) high = value;
  }
  return [low, high];
}
function xValues(spec) {
  const seen = /* @__PURE__ */ new Map();
  for (const mark of visibleMarks(spec)) {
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
  const first = Math.floor(low / step + 1e-9);
  const last = Math.ceil(high / step - 1e-9);
  const ticks = [];
  for (let multiple = first; multiple <= last; multiple += 1) {
    ticks.push(multiple === 0 ? 0 : Number((multiple * step).toPrecision(12)));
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
function isBanded(spec) {
  return spec.x.kind === "category" || spec.marks.some((mark) => mark.type === "bar");
}
function extentValues(spec) {
  const spans = barSpans(spec);
  const domain = xDomain(spec);
  const inside = new Set(visibleMarks(spec));
  const values = spec.marks.filter((mark) => !isRule(mark) && inside.has(mark)).flatMap((mark) => spans.get(mark) ?? (mark.y0 === void 0 ? [Number(mark.y)] : [Number(mark.y0), Number(mark.y)]));
  if (domain !== void 0 && !isBanded(spec)) {
    for (const type of ["line", "area"]) {
      spec.series.forEach((_, series) => {
        for (const point of seriesData(spec, series, type)) {
          if (point.edge === true) {
            values.push(point.y);
            if (point.y0 !== void 0) values.push(point.y0);
          }
        }
      });
    }
  }
  return values.filter(Number.isFinite);
}
function includesZero(spec) {
  return !isLog(spec) && spec.marks.some((mark) => (mark.type === "bar" || mark.type === "area") && !isRange(mark));
}
function yDomain(spec) {
  const domain = spec.y.domain;
  if (domain === void 0 || !Number.isFinite(domain[0]) || !Number.isFinite(domain[1])) {
    return void 0;
  }
  const [low, high] = domain[0] <= domain[1] ? domain : [domain[1], domain[0]];
  return isLog(spec) && low <= 0 ? void 0 : [low, high];
}
function logAxis(low, high, height = 0, gap = 0, fixed = false) {
  const first = Math.floor(Math.log10(low) + 1e-12);
  let last = Math.ceil(Math.log10(high) - 1e-12);
  if (last <= first) {
    last = first + 1;
  }
  const domain = fixed ? low === high ? [low, low * 10] : [low, high] : [Number(`1e${first}`), Number(`1e${last}`)];
  const room = height / Math.max(1e-9, Math.log10(domain[1] / domain[0]));
  const mantissas = room * Math.log10(2) >= gap ? [1, 2, 5] : [1];
  const every = mantissas.length === 1 && room > 0 ? Math.max(1, Math.ceil(gap / room)) : 1;
  const ticks = [];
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
function yAxis(spec, height = 0, gap = 0) {
  const values = extentValues(spec);
  const fixed = yDomain(spec);
  if (isLog(spec)) {
    const [low2, high2] = fixed ?? extent(values.filter((value) => value > 0));
    return Number.isFinite(low2) ? logAxis(low2, high2, height, gap, fixed !== void 0) : logAxis(1, 10, height, gap);
  }
  if (fixed !== void 0) {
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
function dataDomain(spec) {
  const fixed = yDomain(spec);
  if (fixed !== void 0) {
    return fixed;
  }
  const values = extentValues(spec);
  if (isLog(spec)) {
    const [low2, high2] = extent(values.filter((value) => value > 0));
    if (!Number.isFinite(low2)) return [1, 10];
    return low2 === high2 ? [low2 / 10, high2 * 10] : [low2, high2];
  }
  if (includesZero(spec)) {
    values.push(0);
  }
  const [low, high] = extent(values);
  return low === high ? [low - 1, high + 1] : [low, high];
}
function linear(domain, range) {
  const [d0, d1] = domain;
  const [r0, r1] = range;
  const span = d1 - d0 || 1;
  return (value) => r0 + (value - d0) / span * (r1 - r0);
}
function valueScale(domain, range, log) {
  if (!log) {
    return linear(domain, range);
  }
  const [d0, d1] = [Math.log10(domain[0]), Math.log10(domain[1])];
  const [r0, r1] = range;
  const span = d1 - d0 || 1;
  return (value) => value > 0 ? r0 + (Math.log10(value) - d0) / span * (r1 - r0) : NaN;
}
function xScale(spec, plot) {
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
function seriesData(spec, series, type) {
  const numeric = spec.x.kind !== "category";
  const order = numeric ? void 0 : new Map(xValues(spec).map((value, index) => [String(value), index]));
  const points = spec.marks.filter((mark) => mark.series === series && mark.type === type).map((mark) => ({
    x: order === void 0 ? Number(mark.x) : order.get(String(mark.x)) ?? 0,
    y: Number(mark.y),
    ...mark.y0 === void 0 ? {} : { y0: Number(mark.y0) },
    mark
  })).sort((a, b) => a.x - b.x);
  const domain = xDomain(spec);
  if (domain === void 0) {
    return points;
  }
  if (isBanded(spec)) {
    return points.filter((point) => point.x >= domain[0] && point.x <= domain[1]);
  }
  const log = isLog(spec);
  const clipped = [];
  const meet = (from, to, at) => {
    const t = (at - from.x) / (to.x - from.x);
    const between = (a, b) => {
      if (!(Number.isFinite(a) && Number.isFinite(b))) return void 0;
      if (!log) return a + t * (b - a);
      return a > 0 && b > 0 ? 10 ** (Math.log10(a) + t * (Math.log10(b) - Math.log10(a))) : void 0;
    };
    const y = between(from.y, to.y);
    const y0 = from.y0 === void 0 || to.y0 === void 0 ? void 0 : between(from.y0, to.y0);
    if (y === void 0 || from.y0 !== void 0 && y0 === void 0) {
      return void 0;
    }
    return { x: at, y, ...y0 === void 0 ? {} : { y0 }, mark: { ...from.mark, x: at, y: String(y), ...y0 === void 0 ? {} : { y0: String(y0) } }, edge: true };
  };
  points.forEach((point, index) => {
    const before = points[index - 1];
    if (before !== void 0 && before.x < point.x) {
      for (const at of domain) {
        if (before.x < at && point.x > at) {
          const edge = meet(before, point, at);
          if (edge !== void 0) clipped.push(edge);
        }
      }
    }
    if (point.x >= domain[0] && point.x <= domain[1]) {
      clipped.push(point);
    }
  });
  return clipped;
}
function seriesPoints(spec, series, type, x, y) {
  return seriesData(spec, series, type).map((point) => ({
    x: x.center(point.mark.x),
    y: y(point.y),
    ...point.y0 === void 0 ? {} : { y0: y(point.y0) },
    mark: point.mark,
    ...point.edge === true ? { edge: true } : {}
  }));
}
function decimate(points, left, width) {
  const out = [];
  let start = 0;
  const flush = (end) => {
    if (end - start <= width) {
      for (let index = start; index < end; index += 1) out.push(points[index]);
      return;
    }
    let column = NaN;
    let kept = [];
    const emit = () => {
      for (const index of [...new Set(kept)].sort((a, b) => a - b)) out.push(points[index]);
      kept = [];
    };
    let [lowest, highest, lowest0, highest0, first] = [0, 0, 0, 0, 0];
    for (let index = start; index < end; index += 1) {
      const point = points[index];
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
      if (point.y < points[lowest].y) lowest = index;
      if (point.y > points[highest].y) highest = index;
      if (point.y0 !== void 0) {
        if (point.y0 < (points[lowest0].y0 ?? Infinity)) lowest0 = index;
        if (point.y0 > (points[highest0].y0 ?? -Infinity)) highest0 = index;
      }
    }
    kept.push(first, lowest, highest, lowest0, highest0, end - 1);
    emit();
  };
  for (let index = 0; index < points.length; index += 1) {
    if (!Number.isFinite(points[index].y) || points[index].y0 !== void 0 && !Number.isFinite(points[index].y0)) {
      flush(index);
      out.push(points[index]);
      start = index + 1;
    }
  }
  flush(points.length);
  return out;
}
function runsOf(points) {
  const runs = [];
  let run = [];
  for (const point of points) {
    if (Number.isFinite(point.y) && Number.isFinite(point.x) && (point.y0 === void 0 || Number.isFinite(point.y0))) {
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
function linePath(points) {
  return runsOf(points).map((run) => run.map((point, index) => `${index === 0 ? "M" : "L"}${round(point.x)},${round(point.y)}`).join("")).join("");
}
function bandPath(points) {
  return runsOf(points).map((run) => `${linePath(run)}${[...run].reverse().map((point) => `L${round(point.x)},${round(point.y0)}`).join("")}Z`).join("");
}
function areaPath(points, baseline) {
  return runsOf(points).map((run) => {
    const first = run[0];
    const last = run[run.length - 1];
    return `${linePath(run)}L${round(last.x)},${round(baseline)}L${round(first.x)},${round(baseline)}Z`;
  }).join("");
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
function nearestX(spec, x, pixel, values = xValues(spec)) {
  let best;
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
function dash(series) {
  return ["", "6 3", "2 3", "8 3 2 3", "1 3", "10 4"][series % 6] ?? "";
}
function columnKey(spec, mark) {
  return isRule(mark) ? JSON.stringify(["rule", mark.label ?? ""]) : JSON.stringify([mark.series, mark.label0 ?? null, mark.label ?? spec.y.label]);
}
function tableColumns(spec) {
  const found = [];
  const keys = /* @__PURE__ */ new Set();
  for (const mark of visibleMarks(spec)) {
    const key = columnKey(spec, mark);
    if (keys.has(key)) {
      continue;
    }
    keys.add(key);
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
  const marksAt = /* @__PURE__ */ new Map();
  for (const mark of visibleMarks(spec)) {
    const at = String(mark.x);
    let byColumn = marksAt.get(at);
    if (byColumn === void 0) {
      byColumn = /* @__PURE__ */ new Map();
      marksAt.set(at, byColumn);
    }
    const key = columnKey(spec, mark);
    const list = byColumn.get(key);
    if (list === void 0) {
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
        return marks.length === 0 ? null : marks.map((mark2) => mark2.text ?? "").join("; ");
      }
      const mark = marks[0];
      return (column.value === "y0" ? mark?.y0 : mark?.y) ?? null;
    })
  }));
}
var TABLE_ROW_LIMIT = 500;
function sampleRows(rows, columns, limit = TABLE_ROW_LIMIT) {
  const count = rows.length;
  if (count <= limit) {
    return void 0;
  }
  const kept = /* @__PURE__ */ new Set([0, count - 1]);
  columns.forEach((column, position) => {
    if (column.value === "text") {
      return;
    }
    let [lowest, highest] = [-1, -1];
    rows.forEach((row, index) => {
      const value = Number(row.values[position]);
      if (row.values[position] === null || row.values[position] === void 0 || !Number.isFinite(value)) {
        return;
      }
      if (lowest < 0 || value < Number(rows[lowest].values[position])) lowest = index;
      if (highest < 0 || value > Number(rows[highest].values[position])) highest = index;
    });
    if (lowest >= 0) kept.add(lowest);
    if (highest >= 0) kept.add(highest);
  });
  let picks = limit;
  let chosen = kept;
  for (; picks >= 2; picks -= 1) {
    chosen = new Set(kept);
    for (let pick = 0; pick < picks; pick += 1) {
      chosen.add(Math.round(pick * (count - 1) / (picks - 1)));
    }
    if (chosen.size <= limit) {
      break;
    }
  }
  return [...chosen].sort((a, b) => a - b);
}
function round(value) {
  return Math.round(value * 100) / 100;
}
function layOutRuleLabels(rules, space, width, maxRows) {
  const placements = rules.map(() => ({ row: -1, after: true, start: 0, end: 0 }));
  const spans = (rule, after) => after ? [rule.center + space, rule.center + space + rule.length] : [rule.center - space - rule.length, rule.center - space];
  const inside = (rule, after) => after ? spans(rule, after)[1] <= width : spans(rule, after)[0] >= 0;
  const placed = [];
  const fits = (index, row, [start, end]) => placed.every((other) => {
    const [here, there] = [rules[index], rules[other]];
    const at = placements[other];
    if (at.row === row) {
      return end + space * 2 <= at.start || start >= at.end + space * 2;
    }
    const clear = (center, from, to) => center < from - space || center > to + space;
    return at.row < row ? !there.blocks || clear(there.center, start, end) : !here.blocks || clear(here.center, at.start, at.end);
  });
  let rows = 0;
  const order = rules.map((_, index) => index).filter((index) => rules[index].labelled).sort((a, b) => rules[a].center - rules[b].center);
  for (const index of order) {
    const rule = rules[index];
    const sides = rule.center + space + rule.length <= width ? [true, false] : [false, true];
    let choice;
    for (let row = 0; row <= rows && row < maxRows && choice === void 0; row += 1) {
      const after = sides.find((side) => inside(rule, side) && fits(index, row, spans(rule, side)));
      if (after !== void 0) {
        choice = { row, after };
      }
    }
    const room = sides.find((side) => inside(rule, side));
    if (choice === void 0 && rows < maxRows && room !== void 0) {
      choice = { row: rows, after: room };
    }
    if (choice === void 0) {
      continue;
    }
    const [start, end] = spans(rule, choice.after);
    placements[index] = { row: choice.row, after: choice.after, start, end };
    rows = Math.max(rows, choice.row + 1);
    placed.push(index);
  }
  return { placements, rows };
}

// src/charts/format.ts
function formatOf(spec, axis) {
  return axis === "x" ? spec.xFormat : spec.format;
}
function needsScientific(value) {
  const magnitude = Math.abs(value);
  return Number.isFinite(value) && magnitude !== 0 && (magnitude < 1e-3 || magnitude >= 1e6);
}
var SUPERSCRIPT = { "-": "\u207B", "0": "\u2070", "1": "\xB9", "2": "\xB2", "3": "\xB3", "4": "\u2074", "5": "\u2075", "6": "\u2076", "7": "\u2077", "8": "\u2078", "9": "\u2079" };
function scientificFormatter(locale) {
  const mantissa = new Intl.NumberFormat(locale, { numberingSystem: "latn", maximumSignificantDigits: 6 });
  const zero = new Intl.NumberFormat(locale, { numberingSystem: "latn" });
  return (input) => {
    const value = Number(input);
    if (value === 0 || !Number.isFinite(value)) {
      return zero.format(Number.isFinite(value) ? 0 : value);
    }
    const [digits, power] = value.toExponential().split("e");
    let [lead, exponent] = [Number(digits), Number(power)];
    if (Math.abs(Number(lead.toPrecision(6))) >= 10) {
      lead = Math.sign(lead);
      exponent += 1;
    }
    return `${mantissa.format(lead)}\xD710${[...String(exponent)].map((character) => SUPERSCRIPT[character] ?? character).join("")}`;
  };
}
function logTickFormatter(locale) {
  const scientific = scientificFormatter(locale);
  const plain = new Intl.NumberFormat(locale, { numberingSystem: "latn", maximumFractionDigits: 20 });
  return (value) => {
    if (!needsScientific(value)) {
      return plain.format(value);
    }
    const text = scientific(value);
    const [lead, power] = text.split("\xD710");
    return lead === "1" ? `10${power}` : text;
  };
}
var MAX_FRACTION_DIGITS = 10;
var warned = /* @__PURE__ */ new Set();
function warnOnce(message) {
  if (!warned.has(message)) {
    warned.add(message);
    console.warn(`[Spar] warning: ${message}`);
  }
}
function currencyFractionDigits(spec, axis = "y") {
  const format = formatOf(spec, axis);
  const digits = format?.fractionDigits;
  if (format?.style !== "currency" || digits === void 0 || digits === null) {
    return void 0;
  }
  if (!Number.isInteger(digits) || digits < 0 || digits > MAX_FRACTION_DIGITS) {
    warnOnce(`a chart's currency fractionDigits is ${String(digits)}, not a whole number from 0 to ${MAX_FRACTION_DIGITS}; using the currency's own`);
    return void 0;
  }
  return digits;
}
function valueFormatter(spec, locale, axis = "y") {
  const style = formatOf(spec, axis)?.style ?? "number";
  const digits = currencyFractionDigits(spec, axis);
  const scientific = scientificFormatter(locale);
  const format = new Intl.NumberFormat(locale, {
    numberingSystem: "latn",
    ...style === "currency" ? {
      style: "currency",
      currency: formatOf(spec, axis)?.currency ?? "USD",
      ...digits === void 0 ? {} : { minimumFractionDigits: digits, maximumFractionDigits: digits }
    } : style === "percent" ? { style: "percent", maximumFractionDigits: 2 } : { maximumFractionDigits: 6 }
  });
  return (value) => style === "scientific" || style === "number" && needsScientific(Number(value)) ? scientific(value) : format.format(value);
}
function tickFormatter(spec, locale, ticks, axis = "y") {
  const style = formatOf(spec, axis)?.style ?? "number";
  if (style === "number" && axis === "y" && isLog(spec)) {
    return logTickFormatter(locale);
  }
  if (style === "scientific" || style === "number" && ticks.some(needsScientific)) {
    return scientificFormatter(locale);
  }
  let step = Infinity;
  for (let index = 1; index < ticks.length; index += 1) {
    const gap = Math.abs((ticks[index] ?? 0) - (ticks[index - 1] ?? 0));
    if (gap > 0 && gap < step) step = gap;
  }
  if (!Number.isFinite(step)) step = 1;
  const scaled = style === "percent" ? step * 100 : step;
  const decimals = scaled >= 1 || scaled === 0 ? 0 : Math.min(6, Math.ceil(-Math.log10(scaled)));
  const digits = currencyFractionDigits(spec, axis);
  const format = new Intl.NumberFormat(locale, {
    numberingSystem: "latn",
    minimumFractionDigits: 0,
    // A currency set to show some digits never shows more on its axis, however fine the ticks.
    maximumFractionDigits: digits ?? decimals,
    ...style === "currency" ? { style: "currency", currency: formatOf(spec, axis)?.currency ?? "USD" } : style === "percent" ? { style: "percent" } : {}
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
  if (spec.x.kind === "number" && spec.xFormat !== void 0) {
    return valueFormatter(spec, locale, "x");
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
function xTickFormatter(spec, locale, positions, unit = "day") {
  if (spec.x.kind === "number" && spec.xFormat !== void 0) {
    const ticks = tickFormatter(spec, locale, positions.map(Number), "x");
    return (value) => ticks(Number(value));
  }
  return xFormatter(spec, locale, unit);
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
  /** The x positions and every row of the data, worked out once for the pointer and the keyboard, which read them as they move. */
  xs = [];
  rows = [];
  /** The x position the keyboard is reading, by index. */
  reading = -1;
  frameRequested = false;
  /** The id of the clip a fixed y domain cuts the marks with. */
  clipID;
  resizeObserver;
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
    this.xs = xValues(spec);
    this.rows = tableRows(spec);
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
    const sample = sampleRows(this.rows, columns);
    if (sample !== void 0) {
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
      cell.classList.toggle("spar-chart-table-text", index > 0 && columns[index - 1]?.value === "text");
      headRow.append(cell);
    }
    head.append(headRow);
    const body = document.createElement("tbody");
    for (const row of sample === void 0 ? this.rows : sample.map((index) => this.rows[index])) {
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
    const [gap, margin, line] = ["--spar-space-2", "--spar-space-3", "--spar-line-height-caption"].map((name) => this.token(name));
    const showsX = spec.x.hidden !== true;
    const showsY = spec.y.hidden !== true;
    const axis = yAxis(spec, height - line * 2 - margin, line * 1.5);
    const ticks = showsY ? axis.ticks : [];
    const tickText = tickFormatter(spec, this.locale, axis.ticks);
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
    const edge = Math.ceil(this.token("--spar-chart-line-width") / 2 + this.token("--spar-chart-point-radius"));
    const titleSize = line + gap;
    const titleY = showsY && spec.y.titled === true;
    const titleX = showsX && spec.x.titled === true;
    const [firstHalf, lastHalf] = showsX ? this.xLabelOverhang(spec, labels) : [0, 0];
    const plot = {
      left: Math.max(showsY ? Math.ceil(labelWidth) + margin : edge, firstHalf) + (titleY ? titleSize : 0),
      top: showsY ? gap : edge,
      width: 0,
      height: 0
    };
    plot.width = Math.max(1, width - plot.left - (showsX ? Math.max(margin, lastHalf) : edge));
    const x = xScale(spec, plot);
    const below = (showsX ? line + margin : edge) + (titleX ? titleSize : 0);
    const maxRows = Math.max(0, Math.floor((height / 2 - plot.top - below) / line));
    const rules = this.layOutRules(spec, x, width, line, maxRows);
    plot.top += rules.rows * line;
    plot.height = Math.max(1, height - plot.top - (showsX ? line + margin : edge) - (titleX ? titleSize : 0));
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
    if (yDomain(spec) !== void 0) {
      this.clip(marks, plot.left - edge, plot.top - edge, plot.width + edge * 2, plot.height + edge * 2);
    }
    spec.series.forEach((_, series) => {
      const bands = decimate(
        seriesPoints(spec, series, "area", x, y).filter((point) => isRange(point.mark)),
        plot.left,
        plot.width
      ).map((point) => ({ ...point, y0: point.y0 ?? NaN }));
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
        const [top, bottom] = [y(end), Number.isFinite(y(start)) ? y(start) : baseline];
        if (Number.isFinite(top)) {
          group.append(svg(document, "rect", { class: "spar-chart-bar", ...barRect(bar.x, x.band, ...slot(series), top, bottom) }));
        }
      }
      const areas = decimate(
        seriesPoints(spec, series, "area", x, y).filter((point) => !isRange(point.mark)),
        plot.left,
        plot.width
      );
      if (areas.length > 0) {
        group.append(svg(document, "path", { class: "spar-chart-area", d: areaPath(areas, baseline) }));
        group.append(svg(document, "path", { class: "spar-chart-line", d: linePath(areas), "stroke-dasharray": dash(series) }));
      }
      const lines = decimate(seriesPoints(spec, series, "line", x, y), plot.left, plot.width);
      if (lines.length > 0) {
        const styled = lines.find((point) => point.mark.dash !== void 0 || point.mark.width !== void 0)?.mark;
        const path = svg(document, "path", { class: "spar-chart-line", d: linePath(lines), "stroke-dasharray": styled?.dash === void 0 ? dash(series) : styled.dash.join(" ") });
        if (styled?.width !== void 0) {
          path.style.strokeWidth = `${styled.width}px`;
        }
        group.append(path);
        for (const point of lines) {
          if (point.mark.symbol === void 0 || point.edge === true || !Number.isFinite(point.y)) {
            continue;
          }
          group.append(
            point.mark.symbol === "square" ? svg(document, "rect", { class: "spar-chart-point spar-chart-point-square", x: point.x, y: point.y }) : svg(document, "circle", { class: "spar-chart-point", cx: point.x, cy: point.y })
          );
        }
      }
      marks.append(group);
    });
    this.svgElement.append(marks);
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
  clip(group, left, top, width, height) {
    const clip = svg(this.ownerDocument, "clipPath", { id: this.clipID });
    clip.append(svg(this.ownerDocument, "rect", { x: left, y: top, width, height }));
    this.svgElement.append(clip);
    group.setAttribute("clip-path", `url(#${this.clipID})`);
  }
  /**
   * Draws the titles of the axes that have one: the x axis's under its labels, centered on the
   * plot, and the y axis's beside its labels, turned to read upward, centered on the plot.
   */
  drawTitles(spec, plot, line, below, beside) {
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
  drawHorizontal(width, height) {
    const spec = this.parsed;
    const document = this.ownerDocument;
    const showsCategories = spec.x.hidden !== true;
    const showsValues = spec.y.hidden !== true;
    const [gap, margin, line] = ["--spar-space-2", "--spar-space-3", "--spar-line-height-caption"].map((name) => this.token(name));
    const edge = Math.ceil(this.token("--spar-chart-line-width") / 2 + this.token("--spar-chart-point-radius"));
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
    const lastHalf = Math.ceil((valueLabels[valueLabels.length - 1]?.getComputedTextLength?.() ?? 0) / 2);
    const plot = { left: (showsCategories ? Math.ceil(labelWidth) + margin : edge) + (titleCategories ? titleSize : 0), top: showsValues ? gap : edge, width: 0, height: 0 };
    plot.width = Math.max(1, width - plot.left - (showsValues ? Math.max(margin, lastHalf) : edge));
    plot.height = Math.max(1, height - plot.top - (showsValues ? line + margin : edge) - (titleValues ? titleSize : 0));
    const proportion = isProportion(spec);
    if (proportion) {
      Object.assign(plot, { left: 0, top: 0, width, height });
    }
    const log = isLog(spec);
    const value = valueScale(domain, [plot.left, plot.left + plot.width], log);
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
    this.drawTitles(spec, plot, line, titleValues, titleCategories);
    const marks = svg(document, "g", { class: "spar-chart-marks" });
    if (yDomain(spec) !== void 0) {
      this.clip(marks, plot.left - edge, plot.top - edge, plot.width + edge * 2, plot.height + edge * 2);
    }
    const spans = barSpans(spec);
    const origin = log ? plot.left : NaN;
    spec.series.forEach((_, series) => {
      const group = svg(document, "g", { class: `spar-chart-series-${series % 6 + 1}` });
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
        const upright = proportion ? { x: plot.top, y: Math.min(from, to), width: plot.height, height: Math.abs(to - from) } : barRect(across.center(mark.x), band, index, count, to, from);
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
  layOutRules(spec, x, width, line, maxRows) {
    const document = this.ownerDocument;
    const group = svg(document, "g", { class: "spar-chart-rules" });
    this.svgElement.append(group);
    const space = this.token("--spar-space-1");
    const marks = visibleMarks(spec).filter(isRule);
    const texts = marks.map((rule) => {
      if ((rule.text ?? "") === "") {
        return void 0;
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
        labelled: texts[index] !== void 0,
        // A dim rule's line doesn't keep other labels out of the rows it runs through.
        blocks: rule.style !== "secondary"
      })),
      space,
      width,
      maxRows
    );
    texts.forEach((text, index) => {
      const place = placements[index];
      if (place.row < 0) {
        text?.remove();
        return;
      }
      text?.setAttribute("x", String(place.after ? place.start : place.end));
      text?.setAttribute("y", String(place.row * line));
      text?.setAttribute("text-anchor", place.after ? "start" : "end");
    });
    return { group, placed: marks.map((rule, index) => ({ x: x.center(rule.x), row: placements[index].row, mark: rule })), rows };
  }
  /**
   * How far the first and last x labels reach past the ends of the plot, which are centered on
   * their ticks: half of each, for a numeric or date axis. A category's label is in its band.
   */
  xLabelOverhang(spec, labels) {
    const { positions, unit } = xTicks(spec);
    if (isBanded(spec) || positions.length === 0) {
      return [0, 0];
    }
    const label = xTickFormatter(spec, this.locale, positions, unit);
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
    const label = xTickFormatter(spec, this.locale, positions, unit);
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
    const value = nearestX(this.parsed, this.drawn.x, pixel, this.xs);
    const index = this.xs.findIndex((each) => String(each) === String(value));
    this.showIndex(index);
  }
  /** Shows the tooltip at an x position: its label and each series' value there. */
  showIndex(index) {
    const spec = this.parsed;
    const values = this.xs;
    const position = values[index];
    if (this.drawn === void 0 || position === void 0) {
      this.hideTooltip();
      return "";
    }
    const document = this.ownerDocument;
    const row = this.rows[index];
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
};
customElements.define("spar-charts-chart", Chart);
function xTicks(spec) {
  if (isBanded(spec)) {
    return { positions: xValues(spec), unit: "day" };
  }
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
function isSparkline(spec) {
  return spec.x.hidden === true && spec.y.hidden === true;
}
function ruleClass(rule) {
  return rule.style === void 0 || !/^[a-z]+$/.test(rule.style) ? "spar-chart-rule" : `spar-chart-rule spar-chart-rule-${rule.style}`;
}
function styleStroke(element, mark) {
  if (mark.dash !== void 0 && mark.dash.length > 0) {
    element.setAttribute("stroke-dasharray", mark.dash.join(" "));
  }
  if (mark.width !== void 0) {
    element.style.strokeWidth = `${mark.width}px`;
  }
}
function isProportion(spec) {
  return spec.orientation === "horizontal" && isSparkline(spec) && xValues(spec).length === 1;
}
