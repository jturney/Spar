import { expect, test, type Locator, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Views at their ideal size, from `Tests/VisualFixtures/fixedsize.bin`: `.fixedSize()` keeps a
 * text on its line and a picker at its widest option whatever the row or column offers. The
 * outcomes depend on the font, so each is measured against the same view's width on one line.
 */

test.use({ colorScheme: "light", viewport: { width: 400, height: 1200 } });

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/fixedsize.bin"), { width: "auto", height: "auto" })).toEqual([]);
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

test.beforeEach(async ({ page }) => open(page));

test("a fixed text keeps its line and the row overflows, where an unfixed one wraps", async ({ page }) => {
  const fixedRow = after(page, "Fixed in a row");
  const fixedText = fixedRow.locator(".spar-fixed-size > .spar-text");
  const fixedButton = fixedRow.getByRole("button", { name: "Publish" });
  const fixedRowBox = await box(fixedRow);
  const fixedTextBox = await box(fixedText);

  expect(fixedRowBox.width).toBeCloseTo(300, 1);
  expect(fixedTextBox.width).toBeCloseTo(await oneLineWidth(fixedText), 1);
  expect(fixedTextBox.height).toBeCloseTo(await lineHeight(fixedText), 0);
  expect(fixedTextBox.width).toBeGreaterThan(fixedRowBox.width);
  // The button does not give up width, so the row overflows on both sides, centered.
  expect((await box(fixedButton)).width).toBeCloseTo(await oneLineWidth(fixedButton), 1);
  expect(fixedTextBox.x).toBeLessThan(fixedRowBox.x);
  expect((await box(fixedButton)).right).toBeGreaterThan(fixedRowBox.right);

  const row = after(page, "Compressing in a row");
  const text = row.locator(":scope > .spar-text");
  const rowBox = await box(row);
  expect((await box(text)).width).toBeLessThan(rowBox.width);
  expect((await box(text)).height).toBeGreaterThan(1.5 * (await lineHeight(text)));
  expect((await box(row.getByRole("button", { name: "Publish" }))).right).toBeCloseTo(rowBox.right, 1);
});

test("a text fixed horizontally stays on its line", async ({ page }) => {
  const row = after(page, "Horizontal only");
  const text = row.locator(".spar-fixed-size > .spar-text");
  const textBox = await box(text);
  expect(textBox.width).toBeCloseTo(await oneLineWidth(text), 1);
  expect(textBox.height).toBeCloseTo(await lineHeight(text), 0);
});

test("a text fixed vertically wraps to its width and keeps every line", async ({ page }) => {
  const frame = after(page, "Vertical only");
  const wrapper = frame.locator(".spar-fixed-size");
  const text = wrapper.locator(".spar-text");
  const frameBox = await box(frame);
  const wrapperBox = await box(wrapper);
  const textBox = await box(text);
  expect(frameBox.width).toBeCloseTo(150, 1);
  expect(textBox.width).toBeLessThanOrEqual(150.5);
  expect(textBox.height).toBeGreaterThan(2.5 * (await lineHeight(text)));
  expect(wrapperBox.height).toBeCloseTo(textBox.height, 1);
  // The frame is shorter than the text, which overflows it equally above and below.
  expect(frameBox.height).toBeCloseTo(20, 1);
  expect(wrapperBox.y + wrapperBox.height / 2).toBeCloseTo(frameBox.y + frameBox.height / 2, 1);
});

test("a menu picker fixed in a narrow column keeps its widest option, unfixed it is cut", async ({ page }) => {
  const fixed = after(page, "A fixed picker").locator(".spar-picker-button");
  const unfixed = after(page, "An unfixed picker").locator(".spar-picker-button");
  const fixedWidth = (await box(fixed)).width;
  expect(fixedWidth).toBeCloseTo(await oneLineWidth(fixed), 1);
  expect(fixedWidth).toBeGreaterThan(150);
  expect((await box(unfixed)).width).toBeCloseTo(150, 1);
  const cut = (button: Locator) =>
    button.evaluate((element) => {
      const value = element.querySelector(".spar-picker-value") as HTMLElement;
      return value.scrollWidth > value.clientWidth;
    });
  expect(await cut(fixed)).toBe(false);
  expect(await cut(unfixed)).toBe(true);
});
