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

// A Text keeps its newlines and its runs of spaces, as SwiftUI's does.
const snippet = "alpha(x)\n  beta(y)\n    gamma(z)";

/** Where each line of `#probe`'s text starts its first visible character, from the probe's left edge. */
async function lines(page: Page, markup: string): Promise<{ count: number; left: number[]; width: number; height: number; lineHeight: number }> {
  const m = await measure(page, markup);
  const left = await page.evaluate(() => {
    const probe = document.getElementById("probe") as HTMLElement;
    const origin = probe.getBoundingClientRect().left;
    const walker = document.createTreeWalker(probe, NodeFilter.SHOW_TEXT);
    const starts: number[] = [];
    let atLineStart = true;
    for (let node = walker.nextNode() as Text | null; node; node = walker.nextNode() as Text | null) {
      const text = node.data;
      for (let i = 0; i < text.length; i++) {
        const ch = text.charAt(i);
        if (ch === "\n") {
          atLineStart = true;
        } else if (atLineStart && ch !== " ") {
          const range = document.createRange();
          range.setStart(node, i);
          range.setEnd(node, i + 1);
          starts.push(Math.round(range.getBoundingClientRect().left - origin));
          atLineStart = false;
        }
      }
    }
    return starts;
  });
  return { count: left.length, left, width: m.width, height: m.height, lineHeight: m.lineHeight };
}

test("a text keeps its newlines and the indents after them", async ({ page }) => {
  const m = await lines(
    page,
    `<div class="spar-vstack spar-align-leading"><div class="spar-fixed-size spar-fixed-h spar-fixed-v"><div id="probe" class="spar-text spar-text-pre spar-font-mono">${snippet}</div></div></div>`,
  );
  expect(m.count).toBe(3);
  // The monospaced line is a little taller than the proportional one measured.
  expect(m.height).toBeGreaterThan(m.lineHeight * 2.5);
  expect(m.height).toBeLessThan(m.lineHeight * 3.5);
  // Two spaces of the monospaced font are the step from one indent to the next.
  const [l0 = -1, l1 = -1, l2 = -1] = m.left;
  expect(l0).toBe(0);
  expect(Math.abs(l2 - l1 - (l1 - l0))).toBeLessThanOrEqual(1.5);
  expect(l1).toBeGreaterThan(5);
});

test("the runs of a text keep their newlines and spaces too", async ({ page }) => {
  const m = await lines(
    page,
    `<div class="spar-vstack spar-align-leading"><div class="spar-fixed-size spar-fixed-h spar-fixed-v"><div id="probe" class="spar-text spar-text-pre"><span class="spar-run spar-run-mono">alpha(x)\n  beta(y)</span><span class="spar-run spar-run-mono spar-run-bold">\n    gamma(z)</span></div></div></div>`,
  );
  expect(m.count).toBe(3);
  expect(m.height).toBeGreaterThan(m.lineHeight * 2.5);
  const [, l1 = -1, l2 = -1] = m.left;
  expect(l1).toBeGreaterThan(0);
  expect(l2).toBeGreaterThan(l1);
});

test("a fixed-size text with newlines is as wide as its longest line", async ({ page }) => {
  const long = "x".repeat(40);
  const m = await measure(
    page,
    `<div class="spar-vstack spar-align-leading"><div class="spar-fixed-size spar-fixed-h spar-fixed-v"><div id="probe" class="spar-text spar-text-pre spar-font-mono">${long}\nab\nabc</div></div></div>`,
  );
  const single = await measure(
    page,
    `<div class="spar-vstack spar-align-leading"><div class="spar-fixed-size spar-fixed-h spar-fixed-v"><div id="probe" class="spar-text spar-text-pre spar-font-mono">${long}</div></div></div>`,
  );
  expect(m.width).toBeGreaterThan(150);
  expect(m.width).toBeCloseTo(single.width, 0);
  expect(m.height).toBeGreaterThan(m.lineHeight * 2.5);
  expect(m.height).toBeLessThan(m.lineHeight * 3.5);
});

test("a text with a limit of two shows two of its three lines", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-vstack spar-align-leading"><div id="probe" class="spar-text spar-text-pre spar-line-limited" style="--spar-line-limit: 2">a\nb\nc</div></div>`,
  );
  expect(m.height).toBeCloseTo(m.lineHeight * 2, 0);
});

test("a text with a limit of one shows only its first line", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-vstack spar-align-leading"><div id="probe" class="spar-text spar-text-pre spar-line-limited spar-line-limit-one">first line\nsecond line\nthird</div></div>`,
  );
  expect(m.height).toBeCloseTo(m.lineHeight, 0);
  const rects = await page.evaluate(() => {
    const probe = document.getElementById("probe") as HTMLElement;
    const range = document.createRange();
    range.selectNodeContents(probe);
    const box = probe.getBoundingClientRect();
    // Text past the first line is clipped: no visible line box lies inside the element but the first.
    return Array.from(range.getClientRects()).filter((r) => r.width > 0 && r.top >= box.top - 1 && r.bottom <= box.bottom + 1).length;
  });
  expect(rects).toBe(1);
});

test("a text keeps its spaces and a long word still breaks in a row", async ({ page }) => {
  const m = await measure(
    page,
    `<div class="spar-hstack spar-align-top"><div id="probe" class="spar-text spar-text-pre" style="width:100px">${word}</div></div>`,
  );
  expect(m.scrollWidth).toBeLessThanOrEqual(150);
  expect(m.height).toBeGreaterThan(m.lineHeight * 1.5);
});

test("the spaces where a centered text wraps do not shift its lines", async ({ page }) => {
  await measure(
    page,
    `<div class="spar-vstack spar-align-leading"><div id="probe" class="spar-text spar-text-pre spar-text-align-center" style="width:100px">aaaa bbbb cccc dddd eeee</div></div>`,
  );
  const offsets = await page.evaluate(() => {
    const probe = document.getElementById("probe") as HTMLElement;
    const box = probe.getBoundingClientRect();
    const node = probe.firstChild as Text;
    const out: number[] = [];
    // The ink of each word: the left of its first letter and the right of its last.
    for (const m of node.data.matchAll(/\S+/g)) {
      const range = document.createRange();
      range.setStart(node, m.index);
      range.setEnd(node, m.index + m[0].length);
      const r = range.getBoundingClientRect();
      out.push(Math.round(r.top * 10) / 10, r.left - box.left, box.right - r.right);
    }
    return out;
  });
  // For each line, the first word's left margin and the last word's right margin are equal.
  const byLine = new Map<number, { left: number; right: number }[]>();
  for (let i = 0; i < offsets.length; i += 3) {
    const top = offsets[i] ?? 0;
    const row = byLine.get(top) ?? [];
    row.push({ left: offsets[i + 1] ?? 0, right: offsets[i + 2] ?? 0 });
    byLine.set(top, row);
  }
  expect(byLine.size).toBeGreaterThan(1);
  for (const row of byLine.values()) {
    expect(Math.abs((row[0]?.left ?? 0) - (row[row.length - 1]?.right ?? 0))).toBeLessThanOrEqual(1.5);
  }
});
