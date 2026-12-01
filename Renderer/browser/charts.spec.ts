import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { build } from "esbuild";

/**
 * The Charts plugin's renderer in real browsers: a gallery of a grouped bar, a line and an area
 * chart, then stacked bars, horizontal bars and a proportion bar, then a band under a line and a line with rules marking events, drawn from specs as Swift sends them, with no Swift at all, so anything they do, such
 * as redrawing on resize, happens in the page.
 */

const css = new URL("../../Sources/SparNative/Web/", import.meta.url);

const specs = {
  bars: {
    title: "Spending",
    format: { style: "currency", currency: "USD" },
    x: { label: "Month", kind: "category" },
    y: { label: "Spent" },
    series: ["Food", "Rent", "Travel"],
    bars: "grouped",
    marks: ["Jan", "Feb", "Mar", "Apr"].flatMap((month, index) => [
      { type: "bar", series: 0, x: month, y: String(400 + index * 35.5) },
      { type: "bar", series: 1, x: month, y: "1200" },
      { type: "bar", series: 2, x: month, y: String(150 * (index + 1)) },
    ]),
  },
  stacked: {
    title: "Spending, stacked",
    format: { style: "currency", currency: "USD" },
    x: { label: "Month", kind: "category" },
    y: { label: "Spent" },
    series: ["Food", "Rent", "Travel"],
    marks: ["Jan", "Feb", "Mar", "Apr"].flatMap((month, index) => [
      { type: "bar", series: 0, x: month, y: String(400 + index * 35.5) },
      { type: "bar", series: 1, x: month, y: "1200" },
      { type: "bar", series: 2, x: month, y: String(150 * (index + 1)) },
    ]),
  },
  horizontal: {
    title: "Spending by kind",
    format: { style: "currency", currency: "USD" },
    x: { label: "Kind", kind: "category" },
    y: { label: "Spent" },
    series: [""],
    orientation: "horizontal",
    marks: [
      { type: "bar", series: 0, x: "Rent", y: "1200" },
      { type: "bar", series: 0, x: "Food", y: "435.5" },
      { type: "bar", series: 0, x: "Travel", y: "300" },
      { type: "bar", series: 0, x: "Books", y: "-80" },
    ],
  },
  proportion: {
    title: "This month's budget",
    format: { style: "currency", currency: "USD" },
    x: { label: "Budget", kind: "category", hidden: true },
    y: { label: "Amount", hidden: true },
    series: ["Spent", "Saved", "Left"],
    orientation: "horizontal",
    marks: [
      { type: "bar", series: 0, x: "Budget", y: "1800" },
      { type: "bar", series: 1, x: "Budget", y: "700" },
      { type: "bar", series: 2, x: "Budget", y: "500" },
    ],
  },
  lines: {
    title: "Balance",
    format: { style: "currency", currency: "USD" },
    x: { label: "Month", kind: "date" },
    y: { label: "Balance" },
    series: ["Checking", "Reserve"],
    marks: [0, 1, 2, 3, 4, 5].flatMap((month) => [
      { type: "line", series: 0, x: new Date(2026, month, 1).getTime(), y: String(2000 + month * 300) },
      { type: "line", series: 1, x: new Date(2026, month, 1).getTime(), y: String(5000 + month * 150) },
    ]),
  },
  area: {
    title: "Growth rate",
    format: { style: "percent" },
    x: { label: "Year", kind: "number" },
    y: { label: "Rate" },
    series: [""],
    marks: [2022, 2023, 2024, 2025, 2026].map((year, index) => ({
      type: "area", series: 0, x: year, y: String(0.05 + index * 0.025),
    })),
  },
  band: {
    title: "Outlook",
    format: { style: "currency", currency: "USD" },
    x: { label: "Year", kind: "number" },
    y: { label: "High" },
    series: [""],
    marks: [0, 1, 2, 3, 4, 5].flatMap((step) => [
      { type: "area", series: 0, x: 2026 + step * 2, y: String(110 + step * 32), y0: String(90 + step * 12), label0: "Low" },
      { type: "line", series: 0, x: 2026 + step * 2, y: String(100 + step * 20), label: "Median" },
    ]),
  },
  events: {
    title: "Reserve and events",
    format: { style: "currency", currency: "USD" },
    x: { label: "Year", kind: "number" },
    y: { label: "Balance" },
    series: [""],
    marks: [
      ...[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10].map((step) => ({ type: "line", series: 0, x: 2026 + step * 2, y: String(100 + step * 15 - (step > 8 ? 60 : 0)) })),
      { type: "rule", x: 2028, label: "Event", text: "Alpha launch" },
      { type: "rule", x: 2030, label: "Event", text: "Beta launch" },
      { type: "rule", x: 2042, label: "Event", text: "Office moved" },
    ],
  },
};

const page = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css">
<style>
  body { margin: 0; background: var(--spar-color-bg); color: var(--spar-color-text); font-family: var(--spar-font-family); }
  #gallery { display: grid; grid-template-columns: repeat(3, 320px); gap: 24px; padding: 16px; }
  spar-charts-chart { height: 240px; }
  /* A proportion bar takes the height of its legend and its bar. */
  #proportion { height: auto; align-self: start; }
</style></head>
<body>
  <div id="gallery">
    <spar-charts-chart id="bars"></spar-charts-chart>
    <spar-charts-chart id="lines"></spar-charts-chart>
    <spar-charts-chart id="area"></spar-charts-chart>
    <spar-charts-chart id="stacked"></spar-charts-chart>
    <spar-charts-chart id="horizontal"></spar-charts-chart>
    <spar-charts-chart id="proportion"></spar-charts-chart>
    <spar-charts-chart id="band"></spar-charts-chart>
    <spar-charts-chart id="events"></spar-charts-chart>
  </div>
  <script type="module">
    import "/charts.js";
    const specs = ${JSON.stringify(specs)};
    for (const [id, spec] of Object.entries(specs)) {
      document.getElementById(id).spec = JSON.stringify(spec);
    }
    window.ready = true;
  </script>
</body></html>`;

async function renderer(): Promise<string> {
  const result = await build({
    entryPoints: [fileURLToPath(new URL("../src/plugins/charts.ts", import.meta.url))],
    bundle: true,
    write: false,
    format: "esm",
    target: "es2022",
  });
  return result.outputFiles[0]?.text ?? "";
}

async function open(browserPage: Page): Promise<string[]> {
  const script = await renderer();
  const problems: string[] = [];
  browserPage.on("pageerror", (error) => problems.push(error.message));
  browserPage.on("console", (message) => {
    if (message.type() === "error" || message.type() === "warning") {
      problems.push(message.text());
    }
  });
  await browserPage.route("https://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
    } else if (path === "/charts.js") {
      await route.fulfill({ contentType: "text/javascript", body: script });
    } else if (existsSync(fileURLToPath(new URL(`.${path}`, css)))) {
      await route.fulfill({ path: fileURLToPath(new URL(`.${path}`, css)) });
    } else {
      await route.fulfill({ status: 404 });
    }
  });
  await browserPage.goto("https://spar.test/");
  await browserPage.waitForFunction(() => "ready" in window);
  await browserPage.evaluate(() => document.fonts.ready);
  // The charts redraw once the fonts are in, on the next frame, replacing their marks; a test
  // that found a mark before then could lose it while measuring.
  await browserPage.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await expect(browserPage.locator("#bars .spar-chart-marks rect")).toHaveCount(12);
  await expect(browserPage.locator("#proportion .spar-chart-marks rect")).toHaveCount(3);
  return problems;
}

for (const scheme of ["light", "dark"] as const) {
  test(`the gallery's bar, line, area, stacked, horizontal, proportion, band and event charts, ${scheme}`, async ({ page: browserPage }) => {
    await browserPage.emulateMedia({ colorScheme: scheme });
    await browserPage.setViewportSize({ width: 1060, height: 840 });
    const problems = await open(browserPage);
    await expect(browserPage.locator("#gallery")).toHaveScreenshot(`charts-${scheme}.png`);
    expect(problems).toEqual([]);
  });
}

test("the pointer and the keyboard read every series' value at an x position", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  const plot = browserPage.locator("#bars .spar-chart-plot");
  const tooltip = browserPage.locator("#bars .spar-chart-tooltip");
  await expect(tooltip).toBeHidden();
  const box = (await plot.boundingBox())!;
  // Over the third month's bars: the plot's band for March is the third quarter.
  const label = await browserPage.locator("#bars .spar-chart-ticks text").first().evaluate((text) => text.getBoundingClientRect().right);
  await browserPage.mouse.move(label + 12 + (box.x + box.width - 12 - label - 12) * 0.625, box.y + box.height / 2);
  await expect(tooltip).toBeVisible();
  await expect(tooltip).toHaveText("MarFood: $471.00Rent: $1,200.00Travel: $450.00");
  await browserPage.mouse.move(0, 0);
  await expect(tooltip).toBeHidden();

  await plot.focus();
  await browserPage.keyboard.press("ArrowRight");
  const live = browserPage.locator("#bars [aria-live]");
  await expect(live).toHaveText("Jan: Food $400.00, Rent $1,200.00, Travel $150.00");
  await browserPage.keyboard.press("End");
  await expect(live).toHaveText("Apr: Food $506.50, Rent $1,200.00, Travel $600.00");
  await expect(tooltip).toBeVisible();
  await browserPage.keyboard.press("Escape");
  await expect(tooltip).toBeHidden();
  expect(problems).toEqual([]);
});

test("horizontal bars read by row: the pointer and the keyboard read each category, from the top", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  const plot = browserPage.locator("#horizontal .spar-chart-plot");
  const tooltip = browserPage.locator("#horizontal .spar-chart-tooltip");
  // The third category's bar, Travel.
  const bar = (await browserPage.locator("#horizontal .spar-chart-marks .spar-chart-bar").nth(2).boundingBox())!;
  await browserPage.mouse.move(bar.x + bar.width / 2, bar.y + bar.height / 2);
  await expect(tooltip).toHaveText("TravelSpent: $300.00");
  // The guide runs across the plot, through the bar.
  const guide = (await browserPage.locator("#horizontal .spar-chart-guide").boundingBox())!;
  expect(guide.width).toBeGreaterThan(guide.height);
  expect(Math.abs(guide.y - (bar.y + bar.height / 2))).toBeLessThan(2);

  await plot.focus();
  await browserPage.keyboard.press("Home");
  await expect(tooltip).toHaveText("RentSpent: $1,200.00");
  await browserPage.keyboard.press("ArrowDown");
  await expect(tooltip).toHaveText("FoodSpent: $435.50");
  // A proportion bar's segments stack across the whole plot, in its series' order.
  const segments = await browserPage.locator("#proportion .spar-chart-marks .spar-chart-bar").evaluateAll((rects) =>
    rects.map((rect) => rect.getBoundingClientRect()).map((box) => [Math.round(box.left), Math.round(box.right)]),
  );
  expect(segments[0]![1]).toBe(segments[1]![0]);
  expect(segments[1]![1]).toBe(segments[2]![0]);
  expect(problems).toEqual([]);
});

test("a proportion bar is as thick as its token, whatever its legend wraps to, and grows to fit it", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  const sizes = await browserPage.evaluate(() => {
    const proportion = (names: string[]) => ({
      title: "Budget",
      x: { label: "Budget", kind: "category", hidden: true },
      y: { label: "Amount", hidden: true },
      series: names,
      orientation: "horizontal",
      marks: names.map((_, series) => ({ type: "bar", series, x: "Budget", y: String(100 * (series + 1)) })),
    });
    // A narrow card's width, where four series' legend wraps and two's doesn't; no height given.
    const card = document.createElement("div");
    card.style.cssText = "width: 288px; display: flex; flex-direction: column; gap: 16px";
    document.body.append(card);
    const charts = [["Supplies and equipment", "Rent and utilities", "Travel abroad", "Reserve"], ["Spent", "Left"]].map((names) => {
      const chart = document.createElement("spar-charts-chart");
      // As the runtime leaves a proportion bar: no height of its own.
      chart.style.height = "auto";
      card.append(chart);
      (chart as unknown as { spec: string }).spec = JSON.stringify(proportion(names));
      return chart;
    });
    return new Promise<{ legend: number; bar: number; chart: number }[]>((resolve) =>
      requestAnimationFrame(() =>
        requestAnimationFrame(() =>
          resolve(
            charts.map((chart) => ({
              legend: Math.round(chart.querySelector(".spar-chart-legend")!.getBoundingClientRect().height),
              bar: Math.round(chart.querySelector(".spar-chart-marks .spar-chart-bar")!.getBoundingClientRect().height),
              chart: Math.round(chart.getBoundingClientRect().height),
            })),
          ),
        ),
      ),
    );
  });
  const thickness = await browserPage.evaluate(() =>
    parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--spar-chart-proportion-thickness")),
  );
  const [wrapped, single] = sizes;
  // The four series' legend wraps, the two's doesn't...
  expect(wrapped!.legend).toBeGreaterThan(single!.legend);
  // ...and both bars are the token's thickness, each chart as tall as its legend and its bar.
  expect(thickness).toBeGreaterThan(0);
  expect(wrapped!.bar).toBe(thickness);
  expect(single!.bar).toBe(thickness);
  expect(wrapped!.chart).toBeGreaterThan(single!.chart);
  expect(problems).toEqual([]);
});

test("a band lies under its line, spans its ends rather than zero, and reads both ends", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  const band = browserPage.locator("#band .spar-chart-marks .spar-chart-band");
  await expect(band).toHaveCount(1);
  // Drawn before the line, so under it, and filled with no edge of its own.
  expect(
    await browserPage.locator("#band .spar-chart-marks path").evaluateAll((paths) => paths.map((path) => path.getAttribute("class"))),
  ).toEqual(["spar-chart-area spar-chart-band", "spar-chart-line"]);
  // The axis starts near the lowest end, not at zero.
  const ticks = await browserPage.locator("#band .spar-chart-ticks text").allTextContents();
  expect(ticks).not.toContain("$0");
  // The line runs inside the band. Both are measured in one step: a font that finishes loading
  // redraws the chart, replacing its paths, between two separate measurements.
  const [bandBox, lineBox] = await browserPage.locator("#band .spar-chart-marks").evaluate((marks) =>
    [".spar-chart-band", ".spar-chart-line"].map((selector) => {
      const box = marks.querySelector(selector)!.getBoundingClientRect();
      return { top: box.top, bottom: box.bottom };
    }),
  );
  expect(lineBox!.top).toBeGreaterThan(bandBox!.top);
  expect(lineBox!.bottom).toBeLessThan(bandBox!.bottom);

  await browserPage.locator("#band .spar-chart-plot").focus();
  await browserPage.keyboard.press("End");
  await expect(browserPage.locator("#band [aria-live]")).toHaveText("2036: Low $150.00, High $270.00, Median $200.00");
  await expect(browserPage.locator("#band .spar-chart-tooltip")).toHaveText("2036Low: $150.00High: $270.00Median: $200.00");
  expect(await browserPage.getByRole("table", { name: "Outlook" }).locator("tr").evaluateAll((rows) => rows.slice(0, 2).map((row) => row.textContent))).toEqual([
    "YearLowHighMedian",
    "2026$90.00$110.00$100.00",
  ]);
  expect(problems).toEqual([]);
});

test("rules mark events over a line, their labels above the plot in rows that don't overlap, read with the data", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  // Measured in one step, since a font that finishes loading redraws the chart.
  const drawn = await browserPage.locator("#events .spar-chart-plot svg").evaluate((plot) => {
    const box = (element: Element) => {
      const rect = element.getBoundingClientRect();
      return { left: rect.left, right: rect.right, top: rect.top, bottom: rect.bottom };
    };
    const groups = [...plot.children].map((child) => child.getAttribute("class"));
    return {
      groups,
      rules: [...plot.querySelectorAll(".spar-chart-rule")].map(box),
      labels: [...plot.querySelectorAll(".spar-chart-rule-label")].map((label) => ({ text: label.textContent, ...box(label) })),
      gridTop: Math.min(...[...plot.querySelectorAll(".spar-chart-grid line")].map((line) => line.getBoundingClientRect().top)),
    };
  });
  // Over the marks.
  expect(drawn.groups.indexOf("spar-chart-rules")).toBeGreaterThan(drawn.groups.indexOf("spar-chart-marks"));
  expect(drawn.rules).toHaveLength(3);
  const [first, second, third] = ["Alpha launch", "Beta launch", "Office moved"].map((text) => drawn.labels.find((label) => label.text === text)!);
  // The first two launches are too close for one row, so the second steps down; the move fits in the first.
  expect(second!.top).toBeGreaterThan(first!.top);
  expect(third!.top).toBe(first!.top);
  expect(second!.left).toBeGreaterThanOrEqual(first!.left);
  // Every label is above the plot's top gridline.
  for (const label of drawn.labels) {
    expect(label.bottom).toBeLessThanOrEqual(drawn.gridTop);
  }

  await browserPage.locator("#events .spar-chart-plot").focus();
  for (let step = 0; step < 9; step += 1) {
    await browserPage.keyboard.press("ArrowRight");
  }
  await expect(browserPage.locator("#events [aria-live]")).toHaveText("2042: Balance $220.00, Event Office moved");
  expect(await browserPage.getByRole("table", { name: "Reserve and events" }).locator("tr").evaluateAll((rows) => rows.slice(0, 4).map((row) => row.textContent))).toEqual([
    "YearBalanceEvent",
    "2026$100.00",
    "2028$115.00Alpha launch",
    "2030$130.00Beta launch",
  ]);
  expect(problems).toEqual([]);
});

test("the shown table fills the chart's width, text columns and their headers start-aligned and numbers end-aligned", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  await browserPage.locator("#events").getByRole("button", { name: "Show data" }).click();
  const shown = await browserPage.locator("#events .spar-chart-table").evaluate((table) => {
    const holder = table.parentElement!;
    const align = (cell: Element) => getComputedStyle(cell).textAlign;
    const headers = [...table.querySelectorAll("thead th")];
    const row = [...table.querySelectorAll("tbody tr")].find((each) => each.lastElementChild?.textContent === "Alpha launch")!;
    return {
      table: table.getBoundingClientRect().width,
      holder: holder.getBoundingClientRect().width,
      first: headers[0]!.getBoundingClientRect().width,
      headers: headers.map(align),
      cells: [...row.children].map(align),
    };
  });
  expect(Math.abs(shown.table - shown.holder)).toBeLessThanOrEqual(1);
  // The category column keeps its content's width; the others take the rest.
  expect(shown.first).toBeLessThan(shown.holder / 4);
  // Year, Balance, Event: the category and the text column start, the number ends.
  expect(shown.headers).toEqual(["start", "end", "start"]);
  expect(shown.cells).toEqual(["start", "end", "start"]);
  expect(problems).toEqual([]);
});

test("no rule's line crosses another rule's label, however many crowd together", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  const crossings = await browserPage.evaluate(() => {
    const years = Array.from({ length: 34 }, (_, index) => String(2026 + index));
    const events: [string, string][] = [
      ["2028", "Alpha launch; Beta ends"],
      ["2029", "Night support starts"],
      ["2030", "Alpha audit done; Replace the server: $40,000"],
      ["2031", "Beta audit done"],
      ["2034", "Loan fully paid off"],
      ["2042", "Office moved; Travel ends"],
    ];
    const chart = document.createElement("spar-charts-chart");
    chart.style.cssText = "display: flex; width: 640px; height: 320px";
    document.body.append(chart);
    (chart as unknown as { spec: string }).spec = JSON.stringify({
      title: "Plan",
      x: { label: "Year", kind: "category" },
      y: { label: "Balance" },
      series: [""],
      marks: [
        ...years.map((year, index) => ({ type: "line", series: 0, x: year, y: String(1000 + index * 50) })),
        ...events.map(([year, text]) => ({ type: "rule", x: year, label: "Event", text })),
      ],
    });
    return new Promise<string[]>((resolve) =>
      requestAnimationFrame(() =>
        requestAnimationFrame(() => {
          const lines = [...chart.querySelectorAll(".spar-chart-rule")].map((line) => line.getBoundingClientRect());
          const labels = [...chart.querySelectorAll(".spar-chart-rule-label")].map((label) => ({ text: label.textContent ?? "", box: label.getBoundingClientRect() }));
          // A label's own rule is the one nearest its edge; any other line inside its box crosses it.
          const found: string[] = [];
          labels.forEach((label, index) => {
            lines.forEach((line, other) => {
              const inside = line.left > label.box.left && line.left < label.box.right && line.top < label.box.bottom && line.bottom > label.box.top;
              if (other !== index && inside) {
                found.push(`${events[other]?.[1]} crosses ${label.text}`);
              }
            });
          });
          resolve(found);
        }),
      ),
    );
  });
  expect(crossings).toEqual([]);
  expect(problems).toEqual([]);
});

/** A column as a VStack lays one out: a chart, then a line of text under it. */
async function stackWithChart(browserPage: Page, chartStyle: string, stackStyle: string): Promise<void> {
  await browserPage.evaluate(
    ({ spec, chartStyle: style, stackStyle: stack }) => {
      document.getElementById("gallery")?.remove();
      const column = document.createElement("div");
      column.id = "stack";
      column.style.cssText = `display: flex; flex-direction: column; gap: 16px; width: 360px; padding: 16px; background: var(--spar-color-bg); ${stack}`;
      const chart = document.createElement("spar-charts-chart");
      chart.id = "framed";
      chart.style.cssText = style;
      const after = document.createElement("p");
      after.id = "after";
      after.textContent = "Text after the chart";
      after.style.margin = "0";
      column.append(chart, after);
      document.body.append(column);
      (chart as unknown as { spec: string }).spec = JSON.stringify(spec);
    },
    {
      spec: {
        title: "Spending by month",
        format: { style: "currency", currency: "USD" },
        x: { label: "Month", kind: "category" },
        y: { label: "Spent" },
        series: ["Food", "Rent"],
        marks: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].flatMap((month, index) => [
          { type: "bar", series: 0, x: month, y: String(400 + index * 35.5) },
          { type: "bar", series: 1, x: month, y: "1200" },
        ]),
      },
      chartStyle,
      stackStyle,
    },
  );
  await browserPage.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await expect(browserPage.locator("#framed .spar-chart-marks rect")).toHaveCount(24);
}

/** The boxes that matter, measured in one step, since a redraw replaces the plot's marks. */
async function boxes(browserPage: Page) {
  return browserPage.evaluate(() => {
    const boxOf = (element: Element) => {
      const rect = element.getBoundingClientRect();
      return { top: rect.top, bottom: rect.bottom, left: rect.left, right: rect.right, height: rect.height, width: rect.width };
    };
    const box = (selector: string) => boxOf(document.querySelector(selector)!);
    // The element that holds the table.
    const holder = document.querySelector("#framed .spar-chart-table")!.parentElement!;
    return {
      chart: box("#framed"),
      plot: box("#framed .spar-chart-plot"),
      table: box("#framed .spar-chart-table"),
      holder: boxOf(holder),
      toggle: box("#framed .spar-chart-toggle"),
      after: box("#after"),
      scrolls: holder.scrollHeight > holder.clientHeight,
    };
  });
}

for (const [name, chartStyle, stackStyle] of [
  ["a fixed-height chart", "height: 340px", ""],
  ["a chart with no height of its own, in a column that sizes it", "flex: 1 1 auto", "height: 340px; box-sizing: content-box"],
] as const) {
  test(`Show data replaces the plot inside the box of ${name}, scrolls there, and Hide data brings the plot back`, async ({ page: browserPage }) => {
    const problems = await open(browserPage);
    await stackWithChart(browserPage, chartStyle, stackStyle);
    const before = await boxes(browserPage);
    expect(before.plot.height).toBeGreaterThan(150);
    expect(before.after.top).toBeGreaterThanOrEqual(before.chart.bottom);

    // By keyboard, as the button keeps the focus it had (WebKit does not focus a button on a click).
    await browserPage.locator("#framed").getByRole("button", { name: "Show data" }).focus();
    await browserPage.keyboard.press("Enter");
    const button = browserPage.locator("#framed").getByRole("button", { name: "Hide data" });
    await expect(button).toHaveAttribute("aria-expanded", "true");
    const shown = await boxes(browserPage);
    // The chart keeps its size, and nothing moves under it.
    expect(shown.chart.height).toBe(before.chart.height);
    expect(shown.after.top).toBe(before.after.top);
    // The table is inside the chart's box, above the button, and well clear of the text after.
    expect(shown.holder.top).toBeGreaterThanOrEqual(shown.chart.top);
    expect(shown.holder.bottom).toBeLessThanOrEqual(shown.toggle.top);
    expect(shown.toggle.bottom).toBeLessThanOrEqual(shown.chart.bottom);
    expect(shown.holder.bottom).toBeLessThanOrEqual(shown.after.top);
    expect(shown.holder.left).toBeGreaterThanOrEqual(shown.chart.left);
    expect(shown.holder.right).toBeLessThanOrEqual(shown.chart.right);
    // The plot isn't squeezed beside it: it's gone while the table shows, and the table scrolls.
    expect(shown.plot.height).toBe(0);
    expect(shown.holder.height).toBeGreaterThan(150);
    expect(shown.scrolls).toBe(true);
    // The button is reachable, still named for what it does, and keeps the focus it had.
    await expect(button).toBeVisible();
    expect(await button.evaluate((element) => element === document.activeElement)).toBe(true);
    await expect(browserPage.locator("#framed").getByRole("region", { name: "Spending by month data" })).toBeVisible();

    // The last row is reachable by scrolling the table's own box, not the page.
    await browserPage.locator("#framed .spar-chart-table").locator("..").evaluate((holder) => holder.scrollTo(0, holder.scrollHeight));
    const last = await browserPage.locator("#framed .spar-chart-table tbody tr").last().evaluate((row) => row.getBoundingClientRect().bottom);
    expect(last).toBeLessThanOrEqual((await boxes(browserPage)).holder.bottom + 1);
    // The header row stays at the top of the table's box while the rows scroll under it.
    const headers = await browserPage.locator("#framed .spar-chart-table thead th").evaluateAll((cells) => {
      const top = cells[0]!.closest(".spar-chart-table")!.parentElement!.getBoundingClientRect().top;
      return cells.map((cell) => Math.abs(cell.getBoundingClientRect().top - top));
    });
    expect(headers).toHaveLength(3);
    for (const offset of headers) {
      expect(offset).toBeLessThanOrEqual(1);
    }

    await button.click();
    await expect(browserPage.locator("#framed").getByRole("button", { name: "Show data" })).toHaveAttribute("aria-expanded", "false");
    await expect(browserPage.locator("#framed .spar-chart-marks rect")).toHaveCount(24);
    const hidden = await boxes(browserPage);
    expect(hidden.chart.height).toBe(before.chart.height);
    expect(hidden.plot.height).toBeGreaterThan(150);
    expect(hidden.holder.width).toBeLessThanOrEqual(1);
    expect(problems).toEqual([]);
  });
}

for (const scheme of ["light", "dark"] as const) {
  test(`a framed chart showing its data, ${scheme}`, async ({ page: browserPage }) => {
    await browserPage.emulateMedia({ colorScheme: scheme });
    const problems = await open(browserPage);
    await stackWithChart(browserPage, "height: 340px", "");
    await browserPage.locator("#framed").getByRole("button", { name: "Show data" }).click();
    await expect(browserPage.locator("#framed").getByRole("button", { name: "Hide data" })).toBeVisible();
    // Taken without the focus ring, which depends on how the browser reports focus.
    await browserPage.evaluate(() => (document.activeElement as HTMLElement).blur());
    // Scrolled to the end, so the sticky header shows over the last rows.
    await browserPage.locator("#framed .spar-chart-table").locator("..").evaluate((holder) => holder.scrollTo(0, holder.scrollHeight));
    await expect(browserPage.locator("#stack")).toHaveScreenshot(`charts-data-${scheme}.png`);
    expect(problems).toEqual([]);
  });
}

test("each chart's data is a table, which Show data shows", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  await expect(browserPage.getByRole("figure", { name: "Spending", exact: true })).toBeVisible();
  const table = browserPage.getByRole("table", { name: "Spending", exact: true });
  await expect(table).toHaveCount(1);
  expect(await table.locator("tr").evaluateAll((rows) => rows.map((row) => row.textContent))).toEqual([
    "MonthFoodRentTravel",
    "Jan$400.00$1,200.00$150.00",
    "Feb$435.50$1,200.00$300.00",
    "Mar$471.00$1,200.00$450.00",
    "Apr$506.50$1,200.00$600.00",
  ]);
  // Hidden on screen, but there for assistive technology, until Show data.
  expect(await table.evaluate((element) => element.parentElement!.getBoundingClientRect().width)).toBeLessThanOrEqual(1);
  const toggle = browserPage.locator("#bars").getByRole("button", { name: "Show data" });
  await toggle.click();
  await expect(browserPage.locator("#bars").getByRole("button", { name: "Hide data" })).toHaveAttribute("aria-expanded", "true");
  expect((await table.boundingBox())!.width).toBeGreaterThan(100);
  // A single unnamed series is labeled by its value's name, and percents and years read as such.
  expect(await browserPage.getByRole("table", { name: "Growth rate" }).locator("tr").nth(1).textContent()).toBe("20225%");
  expect(problems).toEqual([]);
});

test("a chart redraws itself when its size changes", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  const width = () => browserPage.locator("#lines .spar-chart-plot > svg").evaluate((svg) => (svg as SVGSVGElement).viewBox.baseVal.width);
  const before = await width();
  await browserPage.locator("#gallery").evaluate((gallery) => {
    (gallery as HTMLElement).style.gridTemplateColumns = "320px 520px 320px";
  });
  await expect.poll(width).toBeGreaterThan(before + 150);
  expect(problems).toEqual([]);
});

/** Adds a chart drawn from `spec` to the page, 360 by 240, and waits for it to draw. */
async function addChart(browserPage: Page, id: string, spec: unknown): Promise<void> {
  await browserPage.evaluate(
    ({ id: chartId, spec: chartSpec }) => {
      const chart = document.createElement("spar-charts-chart");
      chart.id = chartId;
      chart.style.cssText = "width: 360px; height: 240px; margin: 16px;";
      document.body.append(chart);
      (chart as unknown as { spec: string }).spec = JSON.stringify(chartSpec);
    },
    { id, spec },
  );
  await browserPage.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
}

const worth = (fractionDigits?: number) => ({
  title: "Net worth",
  format: { style: "currency", currency: "USD", ...(fractionDigits === undefined ? {} : { fractionDigits }) },
  x: { label: "Year", kind: "category" },
  y: { label: "Worth" },
  series: [""],
  marks: [2026, 2027, 2028, 2029].map((year, index) => ({ type: "line", series: 0, x: String(year), y: String(1_000_000 + index * 62_549.8) })),
});

test("a currency's fraction digits apply to the table, the tooltip and the axis alike", async ({ page: browserPage }) => {
  await browserPage.emulateMedia({ colorScheme: "light" });
  const problems = await open(browserPage);
  await browserPage.evaluate(() => document.getElementById("gallery")?.remove());
  await addChart(browserPage, "whole", worth(0));
  await addChart(browserPage, "own", worth());
  const table = (id: string) => browserPage.locator(`#${id} table`);
  // The table.
  expect(await table("whole").locator("tr").evaluateAll((rows) => rows.map((row) => row.textContent))).toEqual([
    "YearWorth",
    "2026$1,000,000",
    "2027$1,062,550",
    "2028$1,125,100",
    "2029$1,187,649",
  ]);
  // The tooltip and the live region, from the keyboard.
  await browserPage.locator("#whole .spar-chart-plot").focus();
  await browserPage.keyboard.press("End");
  await expect(browserPage.locator("#whole [aria-live]")).toHaveText("2029: Worth $1,187,649");
  await expect(browserPage.locator("#whole .spar-chart-tooltip")).toHaveText("2029Worth: $1,187,649");
  // The axis shows no fraction.
  const ticks = await browserPage.locator("#whole .spar-chart-ticks text").allTextContents();
  expect(ticks.length).toBeGreaterThan(2);
  expect(ticks.filter((tick) => /\.\d/.test(tick))).toEqual([]);
  // Without a count, the currency's own digits show, as before.
  expect(await table("own").locator("tr").nth(4).textContent()).toBe("2029$1,187,649.40");
  await expect(browserPage.locator("#whole")).toHaveScreenshot("charts-fraction-digits.png");
  expect(problems).toEqual([]);
});

const percentiles = (tableColumns?: string[]) => ({
  title: "Projection",
  format: { style: "currency", currency: "USD", fractionDigits: 0 },
  x: { label: "Year", kind: "number" },
  y: { label: "90th percentile" },
  series: [""],
  ...(tableColumns === undefined ? {} : { tableColumns }),
  marks: [0, 1, 2, 3].flatMap((step) => [
    { type: "area", series: 0, x: 2026 + step, y: String(1_300_000 + step * 90_000), y0: String(900_000 + step * 30_000), label0: "10th percentile" },
    { type: "line", series: 0, x: 2026 + step, y: String(1_100_000 + step * 60_000), label: "Median" },
  ]),
});

test("a chart's table columns come in the order it names, in the table, the tooltip and the live region", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  await browserPage.evaluate(() => document.getElementById("gallery")?.remove());
  await addChart(browserPage, "plain", percentiles());
  await addChart(browserPage, "named", percentiles(["10th percentile", "Median", "90th percentile", "Missing"]));
  const rows = (id: string) => browserPage.locator(`#${id} table tr`).evaluateAll((all) => all.slice(0, 2).map((row) => row.textContent));
  // As the marks come: the range's two ends, then the line.
  expect(await rows("plain")).toEqual(["Year10th percentile90th percentileMedian", "2026$900,000$1,300,000$1,100,000"]);
  expect(await rows("named")).toEqual(["Year10th percentileMedian90th percentile", "2026$900,000$1,100,000$1,300,000"]);
  await browserPage.locator("#named .spar-chart-plot").focus();
  await browserPage.keyboard.press("Home");
  await expect(browserPage.locator("#named [aria-live]")).toHaveText("2026: 10th percentile $900,000, Median $1,100,000, 90th percentile $1,300,000");
  await expect(browserPage.locator("#named .spar-chart-tooltip")).toHaveText("202610th percentile: $900,000Median: $1,100,00090th percentile: $1,300,000");
  // A name that is no column's heading is warned about once, and ignored.
  expect(problems).toEqual([`[Spar] warning: a chart's tableColumns names "Missing", which is no column's heading; ignoring it`]);
});

test("no x label of a numeric or date axis is clipped at the chart's edges", async ({ page: browserPage }) => {
  const problems = await open(browserPage);
  await browserPage.evaluate(() => document.getElementById("gallery")?.remove());
  const years = (hidden: boolean) => ({
    ...worth(),
    x: { label: "Year", kind: "number" },
    ...(hidden ? { y: { label: "Worth", hidden: true } } : {}),
    marks: [2026, 2027, 2028, 2029].map((year, index) => ({ type: "line", series: 0, x: year, y: String(1_000_000 + index * 62_549.8) })),
  });
  const day = 86_400_000;
  const dated = {
    ...worth(),
    x: { label: "Day", kind: "date" },
    marks: [0, 1, 2, 3, 4].map((index) => ({ type: "line", series: 0, x: new Date(2026, 5, 1 + index * 7).getTime() + day * 0, y: String(1_000_000 + index * 62_549.8) })),
  };
  await addChart(browserPage, "years", years(false));
  await addChart(browserPage, "years-no-y", years(true));
  await addChart(browserPage, "days", dated);
  for (const id of ["years", "years-no-y", "days"]) {
    const outside = await browserPage.locator(`#${id}`).evaluate((chart) => {
      const box = chart.getBoundingClientRect();
      return [...chart.querySelectorAll(".spar-chart-ticks text")].flatMap((text) => {
        const each = text.getBoundingClientRect();
        // Sub-pixel tolerance for rounding in the text's box.
        return each.left < box.left - 0.5 || each.right > box.right + 0.5 ? [`${text.textContent} ${each.left.toFixed(1)}..${each.right.toFixed(1)} of ${box.left.toFixed(1)}..${box.right.toFixed(1)}`] : [];
      });
    });
    expect(outside, id).toEqual([]);
  }
  expect(problems).toEqual([]);
});
