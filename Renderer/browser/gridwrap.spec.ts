import { expect, test, type Page } from "@playwright/test";
import { openRenderer } from "./harness.ts";

/**
 * A grid's columns never go below their cells' longest word, and a cell is never drawn over by
 * its neighbour: a grid that does not fit its box is wider than the box. The markup is the
 * runtime's for a `Grid`.
 */

test.use({ colorScheme: "light", viewport: { width: 600, height: 600 } });

interface Cell {
  left: number;
  right: number;
  top: number;
  bottom: number;
  height: number;
  text: string;
}

interface Measured {
  cells: Cell[][];
  lineHeight: number;
  grid: { width: number; scrollWidth: number };
  parentWidth: number;
}

/** Lays out `markup` in a root of the given width and measures the cells of each grid row. */
async function measure(page: Page, markup: string, width = 550): Promise<Measured> {
  await openRenderer(page);
  await page.evaluate(() => document.fonts.ready);
  return page.evaluate(
    ({ markup, width }) => {
      const root = document.getElementById("root") as HTMLElement;
      root.style.width = `${width}px`;
      root.innerHTML = markup;
      const grid = root.querySelector(".spar-grid") as HTMLElement;
      const line = document.createElement("div");
      line.className = "spar-text";
      line.textContent = "x";
      root.append(line);
      const lineHeight = line.getBoundingClientRect().height;
      line.remove();
      const cells = [...grid.querySelectorAll(".spar-grid-row")].map((row) =>
        [...row.children].map((cell) => {
          const rect = cell.getBoundingClientRect();
          return {
            left: rect.left,
            right: rect.right,
            top: rect.top,
            bottom: rect.bottom,
            height: rect.height,
            text: cell.textContent ?? "",
          };
        }),
      );
      return {
        cells,
        lineHeight,
        grid: { width: grid.getBoundingClientRect().width, scrollWidth: grid.scrollWidth },
        parentWidth: (grid.parentElement as HTMLElement).getBoundingClientRect().width,
      };
    },
    { markup, width },
  );
}

/** Every cell's box clear of every other's, within a row and between rows. */
function expectNoOverlap(m: Measured): void {
  const all = m.cells.flat();
  for (const [i, a] of all.entries()) {
    for (const b of all.slice(i + 1)) {
      const across = Math.min(a.right, b.right) - Math.max(a.left, b.left);
      const down = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top);
      expect(across > 0.5 && down > 0.5, `"${a.text}" and "${b.text}" overlap`).toBe(false);
    }
  }
}

const text = (content: string) => `<span class="spar-text spar-compress-h">${content}</span>`;
const limited = (content: string) =>
  `<span class="spar-text spar-line-limited spar-line-limit-one spar-compress-h" style="--spar-line-limit:1">${content}</span>`;
const row = (cells: string[]) => `<div class="spar-grid-row spar-fill-h spar-compress-h">${cells.join("")}</div>`;
const grid = (columns: string, rows: string[]) =>
  `<div class="spar-grid spar-grid-align-center spar-compress-h" style="grid-template-columns:${columns}">${rows.join("")}</div>`;

const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec", "Total"];

test("a grid of short figures keeps each column at its longest word and overflows its box", async ({ page }) => {
  const label = (content: string) =>
    `<div class="spar-frame spar-frame-center spar-sized-h" style="width:150px">${limited(content)}</div>`;
  const rows = [
    row([label("Item"), ...months.map(text)]),
    row([label("Subscriptions and services"), ...months.map((_, i) => text(`$${8 + i},167`))]),
    row([label("Rent"), ...months.map((_, i) => (i % 4 === 0 ? limited(`$${i},500`) : text(`$${i},500`)))]),
  ];
  const m = await measure(page, grid(`auto ${"auto ".repeat(13)}`.trim(), rows));
  expectNoOverlap(m);
  for (const cell of m.cells[0]!.slice(1)) {
    expect(cell.height, `"${cell.text}" kept its word whole`).toBeCloseTo(m.lineHeight, 0);
  }
  for (const cell of m.cells[1]!.slice(1)) {
    expect(cell.height, `"${cell.text}" kept its word whole`).toBeCloseTo(m.lineHeight, 0);
    expect(cell.right - cell.left).toBeGreaterThan(30);
  }
  // The columns cannot fit 550 px, so the grid is wider than its box and can be scrolled.
  expect(m.cells[0]!.at(-1)!.right).toBeGreaterThan(550);
  expect(m.grid.scrollWidth).toBeGreaterThan(m.parentWidth);
});

test("a grid that fits keeps every column at the width of its widest cell", async ({ page }) => {
  const m = await measure(
    page,
    grid("auto auto auto", [row([text("Item"), text("Jan"), text("Feb")]), row([text("Rent"), text("$1,500"), text("$1,500")])]),
  );
  expectNoOverlap(m);
  for (const cells of m.cells) for (const cell of cells) expect(cell.height).toBeCloseTo(m.lineHeight, 0);
  expect(m.grid.scrollWidth).toBeLessThanOrEqual(m.parentWidth);
});

test("a six column grid does not draw over a one-line cell or push its controls out", async ({ page }) => {
  const button = (label: string) =>
    `<button class="spar-button" type="button"><span class="spar-text spar-compress-h">${label}</span></button>`;
  const cells = (name: string, tag: string, longer: string, date: string) =>
    row([
      text(name),
      limited(tag),
      `<div class="spar-frame spar-frame-center spar-capped-h spar-fill-h spar-compress-h" style="max-width:220px">${limited(longer)}</div>`,
      text(date),
      `<div class="spar-hstack spar-align-center">${button("Edit")}${button("Remove")}</div>`,
      `<div class="spar-frame spar-frame-center spar-sized-h" style="width:260px"><input class="spar-textfield spar-fill-h" type="text" placeholder="Note"></div>`,
    ]);
  const rows = [
    row(["Name", "Category", "Description", "Date", "Actions", "Note"].map(text)),
    cells("Alpha", "Utilities", "Monthly utilities and other recurring bills", "2026-01-15"),
    cells("Beta", "Travel", "Flights", "2026-02-03"),
  ];
  const m = await measure(page, grid("auto auto 1fr auto auto auto", rows), 553);
  expectNoOverlap(m);
  for (const cells of m.cells) {
    // A one-line cell keeps room for its ellipsis at least.
    expect(cells[1]!.right - cells[1]!.left).toBeGreaterThanOrEqual(10);
    expect(cells[2]!.right - cells[2]!.left).toBeGreaterThanOrEqual(10);
  }
  for (const cell of m.cells[0]!) {
    expect(cell.height, `"${cell.text}" kept its word whole`).toBeCloseTo(m.lineHeight, 0);
  }
  // The controls are inside the grid: the grid is as wide as its columns.
  const last = m.cells[1]!.at(-1)!;
  expect(last.right).toBeLessThanOrEqual(m.cells[1]![0]!.left + m.grid.scrollWidth + 0.5);
});

test("a text in a cell whose frame fixes the width still breaks to it", async ({ page }) => {
  const long = "declare_zero_tiled_tensor(intermediate=True)";
  const m = await measure(
    page,
    grid("auto auto", [
      row([
        text("Name"),
        `<div class="spar-frame spar-frame-center spar-sized-h" style="width:100px"><span class="spar-text spar-compress-h">${long}</span></div>`,
      ]),
    ]),
  );
  expect(m.cells[0]![1]!.right - m.cells[0]![1]!.left).toBeCloseTo(100, 0);
  expect(m.cells[0]![1]!.height).toBeGreaterThan(m.lineHeight * 1.5);
});

test("a text in a flexible column breaks to the space it has", async ({ page }) => {
  const m = await measure(
    page,
    grid("auto 1fr", [
      row([
        text("Name"),
        `<div class="spar-frame spar-frame-center spar-fill-h spar-compress-h"><span class="spar-text spar-compress-h">some words that need more than the space this column has left to share</span></div>`,
      ]),
    ]),
    200,
  );
  expectNoOverlap(m);
  expect(m.cells[0]![1]!.right).toBeLessThanOrEqual(200.5);
  expect(m.cells[0]![1]!.height).toBeGreaterThan(m.lineHeight * 1.5);
});
