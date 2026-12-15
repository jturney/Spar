import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { dateTicks, scientificFormatter, tickFormatter, valueFormatter, xFormatter, xTickFormatter } from "../src/charts/format.ts";
import {
  areaPath,
  bandPath,
  barRect,
  barSpans,
  type ChartSpec,
  dash,
  dataDomain,
  decimate,
  layOutRuleLabels,
  linePath,
  logAxis,
  nearestX,
  niceStep,
  niceTicks,
  sampleRows,
  seriesData,
  seriesPoints,
  tableColumns,
  tableRows,
  unmatchedTableColumns,
  valueScale,
  xScale,
  xValues,
  yAxis,
  yTicks,
} from "../src/charts/geometry.ts";

const spending: ChartSpec = {
  title: "Spending",
  format: { style: "currency", currency: "USD" },
  x: { label: "Month", kind: "category" },
  y: { label: "Spent" },
  series: ["Food", "Rent"],
  marks: [
    { type: "bar", series: 0, x: "Jan", y: "120.10" },
    { type: "bar", series: 1, x: "Jan", y: "900" },
    { type: "bar", series: 0, x: "Feb", y: "95.5" },
    { type: "bar", series: 1, x: "Feb", y: "900" },
    { type: "bar", series: 0, x: "Mar", y: "130" },
  ],
};

const plot = { left: 50, top: 10, width: 300, height: 200 };

describe("chart geometry", () => {
  test("ticks step by 1, 2 or 5 times a power of 10 and cover the data", () => {
    assert.deepEqual(niceTicks(0, 900), [0, 200, 400, 600, 800, 1000]);
    assert.deepEqual(niceTicks(-37, 142), [-50, 0, 50, 100, 150]);
    assert.deepEqual(niceTicks(0.01, 0.087), [0, 0.02, 0.04, 0.06, 0.08, 0.1]);
    assert.deepEqual(niceTicks(5, 5), [0, 1, 2, 3, 4, 5]);
    assert.deepEqual([niceStep(0.3), niceStep(1.5), niceStep(4), niceStep(7)], [0.5, 2, 5, 10]);
  });

  test("a tick crossing zero is exactly zero, never a float residue", () => {
    for (const [low, high] of [[-1.4e-8, 1.0e-8], [-0.3, 0.7], [-1.4e8, 1e8]] as const) {
      const ticks = niceTicks(low, high);
      const step = ticks[ticks.length - 1]! - ticks[ticks.length - 2]!;
      assert.equal(ticks.filter((tick) => Object.is(tick, 0)).length, 1, `${low}..${high} has exactly one 0`);
      assert.deepEqual(ticks.filter((tick) => tick !== 0 && Math.abs(tick) < step / 2), []);
    }
    assert.deepEqual(niceTicks(-1.4e-8, 1.0e-8), [-1.5e-8, -1e-8, -5e-9, 0, 5e-9, 1e-8]);
    assert.deepEqual(niceTicks(-0.3, 0.7), [-0.4, -0.2, 0, 0.2, 0.4, 0.6, 0.8]);
  });

  test("bars and areas start at zero; lines fit their data", () => {
    assert.equal(yTicks(spending)[0], 0);
    const line: ChartSpec = { ...spending, marks: spending.marks.map((mark) => ({ ...mark, type: "line" as const, y: String(Number(mark.y) + 1000) })) };
    assert.ok((yTicks(line)[0] ?? 0) >= 1000);
  });

  test("categories keep their order; numbers and dates are sorted", () => {
    assert.deepEqual(xValues(spending), ["Jan", "Feb", "Mar"]);
    const numbers: ChartSpec = {
      ...spending,
      x: { label: "Year", kind: "number" },
      marks: [
        { type: "line", series: 0, x: 2030, y: "1" },
        { type: "line", series: 0, x: 2026, y: "2" },
      ],
    };
    assert.deepEqual(xValues(numbers), [2026, 2030]);
  });

  test("grouped bars sit side by side in their category's band, from the baseline", () => {
    const x = xScale(spending, plot);
    assert.equal(x.band, 100);
    assert.equal(x.center("Feb"), 200);
    const food = barRect(x.center("Jan"), x.band, 0, 2, 60, 210);
    const rent = barRect(x.center("Jan"), x.band, 1, 2, 20, 210);
    assert.deepEqual(food, { x: 62, y: 60, width: 36, height: 150 });
    assert.deepEqual(rent, { x: 102, y: 20, width: 36, height: 190 });
    // A negative value hangs below the baseline.
    assert.deepEqual(barRect(100, 100, 0, 1, 250, 210), { x: 64, y: 210, width: 72, height: 40 });
  });

  test("bars stack in series order, positives up from zero and negatives down, unless grouped", () => {
    const marks: ChartSpec["marks"] = [
      { type: "bar", series: 1, x: "Jan", y: "30" },
      { type: "bar", series: 0, x: "Jan", y: "10" },
      { type: "bar", series: 2, x: "Jan", y: "-5" },
      { type: "bar", series: 0, x: "Feb", y: "7" },
    ];
    const stacked: ChartSpec = { ...spending, series: ["A", "B", "C"], marks };
    const spans = barSpans(stacked);
    assert.deepEqual(marks.map((mark) => spans.get(mark)), [[10, 40], [0, 10], [0, -5], [0, 7]]);
    // The axis covers the stacks' totals.
    assert.deepEqual(yTicks(stacked), [-10, 0, 10, 20, 30, 40]);

    const grouped = barSpans({ ...stacked, bars: "grouped" });
    assert.deepEqual(marks.map((mark) => grouped.get(mark)), [[0, 30], [0, 10], [0, -5], [0, 7]]);
    assert.deepEqual(yTicks({ ...stacked, bars: "grouped" }), [-10, 0, 10, 20, 30]);
  });

  test("lines and areas pass through their points in order", () => {
    const points = [{ x: 0, y: 10 }, { x: 5.123, y: 20 }];
    assert.equal(linePath(points), "M0,10L5.12,20");
    assert.equal(areaPath(points, 30), "M0,10L5.12,20L5.12,30L0,30Z");
    assert.equal(areaPath([], 30), "");
    const line = seriesPoints(spending, 0, "bar", xScale(spending, plot), (value) => value);
    assert.deepEqual(line.map((point) => point.mark.x), ["Jan", "Feb", "Mar"]);
  });

  test("the pointer reads the nearest x value", () => {
    const x = xScale(spending, plot);
    assert.equal(nearestX(spending, x, 60), "Jan");
    assert.equal(nearestX(spending, x, 251), "Mar");
  });

  test("the table has a row per x value and a column per series, empty where there's none", () => {
    assert.deepEqual(tableRows(spending), [
      { x: "Jan", values: ["120.10", "900"] },
      { x: "Feb", values: ["95.5", "900"] },
      { x: "Mar", values: ["130", null] },
    ]);
  });

  test("a band spans its ranges' ends without reaching to zero, and the table reads both ends", () => {
    const outlook: ChartSpec = {
      x: { label: "Year", kind: "number" },
      y: { label: "High" },
      series: [""],
      marks: [
        { type: "area", series: 0, x: 2030, y: "180", y0: "120", label0: "Low" },
        { type: "line", series: 0, x: 2030, y: "150", label: "Median" },
        { type: "area", series: 0, x: 2040, y: "260", y0: "140", label0: "Low" },
        { type: "line", series: 0, x: 2040, y: "200", label: "Median" },
      ],
    };
    assert.deepEqual(yTicks(outlook), [100, 150, 200, 250, 300]);
    // A plain area still reaches to zero beside it.
    const withArea: ChartSpec = { ...outlook, marks: [...outlook.marks, { type: "area", series: 0, x: 2030, y: "130", label: "Floor" }] };
    assert.equal(yTicks(withArea)[0], 0);
    assert.deepEqual(
      tableColumns(outlook).map((column) => column.heading),
      ["Low", "High", "Median"],
    );
    assert.deepEqual(tableRows(outlook), [
      { x: 2030, values: ["120", "180", "150"] },
      { x: 2040, values: ["140", "260", "200"] },
    ]);
    // Split into series, a series with several columns heads each with its name and their label.
    const split: ChartSpec = {
      ...outlook,
      series: ["Stocks", "Bonds"],
      marks: [...outlook.marks, { type: "line", series: 1, x: 2030, y: "110" }],
    };
    assert.deepEqual(
      tableColumns(split).map((column) => column.heading),
      ["Stocks, Low", "Stocks, High", "Stocks, Median", "Bonds"],
    );
    assert.equal(
      bandPath([
        { x: 0, y: 10, y0: 30 },
        { x: 5, y: 5, y0: 20 },
      ]),
      "M0,10L5,5L5,20L0,30Z",
    );
    assert.equal(bandPath([]), "");
  });

  test("rules widen the x axis, leave the y axis to the data, and read as a column of their labels", () => {
    const events: ChartSpec = {
      x: { label: "Year", kind: "number" },
      y: { label: "Balance" },
      series: [""],
      marks: [
        { type: "rule", x: 2030, label: "Event", text: "Alpha launch" },
        { type: "line", series: 0, x: 2026, y: "100" },
        { type: "line", series: 0, x: 2040, y: "160" },
        { type: "rule", x: 2050, label: "Event", text: "Office moved" },
        { type: "rule", x: 2050, label: "Event", text: "Moved" },
      ],
    };
    assert.deepEqual(xValues(events), [2026, 2030, 2040, 2050]);
    assert.deepEqual(yTicks(events), [100, 120, 140, 160]);
    assert.deepEqual(
      tableColumns(events).map((column) => [column.heading, column.value]),
      [
        ["Balance", "y"],
        ["Event", "text"],
      ],
    );
    assert.deepEqual(tableRows(events), [
      { x: 2026, values: ["100", null] },
      { x: 2030, values: [null, "Alpha launch"] },
      { x: 2040, values: ["160", null] },
      { x: 2050, values: [null, "Office moved; Moved"] },
    ]);
  });

  test("named columns come first in the order given, and the others keep theirs after them", () => {
    const percentiles: ChartSpec = {
      x: { label: "Year", kind: "number" },
      y: { label: "90th percentile" },
      series: [""],
      marks: [2030, 2040].flatMap((year) => [
        { type: "area" as const, series: 0, x: year, y: "180", y0: "120", label0: "10th percentile" },
        { type: "line" as const, series: 0, x: year, y: "150", label: "Median" },
      ]),
    };
    const headings = (spec: ChartSpec) => tableColumns(spec).map((column) => column.heading);
    assert.deepEqual(headings(percentiles), ["10th percentile", "90th percentile", "Median"]);
    const ordered = { ...percentiles, tableColumns: ["10th percentile", "Median", "90th percentile"] };
    assert.deepEqual(headings(ordered), ["10th percentile", "Median", "90th percentile"]);
    // The rows follow the columns.
    assert.deepEqual(tableRows(ordered), [
      { x: 2030, values: ["120", "150", "180"] },
      { x: 2040, values: ["120", "150", "180"] },
    ]);
    assert.deepEqual(unmatchedTableColumns(ordered), []);
    // Naming only some puts those first; the rest keep their order after.
    assert.deepEqual(headings({ ...percentiles, tableColumns: ["Median"] }), ["Median", "10th percentile", "90th percentile"]);
    // A name that is no column's heading is ignored and reported; a repeated name counts once.
    const odd = { ...percentiles, tableColumns: ["Nope", "Median", "Median", "Mean"] };
    assert.deepEqual(headings(odd), ["Median", "10th percentile", "90th percentile"]);
    assert.deepEqual(unmatchedTableColumns(odd), ["Nope", "Mean"]);
    // Without any, nothing changes, and an empty list is the same.
    assert.deepEqual(headings({ ...percentiles, tableColumns: [] }), headings(percentiles));
  });

  test("a heading several columns share takes them all, in their order, and the rules' column can lead", () => {
    const shared: ChartSpec = {
      x: { label: "Year", kind: "number" },
      y: { label: "Balance" },
      series: ["Stocks", "Bonds"],
      marks: [
        { type: "line", series: 0, x: 2030, y: "1" },
        { type: "line", series: 1, x: 2030, y: "2", label: "Stocks" },
        { type: "line", series: 1, x: 2030, y: "3", label: "Balance" },
        { type: "rule", x: 2030, label: "Event", text: "Sold" },
      ],
    };
    const headings = (spec: ChartSpec) => tableColumns(spec).map((column) => column.heading);
    // Series 1 has two columns, so its headings are "Bonds, Stocks" and "Bonds, Balance".
    assert.deepEqual(headings(shared), ["Stocks", "Bonds, Stocks", "Bonds, Balance", "Event"]);
    assert.deepEqual(headings({ ...shared, tableColumns: ["Event", "Stocks"] }), ["Event", "Stocks", "Bonds, Stocks", "Bonds, Balance"]);
    const twins: ChartSpec = {
      ...shared,
      series: ["", ""],
      marks: [
        { type: "line", series: 0, x: 2030, y: "1", label: "Value" },
        { type: "line", series: 1, x: 2030, y: "2", label: "Value" },
        { type: "line", series: 1, x: 2030, y: "3", label: "Other" },
      ],
    };
    assert.deepEqual(headings(twins), ["Value", "Value", "Other"]);
    assert.deepEqual(headings({ ...twins, tableColumns: ["Other", "Value"] }), ["Other", "Value", "Value"]);
    assert.deepEqual(tableRows({ ...twins, tableColumns: ["Other", "Value"] }), [{ x: 2030, values: ["3", "1", "2"] }]);
  });

  test("each series' line has its own dash", () => {
    assert.equal(new Set([0, 1, 2, 3, 4, 5].map(dash)).size, 6);
  });
});

describe("chart formatting", () => {
  test("values are formatted exactly, in the user's locale", () => {
    assert.equal(valueFormatter(spending, "en-US")("120.10"), "$120.10");
    assert.equal(valueFormatter(spending, "de-DE")("1234.5"), "1.234,50 $");
    // Decimal text stays exact: no binary rounding.
    assert.equal(valueFormatter({ ...spending, format: { style: "number" } }, "en-US")("0.1"), "0.1");
    assert.equal(valueFormatter({ ...spending, format: { style: "percent" } }, "en-US")("0.0525"), "5.25%");
  });

  test("ticks show only the decimals their step needs", () => {
    assert.equal(tickFormatter(spending, "en-US", [0, 200])(400), "$400");
    const fractions = { ...spending, format: { style: "number" as const } };
    assert.equal(tickFormatter(fractions, "en-US", [0, 0.02])(0.04), "0.04");
    const percent = { ...spending, format: { style: "percent" as const } };
    assert.equal(tickFormatter(percent, "en-US", [0, 0.05])(0.1), "10%");
  });

  test("a currency's fraction digits replace its own, in values and on the axis", () => {
    const whole = { ...spending, format: { style: "currency" as const, currency: "USD", fractionDigits: 0 } };
    assert.equal(valueFormatter(whole, "en-US")("1187649.4"), "$1,187,649");
    assert.equal(valueFormatter(whole, "en-US")("0.6"), "$1");
    assert.equal(tickFormatter(whole, "en-US", [0, 200])(400), "$400");
    // Fine ticks show no fraction either, though they'd need one.
    assert.equal(tickFormatter(whole, "en-US", [0, 0.5])(1.5), "$2");
    const fine = { ...spending, format: { style: "currency" as const, currency: "USD", fractionDigits: 3 } };
    assert.equal(valueFormatter(fine, "en-US")("1.5"), "$1.500");
    assert.equal(tickFormatter(fine, "en-US", [0, 200])(400), "$400");
    assert.equal(tickFormatter(fine, "en-US", [0, 0.25])(0.25), "$0.25");
    // A currency without minor units can be shown with some.
    const yen = { ...spending, format: { style: "currency" as const, currency: "JPY", fractionDigits: 2 } };
    assert.equal(valueFormatter(yen, "en-US")("100"), "¥100.00");
  });

  test("a currency left to its own digits formats as before", () => {
    const own = { ...spending, format: { style: "currency" as const, currency: "USD" } };
    assert.equal(valueFormatter(own, "en-US")("1187649.4"), "$1,187,649.40");
    assert.equal(valueFormatter({ ...spending, format: { style: "currency", currency: "JPY" } }, "en-US")("100"), "¥100");
    assert.equal(tickFormatter(own, "en-US", [0, 200])(400), "$400");
    assert.equal(tickFormatter(own, "en-US", [0, 0.5])(1.5), "$1.5");
  });

  test("a negative or absurd count of fraction digits warns once and falls back to the currency's own", () => {
    const warnings: string[] = [];
    const original = console.warn;
    console.warn = (message: string) => void warnings.push(message);
    try {
      for (const fractionDigits of [-1, 99, 1.5]) {
        const bad = { ...spending, format: { style: "currency" as const, currency: "USD", fractionDigits } };
        assert.equal(valueFormatter(bad, "en-US")("1187649.4"), "$1,187,649.40");
        assert.equal(valueFormatter(bad, "en-US")("1.5"), "$1.50");
        assert.equal(tickFormatter(bad, "en-US", [0, 200])(400), "$400");
      }
    } finally {
      console.warn = original;
    }
    assert.equal(warnings.length, 3);
    assert.match(warnings[0] ?? "", /^\[Spar\] warning: .*fractionDigits is -1/);
  });

  test("date ticks fall on whole days, months or years in the user's time zone", () => {
    const day = (y: number, m: number, d: number) => new Date(y, m - 1, d).getTime();
    const days = dateTicks(day(2026, 1, 1), day(2026, 1, 20));
    assert.equal(days.unit, "day");
    assert.ok(days.ticks.every((time) => new Date(time).getHours() === 0));
    const months = dateTicks(day(2026, 1, 15), day(2026, 12, 15));
    assert.equal(months.unit, "month");
    assert.ok(months.ticks.every((time) => new Date(time).getDate() === 1));
    assert.ok(months.ticks.length >= 3 && months.ticks.length <= 6);
    const years = dateTicks(day(2000, 1, 1), day(2030, 1, 1));
    assert.equal(years.unit, "year");
    assert.ok(years.ticks.every((time) => new Date(time).getMonth() === 0));
    const numbers = xFormatter({ ...spending, x: { label: "Year", kind: "number" } }, "en-US");
    assert.equal(numbers(2026), "2026", "a year isn't grouped");
    assert.equal(numbers(12345), "12,345");
    const label = xFormatter({ ...spending, x: { label: "When", kind: "date" } }, "en-US", "month");
    assert.equal(label(day(2026, 3, 1)), "Mar 2026");
  });
});

/** A noisy decaying signal of `count` points, as a line over x from 0 to `count - 1`. */
function signal(count: number): ChartSpec {
  return {
    x: { label: "Time", kind: "number" },
    y: { label: "Signal" },
    series: [""],
    marks: Array.from({ length: count }, (_, index) => ({
      type: "line" as const,
      series: 0,
      x: index,
      y: String(Math.exp(-index / 1500) * Math.sin(index / 7) + (index % 97 === 0 ? 0.5 : 0)),
    })),
  };
}

describe("dense lines", () => {
  const pixels = (spec: ChartSpec, width: number) => {
    const scale = xScale(spec, { left: 10, top: 0, width, height: 100 });
    return seriesPoints(spec, 0, "line", scale, (value) => 100 - value * 40);
  };

  test("a line with more points than pixels is drawn from each pixel column's first, lowest, highest and last", () => {
    const points = pixels(signal(5000), 400);
    const drawn = decimate(points, 10, 400);
    assert.ok(drawn.length < 4 * 401 + 1, `${drawn.length} points`);
    assert.ok(drawn.length > 400, "it still follows the line");
    // Each column keeps its first, lowest, highest and last, in x order.
    const columns = new Map<number, typeof points>();
    for (const point of points) {
      const column = Math.floor(point.x - 10);
      columns.set(column, [...(columns.get(column) ?? []), point]);
    }
    const kept = new Set(drawn);
    for (const members of columns.values()) {
      const lowest = members.reduce((a, b) => (b.y < a.y ? b : a));
      const highest = members.reduce((a, b) => (b.y > a.y ? b : a));
      for (const point of [members[0]!, lowest, highest, members[members.length - 1]!]) {
        assert.ok(kept.has(point), "a column's first, lowest, highest or last was dropped");
      }
    }
    assert.deepEqual(drawn.map((point) => point.x), [...drawn.map((point) => point.x)].sort((a, b) => a - b), "in x order");
    // A drawing never has more than 4 vertices in a pixel column.
    const counts = new Map<number, number>();
    for (const point of drawn) counts.set(Math.floor(point.x - 10), (counts.get(Math.floor(point.x - 10)) ?? 0) + 1);
    assert.ok(Math.max(...counts.values()) <= 4);
  });

  test("it is worked out again at another width", () => {
    const spec = signal(5000);
    const narrow = decimate(pixels(spec, 200), 10, 200);
    const wide = decimate(pixels(spec, 800), 10, 800);
    assert.ok(narrow.length <= 4 * 201);
    assert.ok(wide.length > narrow.length * 2, `${narrow.length} then ${wide.length}`);
    assert.ok(wide.length <= 4 * 801);
  });

  test("a line with no more points than pixels is left alone, and gaps are kept", () => {
    const few = pixels(signal(300), 400);
    assert.equal(decimate(few, 10, 400).length, 300);
    const gappy = [...pixels(signal(1000), 100)];
    gappy[500] = { ...gappy[500]!, y: NaN };
    const drawn = decimate(gappy, 10, 100);
    assert.equal(drawn.filter((point) => Number.isNaN(point.y)).length, 1);
    assert.equal(linePath(drawn).split("M").length, 3, "the path lifts its pen at the gap");
  });

  test("the nearest real point is still found", () => {
    const spec = signal(5000);
    const scale = xScale(spec, { left: 10, top: 0, width: 400, height: 100 });
    // The plot's middle pixel is the middle of the data.
    assert.ok([2499, 2500].includes(nearestX(spec, scale, 210) as number));
    assert.equal(nearestX(spec, scale, 0), 0);
    assert.equal(nearestX(spec, scale, 9999), 4999);
    assert.equal(nearestX(spec, scale, scale.center(1234) + 0.01), 1234);
  });

  test("a table of a big series is a sample that keeps the ends and the extremes", () => {
    const spec = signal(4000);
    const rows = tableRows(spec);
    const columns = tableColumns(spec);
    assert.equal(rows.length, 4000);
    const sample = sampleRows(rows, columns)!;
    assert.ok(sample.length <= 500 && sample.length >= 490, `${sample.length} rows`);
    assert.equal(sample[0], 0);
    assert.equal(sample[sample.length - 1], 3999);
    const values = rows.map((row) => Number(row.values[0]));
    assert.ok(sample.includes(values.indexOf(Math.min(...values))), "the lowest row");
    assert.ok(sample.includes(values.indexOf(Math.max(...values))), "the highest row");
    assert.deepEqual(sample, [...sample].sort((a, b) => a - b));
    assert.equal(new Set(sample).size, sample.length);
    // Evenly spaced, apart from the extremes: no gap is more than a few times the average.
    const gaps = sample.slice(1).map((index, at) => index - sample[at]!);
    assert.ok(Math.max(...gaps) <= 20, `a gap of ${Math.max(...gaps)}`);
    // At or below 500 rows there is no sample.
    assert.equal(sampleRows(tableRows(signal(500)), tableColumns(signal(500))), undefined);
    assert.ok(sampleRows(tableRows(signal(501)), tableColumns(signal(501))) !== undefined);
  });

  test("each series' extremes are kept", () => {
    const two: ChartSpec = {
      x: { label: "t", kind: "number" },
      y: { label: "v" },
      series: ["a", "b"],
      marks: Array.from({ length: 2000 }, (_, index) => [
        { type: "line" as const, series: 0, x: index, y: String(index === 1234 ? -50 : index % 10) },
        { type: "line" as const, series: 1, x: index, y: String(index === 777 ? 90 : 3) },
      ]).flat(),
    };
    const sample = sampleRows(tableRows(two), tableColumns(two))!;
    assert.ok(sample.includes(1234) && sample.includes(777));
  });
});

describe("log scales", () => {
  test("ticks are at decades, with 2 and 5 inside a decade where there is room", () => {
    const roomy = logAxis(3e-9, 4e-5, 400, 20);
    assert.deepEqual(roomy.domain, [1e-9, 1e-4]);
    assert.equal(roomy.ticks.filter((tick) => Math.abs(Math.log10(tick) % 1) < 1e-9).length, 6);
    assert.ok(roomy.ticks.includes(2e-9) && roomy.ticks.includes(5e-6));
    const cramped = logAxis(3e-9, 4e-5, 100, 20);
    assert.deepEqual(cramped.ticks, [1e-9, 1e-8, 1e-7, 1e-6, 1e-5, 1e-4]);
    // Very short: every few decades.
    const short = logAxis(1e-12, 1, 60, 20);
    assert.ok(short.ticks.length < 13 && short.ticks.length >= 3);
    assert.ok(short.ticks.every((tick) => Math.abs(Math.log10(tick) % 1) < 1e-9));
  });

  test("the axis is the data's decades, never reaches for zero, and maps values by their logarithms", () => {
    const spec: ChartSpec = {
      x: { label: "E", kind: "number" },
      y: { label: "Intensity", scale: "log" },
      series: [""],
      marks: [
        { type: "line", series: 0, x: 1, y: "0.5" },
        { type: "line", series: 0, x: 2, y: "12" },
        { type: "line", series: 0, x: 3, y: "4000" },
        { type: "line", series: 0, x: 4, y: "0" },
        { type: "line", series: 0, x: 5, y: "-3" },
      ],
    };
    const axis = yAxis(spec, 300, 20);
    assert.deepEqual(axis.domain, [0.1, 10000]);
    assert.equal(axis.ticks[0], 0.1);
    const y = valueScale(axis.domain, [300, 0], true);
    assert.equal(y(0.1), 300);
    assert.equal(y(10000), 0);
    assert.ok(Math.abs(y(10) - 180) < 1e-9, "two of five decades up");
    assert.ok(Number.isNaN(y(0)) && Number.isNaN(y(-3)), "no place for zero or below");
  });

  test("a value at or below zero breaks a line and an area, rather than being clamped", () => {
    const spec: ChartSpec = {
      x: { label: "E", kind: "number" },
      y: { label: "I", scale: "log" },
      series: [""],
      marks: [1, 10, 0, 100, 1000, -1, 5].map((y, x) => ({ type: "line" as const, series: 0, x, y: String(y) })),
    };
    const scale = xScale(spec, { left: 0, top: 0, width: 60, height: 100 });
    const points = seriesPoints(spec, 0, "line", scale, valueScale([1, 1000], [100, 0], true));
    assert.deepEqual(points.map((point) => Number.isNaN(point.y)), [false, false, true, false, false, true, false]);
    const path = linePath(points);
    assert.equal(path.split("M").length - 1, 3, "three runs");
    assert.ok(!path.includes("NaN"));
    const area = areaPath(points, 100);
    assert.equal(area.split("Z").length - 1, 3);
    assert.ok(!area.includes("NaN"));
  });

  test("zero is not forced in, and a fixed domain sets the ends", () => {
    const bars: ChartSpec = {
      x: { label: "x", kind: "category" },
      y: { label: "v", scale: "log" },
      series: [""],
      marks: [{ type: "bar", series: 0, x: "a", y: "30" }, { type: "bar", series: 0, x: "b", y: "700" }],
    };
    assert.deepEqual(yAxis(bars).domain, [10, 1000]);
    assert.deepEqual(dataDomain(bars), [30, 700]);
    const fixed: ChartSpec = { ...bars, y: { label: "v", scale: "log", domain: [2, 800] } };
    assert.deepEqual(yAxis(fixed).domain, [2, 800]);
    assert.deepEqual(yAxis(fixed).ticks, [2, 5, 10, 20, 50, 100, 200, 500]);
    // A log domain that reaches zero is ignored.
    const bad: ChartSpec = { ...bars, y: { label: "v", scale: "log", domain: [0, 800] } };
    assert.deepEqual(yAxis(bad).domain, [10, 1000]);
    // No values above zero at all: a decade to show.
    assert.deepEqual(yAxis({ ...bars, marks: [{ type: "bar", series: 0, x: "a", y: "0" }] }).domain, [1, 10]);
  });

  test("a linear axis with a fixed domain ends where it says", () => {
    const line = signal(10);
    const fixed: ChartSpec = { ...line, y: { label: "v", domain: [-0.3, 0.7] } };
    const axis = yAxis(fixed);
    assert.deepEqual(axis.domain, [-0.3, 0.7]);
    assert.ok(axis.ticks.every((tick) => tick >= -0.3 && tick <= 0.7));
  });
});

describe("scientific notation", () => {
  const plain = (value: string | number, format?: ChartSpec["format"]) => valueFormatter({ ...spending, format: format ?? { style: "number" } }, "en-US")(value);

  test("a number below 1e-3 or from 1e6 is a mantissa and a superscript power", () => {
    assert.equal(plain(5e-5), "5×10⁻⁵");
    assert.equal(plain("0.00005"), "5×10⁻⁵");
    assert.equal(plain(1e-10), "1×10⁻¹⁰");
    assert.equal(plain(2.5e6), "2.5×10⁶");
    assert.equal(plain(-2.5e6), "-2.5×10⁶");
    assert.equal(plain(-4.2e-7), "-4.2×10⁻⁷");
    assert.equal(plain("1234567.8"), "1.23457×10⁶");
    // A mantissa that rounds up to 10 carries into the power.
    assert.equal(plain(9.9999996e-5), "1×10⁻⁴");
  });

  test("anything else is as it was", () => {
    assert.equal(plain(0), "0");
    assert.equal(plain(0.001), "0.001");
    assert.equal(plain(999999), "999,999");
    assert.equal(plain("0.1"), "0.1");
    assert.equal(plain(0.05, { style: "percent" }), "5%");
    assert.equal(plain(5e-5, { style: "percent" }), "0.01%");
    assert.equal(plain(2e7, { style: "currency", currency: "USD" }), "$20,000,000.00");
  });

  test("the mantissa is in the locale, and the scientific format forces it", () => {
    assert.equal(scientificFormatter("de-DE")(2.5e-5), "2,5×10⁻⁵");
    assert.equal(plain(120.5, { style: "scientific" }), "1.205×10²");
    assert.equal(plain(0, { style: "scientific" }), "0");
    assert.equal(scientificFormatter("en-US")(1), "1×10⁰");
  });

  test("the ticks of an axis share a style: all scientific if any needs it", () => {
    const number = { ...spending, format: { style: "number" as const } };
    const mixed = [0, 0.0005, 0.001, 0.0015];
    assert.deepEqual(mixed.map(tickFormatter(number, "en-US", mixed)), ["0", "5×10⁻⁴", "1×10⁻³", "1.5×10⁻³"]);
    const ordinary = [0, 0.002, 0.004];
    assert.deepEqual(ordinary.map(tickFormatter(number, "en-US", ordinary)), ["0", "0.002", "0.004"]);
    const small = [0, 1e-5, 2e-5, 3e-5];
    const smallText = small.map(tickFormatter(number, "en-US", small));
    assert.ok(smallText.some((label) => label !== "0"), "not every tick reads 0");
    assert.deepEqual(smallText, ["0", "1×10⁻⁵", "2×10⁻⁵", "3×10⁻⁵"]);
    const big = [0, 5e6, 1e7];
    assert.deepEqual(big.map(tickFormatter(number, "en-US", big)), ["0", "5×10⁶", "1×10⁷"]);
    const forced = tickFormatter({ ...spending, format: { style: "scientific" } }, "en-US", [0, 5, 10]);
    assert.equal(forced(5), "5×10⁰");
  });

  test("a log y axis writes each tick on its own: plain, a bare power of ten, or a mantissa", () => {
    const linear: ChartSpec = { ...spending, format: { style: "number" } };
    const log: ChartSpec = { ...linear, y: { ...spending.y, scale: "log" } };
    const ticks = [1e-4, 2e-5, 0.001, 0.002, 0.1, 1, 1000, 1e7, 2e7];
    assert.deepEqual(ticks.map(tickFormatter(log, "en-US", ticks)), ["10⁻⁴", "2×10⁻⁵", "0.001", "0.002", "0.1", "1", "1,000", "10⁷", "2×10⁷"]);
    const decades = [1e-4, 1e-3, 1e-2, 1e-1, 1];
    assert.deepEqual(decades.map(tickFormatter(log, "en-US", decades)), ["10⁻⁴", "0.001", "0.01", "0.1", "1"]);
    // An explicit scientific style, a linear axis and the x axis keep one style for every tick.
    assert.equal(tickFormatter({ ...log, format: { style: "scientific" } }, "en-US", decades)(1), "1×10⁰");
    assert.deepEqual(decades.map(tickFormatter(linear, "en-US", decades)), ["1×10⁻⁴", "1×10⁻³", "1×10⁻²", "1×10⁻¹", "1×10⁰"]);
    assert.deepEqual(decades.map(tickFormatter(log, "en-US", decades, "x")), ["1×10⁻⁴", "1×10⁻³", "1×10⁻²", "1×10⁻¹", "1×10⁰"]);
  });

  test("a numeric x axis is written plainly unless its format is set", () => {
    const x: ChartSpec = { ...spending, x: { label: "Energy", kind: "number" }, format: { style: "number" } };
    assert.equal(xFormatter(x, "en-US")(0.00002), "0.00002");
    const set: ChartSpec = { ...x, xFormat: { style: "scientific" } };
    assert.equal(xFormatter(set, "en-US")(0.00002), "2×10⁻⁵");
    const ticks = [0, 0.00001, 0.00002];
    assert.deepEqual(ticks.map(xTickFormatter({ ...x, xFormat: { style: "number" } }, "en-US", ticks)), ["0", "1×10⁻⁵", "2×10⁻⁵"]);
  });
});

describe("a fixed x domain", () => {
  const line: ChartSpec = {
    x: { label: "Energy", kind: "number", domain: [10, 20] },
    y: { label: "Intensity" },
    series: [""],
    marks: [
      { type: "line", series: 0, x: 0, y: "0" },
      { type: "line", series: 0, x: 8, y: "8" },
      { type: "line", series: 0, x: 12, y: "12" },
      { type: "line", series: 0, x: 18, y: "18" },
      { type: "line", series: 0, x: 24, y: "24" },
      { type: "rule", x: 5, label: "Line", text: "Outside" },
      { type: "rule", x: 15, label: "Line", text: "Inside" },
    ],
  };

  test("a line runs on to the edge, rather than stopping at the last point inside", () => {
    const data = seriesData(line, 0, "line");
    assert.deepEqual(data.map((point) => [point.x, point.y]), [[10, 10], [12, 12], [18, 18], [20, 20]]);
    assert.deepEqual(data.map((point) => point.edge === true), [true, false, false, true]);
    const scale = xScale(line, { left: 100, top: 0, width: 200, height: 50 });
    assert.equal(scale.center(10), 100);
    assert.equal(scale.center(20), 300);
    const points = seriesPoints(line, 0, "line", scale, (value) => value);
    assert.equal(points[0]!.x, 100);
    assert.equal(points[points.length - 1]!.x, 300);
  });

  test("a segment across the whole domain is cut at both edges, and one outside is dropped", () => {
    const across: ChartSpec = { ...line, marks: [{ type: "line", series: 0, x: 0, y: "0" }, { type: "line", series: 0, x: 40, y: "40" }] };
    assert.deepEqual(seriesData(across, 0, "line").map((point) => point.x), [10, 20]);
    const outside: ChartSpec = { ...line, marks: [{ type: "line", series: 0, x: 0, y: "0" }, { type: "line", series: 0, x: 5, y: "5" }] };
    assert.deepEqual(seriesData(outside, 0, "line"), []);
  });

  test("a range's start is cut too, and the axis fits what's drawn", () => {
    const band: ChartSpec = {
      ...line,
      marks: [
        { type: "area", series: 0, x: 0, y: "10", y0: "0" },
        { type: "area", series: 0, x: 20, y: "30", y0: "10" },
        { type: "area", series: 0, x: 40, y: "90", y0: "50" },
      ],
    };
    const data = seriesData(band, 0, "area");
    assert.deepEqual(data.map((point) => [point.x, point.y, point.y0]), [[10, 20, 5], [20, 30, 10]]);
    // The axis reaches 30 where the band ends, not the 90 past the domain.
    assert.ok(yAxis(band).domain[1] <= 40);
  });

  test("points, rows and rules outside it are dropped, and don't widen the axis", () => {
    assert.deepEqual(xValues(line), [12, 15, 18]);
    assert.deepEqual(tableRows(line).map((row) => row.x), [12, 15, 18]);
    assert.deepEqual(tableRows(line).map((row) => row.values[1]), [null, "Inside", null]);
    // The y axis reaches the data in the domain (and where the line meets its edges), not 24.
    assert.ok(yAxis(line).domain[1] < 24);
  });

  test("bars outside are dropped from the bands", () => {
    const bars: ChartSpec = {
      x: { label: "t", kind: "number", domain: [1, 2] },
      y: { label: "v" },
      series: [""],
      marks: [0, 1, 2, 3].map((x) => ({ type: "bar" as const, series: 0, x, y: "5" })),
    };
    assert.deepEqual(xValues(bars), [1, 2]);
    assert.equal(seriesPoints(bars, 0, "bar", xScale(bars, { left: 0, top: 0, width: 100, height: 10 }), (value) => value).length, 2);
  });

  test("a category axis has no domain", () => {
    assert.deepEqual(xValues({ ...spending, x: { label: "m", kind: "category", domain: [0, 1] } }), ["Jan", "Feb", "Mar"]);
  });
});

describe("rule labels", () => {
  const label = (center: number, length: number, blocks = true) => ({ center, length, labelled: true, blocks });
  const bare = (center: number) => ({ center, length: 0, labelled: false, blocks: false });

  test("the rows never go past the limit, and a label with no row is left off the plot", () => {
    const crowd = [...[100, 110, 120, 130, 140, 150, 160].map((center) => label(center, 80)), ...Array.from({ length: 60 }, (_, index) => bare(10 + index * 5))];
    const { placements, rows } = layOutRuleLabels(crowd, 4, 600, 4);
    assert.equal(rows, 4);
    assert.ok(placements.slice(0, 7).every((place) => place.row < 4));
    assert.equal(placements.slice(0, 7).filter((place) => place.row < 0).length, 3);
    // Unlabelled rules have no place for a label.
    assert.ok(placements.slice(7).every((place) => place.row === -1));
    // With no room at all, no label is drawn.
    assert.equal(layOutRuleLabels(crowd, 4, 600, 0).rows, 0);
  });

  test("an unlabelled rule never blocks a label's row", () => {
    const labelled = [100, 110, 120, 130, 140, 150, 160].map((center) => label(center, 80));
    const alone = layOutRuleLabels(labelled, 4, 600, 99);
    const among = layOutRuleLabels([...labelled, ...Array.from({ length: 60 }, (_, index) => bare(10 + index * 5))], 4, 600, 99);
    assert.deepEqual(among.placements.slice(0, 7), alone.placements);
    assert.equal(among.rows, alone.rows);
    // Lines that did block would have left no row clear for a label that fits the row below.
    const wide = [label(300, 40), label(233, 109), label(105, 158)];
    assert.equal(layOutRuleLabels([...wide, ...Array.from({ length: 30 }, (_, index) => bare(200 + index * 3))], 4, 500, 99).rows, layOutRuleLabels(wide, 4, 500, 99).rows);
  });

  test("a dim rule's line blocks nothing, though its label takes a row", () => {
    const rules = (blocks: boolean) => [label(303, 42, blocks), label(233, 109), label(105, 158)];
    const plain = layOutRuleLabels(rules(true), 4, 500, 99);
    const dim = layOutRuleLabels(rules(false), 4, 500, 99);
    assert.deepEqual(plain.placements.map((place) => place.row), [2, 1, 0]);
    assert.deepEqual(dim.placements.map((place) => place.row), [0, 1, 0]);
    assert.ok(dim.rows < plain.rows);
    assert.ok(dim.placements[0]!.row >= 0, "its label is drawn");
  });

  test("a label stays inside the chart, before its rule or after it", () => {
    const { placements } = layOutRuleLabels([label(480, 100), label(20, 100)], 4, 500, 4);
    assert.equal(placements[0]!.after, false);
    assert.ok(placements[0]!.start >= 0 && placements[0]!.end <= 500);
    assert.ok(placements[1]!.start >= 0 && placements[1]!.end <= 500);
    // One wider than the chart has no place.
    assert.equal(layOutRuleLabels([label(250, 600)], 4, 500, 4).placements[0]!.row, -1);
  });
});

describe("points at one x", () => {
  const stepped: ChartSpec = {
    x: { label: "t", kind: "number" },
    y: { label: "v" },
    series: [""],
    marks: [[0, 0], [1, 0], [1, 0.5], [1, 0], [2, 0]].map(([x, y]) => ({ type: "line" as const, series: 0, x: x!, y: String(y) })),
  };

  test("keep the order they were given in, and the line goes up and back down", () => {
    const scale = xScale(stepped, { left: 0, top: 0, width: 100, height: 100 });
    const points = seriesPoints(stepped, 0, "line", scale, (value) => 100 - value * 100);
    assert.deepEqual(points.map((point) => point.y), [100, 100, 50, 100, 100]);
    assert.equal(linePath(points), "M0,100L50,100L50,50L50,100L100,100");
    const categories: ChartSpec = { ...stepped, x: { label: "t", kind: "category" }, marks: stepped.marks.map((mark) => ({ ...mark, x: String(mark.x) })) };
    const lines = seriesPoints(categories, 0, "line", xScale(categories, { left: 0, top: 0, width: 90, height: 10 }), (value) => value);
    assert.deepEqual(lines.map((point) => point.y), [0, 0, 0.5, 0, 0]);
  });

  test("are thinned to a column's first, lowest, highest and last in their order, so the spike stays", () => {
    // 3,000 points over 100 pixels, with a spike at one x in each column of 30.
    const marks = Array.from({ length: 3000 }, (_, index) => (index % 30 === 15 ? [0, 0.9, 0] : [0]).map((y) => ({ type: "line" as const, series: 0, x: index, y: String(y) }))).flat();
    const spec: ChartSpec = { ...stepped, marks };
    const scale = xScale(spec, { left: 0, top: 0, width: 100, height: 100 });
    const drawn = decimate(seriesPoints(spec, 0, "line", scale, (value) => 100 - value * 100), 0, 100);
    const ys = drawn.map((point) => point.y);
    assert.equal(ys.filter((y) => y === 100 - 90).length, 100);
    ys.forEach((y, index) => {
      if (y === 10) {
        assert.ok(ys[index - 1]! > 10 && ys[index + 1]! > 10, "up and back down");
      }
    });
    assert.ok(drawn.length <= 4 * 101);
  });
});
