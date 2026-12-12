import { expect, test, type Page } from "@playwright/test";
import { openRenderer } from "./harness.ts";

/**
 * A word too long for its column is broken where it no longer fits, so the Text stays inside the
 * column; a Text that keeps its line (`fixedSize`, a line limit of one) is unchanged. The markup
 * is the runtime's for a `Text` in a stack.
 */

test.use({ colorScheme: "light", viewport: { width: 400, height: 600 } });

const word = "declare_zero_tiled_tensor(intermediate=True)";

interface Measure {
  width: number;
  height: number;
  lineHeight: number;
  scrollWidth: number;
  parentWidth: number;
}

/** Lays out `markup` in a 150 px root and measures `#probe` and its parent. */
async function measure(page: Page, markup: string): Promise<Measure> {
  await openRenderer(page);
  await page.evaluate(() => document.fonts.ready);
  return page.evaluate((markup) => {
    const root = document.getElementById("root") as HTMLElement;
    root.style.width = "150px";
    root.innerHTML = markup;
    // The height of one line of a Text, from one holding a single character.
    const oneLine = () => {
      const line = document.createElement("div");
      line.className = "spar-text";
      line.textContent = "x";
      root.append(line);
      const height = line.getBoundingClientRect().height;
      line.remove();
      return height;
    };
    const probe = document.getElementById("probe") as HTMLElement;
    const rect = probe.getBoundingClientRect();
    return {
      // A limited Text has room for its ellipsis in padding that a negative margin takes back.
      width: rect.width - Number.parseFloat(getComputedStyle(probe).paddingInlineEnd),
      height: rect.height,
      lineHeight: oneLine(),
      scrollWidth: probe.scrollWidth,
      parentWidth: (probe.parentElement as HTMLElement).getBoundingClientRect().width,
    };
  }, markup);
}

test("an unbroken word wraps inside a column", async ({ page }) => {
  const m = await measure(page, `<div class="spar-vstack spar-align-leading"><div id="probe" class="spar-text">${word}</div></div>`);
  expect(m.width).toBeLessThanOrEqual(150);
  expect(m.scrollWidth).toBeLessThanOrEqual(150);
  expect(m.height).toBeGreaterThan(m.lineHeight * 1.5);
});

test("an unbroken word wraps inside a flexible frame", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-vstack spar-align-leading"><div class="spar-frame spar-frame-top-leading spar-fill-h"><div id="probe" class="spar-text">${word}</div></div></div>`,
  );
  expect(m.parentWidth).toBe(150);
  expect(m.width).toBeLessThanOrEqual(150);
  expect(m.height).toBeGreaterThan(m.lineHeight * 1.5);
});

test("a text in a column in a row wraps inside the column and its card", async ({ page }) => {
  // The classes the runtime sends: a fixed width blocks compress-h, so the frame has none.
  const m = await measure(
    page,
    `<div class="spar-hstack spar-align-top spar-compress-h"><div class="spar-frame spar-frame-top-leading spar-sized-h" style="width:120px"><div class="spar-vstack spar-align-leading spar-compress-h"><div id="probe" class="spar-padding spar-compress-h" style="padding:10px"><div class="spar-text spar-compress-h" id="word">${word}</div></div></div></div></div>`,
  );
  expect(m.width).toBeLessThanOrEqual(120);
  const text = await page.evaluate(() => (document.getElementById("word") as HTMLElement).getBoundingClientRect().width);
  expect(text).toBeLessThanOrEqual(100);
});

test("a text in a flexible column in a row wraps inside it", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-hstack spar-align-top"><div class="spar-frame spar-frame-top-leading spar-fill-h spar-compress-h"><div class="spar-vstack spar-align-leading spar-compress-h"><div id="probe" class="spar-padding spar-compress-h" style="padding:10px"><div class="spar-text spar-compress-h" id="word">${word}</div></div></div></div></div>`,
  );
  expect(m.width).toBeLessThanOrEqual(150);
});

test("a text in a padded child of a row keeps its words whole", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-hstack spar-align-top"><div id="probe" class="spar-padding spar-compress-h" style="padding:10px"><div class="spar-text spar-compress-h">Tag1</div></div><div class="spar-padding spar-compress-h" style="padding:10px"><div class="spar-text spar-compress-h">Tag2</div></div><div class="spar-padding spar-compress-h" style="padding:10px"><div class="spar-text spar-compress-h">${word}</div></div></div>`,
  );
  expect(m.height).toBeCloseTo(m.lineHeight + 20, 0);
});

test("a row keeps a compressible text at its longest word, as before", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-hstack spar-align-top"><div id="probe" class="spar-text spar-compress-h">${word}</div><div class="spar-text">tail</div></div>`,
  );
  expect(m.width).toBeGreaterThan(150);
  expect(m.height).toBeCloseTo(m.lineHeight, 0);
});

test("a row's text wraps at its words and keeps its longest word whole", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-hstack spar-align-top"><div id="probe" class="spar-text spar-compress-h">short words ${word} more words</div><div class="spar-text">tail</div></div>`,
  );
  expect(m.height).toBeGreaterThan(m.lineHeight * 1.5);
});

test("a text with a limit of two wraps the word and stops at two lines", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-vstack spar-align-leading"><div id="probe" class="spar-text spar-line-limited" style="--spar-line-limit: 2">${word}${word}</div></div>`,
  );
  expect(m.width).toBeLessThanOrEqual(150);
  expect(m.height).toBeCloseTo(m.lineHeight * 2, 0);
});

test("a text with a limit of one stays on its line and is cut", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-vstack spar-align-leading"><div id="probe" class="spar-text spar-line-limited spar-line-limit-one">${word}</div></div>`,
  );
  expect(m.width).toBeLessThanOrEqual(150);
  expect(m.height).toBeCloseTo(m.lineHeight, 0);
});

test("a fixed-size text keeps its line", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-vstack spar-align-leading"><div class="spar-fixed-size spar-fixed-h spar-fixed-v"><div id="probe" class="spar-text">${word}</div></div></div>`,
  );
  expect(m.width).toBeGreaterThan(150);
  expect(m.height).toBeCloseTo(m.lineHeight, 0);
});
