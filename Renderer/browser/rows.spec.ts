import { expect, test, type Locator, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Rows whose children don't fit, from `Tests/VisualFixtures/rows.bin`: compressible children
 * (text, a menu picker, a grid, the content of a context menu) give up width in proportion to
 * their widths, so the row fits, and rows that fit keep their lines.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/rows.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

/** The view that follows a heading. */
function after(page: Page, heading: string): Locator {
  return page.getByText(heading, { exact: true }).locator("xpath=following-sibling::*[1]");
}

/** The width of an element's content on one line, measured by letting it take that width. */
function oneLineWidth(locator: Locator): Promise<number> {
  return locator.evaluate((element) => {
    const style = (element as HTMLElement).style;
    const saved = style.cssText;
    style.flexShrink = "0";
    style.minWidth = "max-content";
    const width = element.getBoundingClientRect().width;
    style.cssText = saved;
    return width;
  });
}

async function box(locator: Locator): Promise<{ x: number; y: number; width: number; height: number; right: number }> {
  const rect = (await locator.boundingBox())!;
  return { ...rect, right: rect.x + rect.width };
}

/** The line height of a text, in pixels. */
function lineHeight(locator: Locator): Promise<number> {
  return locator.evaluate((element) => Number.parseFloat(getComputedStyle(element).lineHeight));
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 400, height: 1200 } });

    test("a text beside a button in a group box", async ({ page }) => {
      await open(page);
      await expect(after(page, "Beside a button")).toHaveScreenshot(`rows-text-${scheme}.png`);
    });

    test("a menu picker beside a label", async ({ page }) => {
      await open(page);
      await expect(after(page, "A picker")).toHaveScreenshot(`rows-picker-${scheme}.png`);
    });
  });
}

test.describe("a row whose children don't fit", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 1200 } });
  test.beforeEach(async ({ page }) => open(page));

  test("a text beside a Spacer and a button wraps, and the button ends at the row's edge", async ({ page }) => {
    const group = after(page, "Beside a button");
    const row = group.locator(".spar-hstack").first();
    const text = row.locator(":scope > .spar-text");
    const button = row.getByRole("button", { name: "Publish" });
    const groupBox = await box(group);
    const rowBox = await box(row);
    const textBox = await box(text);
    const buttonBox = await box(button);

    expect(groupBox.width).toBeCloseTo(300, 1);
    expect(rowBox.x).toBeGreaterThanOrEqual(groupBox.x);
    expect(rowBox.right).toBeLessThanOrEqual(groupBox.right);
    expect(textBox.x).toBeCloseTo(rowBox.x, 1);
    expect(buttonBox.right).toBeCloseTo(rowBox.right, 1);
    expect(textBox.height).toBeGreaterThan(1.5 * (await lineHeight(text)));
    // The button keeps its width, and the Spacer keeps its 8 px minimum between the two.
    expect(buttonBox.width).toBeCloseTo(await oneLineWidth(button), 1);
    const spacer = await box(row.locator(":scope > .spar-spacer"));
    expect(spacer.width).toBeCloseTo(8, 1);
  });

  test("two texts give up width in proportion to their one-line widths", async ({ page }) => {
    const row = after(page, "Two texts");
    const texts = row.locator(":scope > .spar-text");
    const first = texts.nth(0);
    const second = texts.nth(1);
    const lines = [await oneLineWidth(first), await oneLineWidth(second)];
    const rowBox = await box(row);
    const deficit = lines[0]! + lines[1]! + 8 - rowBox.width;
    expect(deficit).toBeGreaterThan(0);
    const widths = [(await box(first)).width, (await box(second)).width];
    const total = lines[0]! + lines[1]!;
    expect(widths[0]).toBeCloseTo(lines[0]! - (deficit * lines[0]!) / total, 0);
    expect(widths[1]).toBeCloseTo(lines[1]! - (deficit * lines[1]!) / total, 0);
    expect(rowBox.width).toBeCloseTo(300, 1);
  });

  test("a menu picker gives up width beside its label and cuts its title", async ({ page }) => {
    const row = after(page, "A picker");
    const label = row.locator(":scope > .spar-text");
    const button = row.getByRole("button", { name: /^Scope: Archived/ });
    const rowBox = await box(row);
    const labelBox = await box(label);
    const buttonBox = await box(button);
    expect(rowBox.width).toBeCloseTo(300, 1);
    expect(labelBox.width).toBeCloseTo(await oneLineWidth(label), 1);
    expect(buttonBox.x).toBeCloseTo(labelBox.right + 8, 1);
    expect(buttonBox.right).toBeCloseTo(rowBox.right, 1);
    const cut = await button.evaluate((element) => {
      const value = element.querySelector(".spar-picker-value") as HTMLElement;
      return { overflowing: value.scrollWidth > value.clientWidth, ellipsis: getComputedStyle(value).textOverflow };
    });
    expect(cut).toEqual({ overflowing: true, ellipsis: "ellipsis" });
  });

  test("a grid of text gives up width beside a button, and its columns wrap", async ({ page }) => {
    const row = after(page, "A grid");
    const grid = row.locator(":scope > .spar-grid");
    const button = row.getByRole("button", { name: "Open" });
    const rowBox = await box(row);
    const gridBox = await box(grid);
    const buttonBox = await box(button);
    expect(rowBox.width).toBeCloseTo(300, 1);
    expect(gridBox.right + 8).toBeCloseTo(buttonBox.x, 1);
    expect(buttonBox.right).toBeCloseTo(rowBox.right, 1);
    const cells = grid.locator(".spar-text");
    for (const cell of await cells.all()) {
      const cellBox = await box(cell);
      expect(cellBox.right).toBeLessThanOrEqual(gridBox.right + 0.5);
    }
    // The wider column wraps.
    const wide = cells.nth(1);
    expect((await box(wide)).height).toBeGreaterThan(1.5 * (await lineHeight(wide)));
  });

  test("a text beside a horizontal scroll view wraps, and the scroll view is at the row's end and scrolls", async ({ page }) => {
    const row = after(page, "A scroll view");
    const text = row.locator(":scope > .spar-text");
    const scroll = row.locator(":scope > .spar-scroll");
    const rowBox = await box(row);
    const textBox = await box(text);
    expect(rowBox.width).toBeCloseTo(300, 1);
    expect(textBox.x).toBeCloseTo(rowBox.x, 1);
    expect(textBox.height).toBeGreaterThan(1.5 * (await lineHeight(text)));
    // The scroll view is flexible: it starts from nothing, so in a row whose children don't fit
    // it is left nothing but its own padding, at the row's end, and its content scrolls. Its box
    // is padded by the focus ring's extent and pulled back by the same margin.
    const scrollBox = await box(scroll);
    expect(scrollBox.right - 4).toBeCloseTo(rowBox.right, 1);
    expect(scrollBox.width).toBeCloseTo(8, 1);
    expect(await scroll.evaluate((element) => element.scrollWidth > element.clientWidth)).toBe(true);
  });

  test("a text under a context menu gives up width as any text does", async ({ page }) => {
    const row = after(page, "A context menu");
    const text = row.locator(".spar-text").first();
    const button = row.getByRole("button", { name: "Open" });
    const rowBox = await box(row);
    const textBox = await box(text);
    const buttonBox = await box(button);
    expect(rowBox.width).toBeCloseTo(300, 1);
    expect(textBox.x).toBeCloseTo(rowBox.x, 1);
    expect(buttonBox.right).toBeCloseTo(rowBox.right, 1);
    expect(textBox.height).toBeGreaterThan(1.5 * (await lineHeight(text)));
  });
});

test.describe("a row whose children fit", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 1200 } });
  test.beforeEach(async ({ page }) => open(page));

  test("keeps each text on its line, beside a Spacer or a text field", async ({ page }) => {
    const first = after(page, "Rows that fit");
    const second = first.locator("xpath=following-sibling::*[1]");
    for (const row of [first, second]) {
      const text = row.locator(":scope > .spar-text");
      const textBox = await box(text);
      expect(textBox.width).toBeCloseTo(await oneLineWidth(text), 1);
      expect(textBox.height).toBeCloseTo(await lineHeight(text), 0);
      expect((await box(row)).width).toBeCloseTo(300, 1);
    }
  });
});
