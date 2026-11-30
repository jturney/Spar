import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { dateTicks, tickFormatter, valueFormatter, xFormatter } from "../src/charts/format.ts";
import {
  areaPath,
  bandPath,
  barRect,
  barSpans,
  type ChartSpec,
  dash,
  linePath,
  nearestX,
  niceStep,
  niceTicks,
  seriesPoints,
  tableColumns,
  tableRows,
  unmatchedTableColumns,
  xScale,
  xValues,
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
