import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Toggle styles and control sizes, from `Tests/VisualFixtures/toggles.bin`: screenshots in
 * light and dark, focus, and the geometry the styles and sizes give.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/toggles.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 520, height: 420 } });

    test.beforeEach(async ({ page }) => open(page));

    test("toggle styles and control sizes", async ({ page }) => {
      await expect(page.locator("#root")).toHaveScreenshot(`toggles-${scheme}.png`);
    });

    test("keyboard focus on a checkbox", async ({ page }) => {
      await page.keyboard.press("Shift");
      const checkbox = page.getByRole("checkbox", { name: "Unchecked" });
      await checkbox.focus();
      await expect(checkbox).toBeFocused();
      await expect(page.locator("#root")).toHaveScreenshot(`toggles-focus-${scheme}.png`);
    });
  });
}

test.describe("geometry", () => {
  test.use({ colorScheme: "light", viewport: { width: 520, height: 420 } });
  test.beforeEach(async ({ page }) => open(page));

  test("a checkbox is a box before its title, with the check mark only when checked", async ({ page }) => {
    const checked = page.getByRole("checkbox", { name: "Checked", exact: true });
    const unchecked = page.getByRole("checkbox", { name: "Unchecked" });
    const box = await checked.evaluate((element) => {
      const computed = getComputedStyle(element, "::after");
      return { order: computed.order, width: computed.width, height: computed.height };
    });
    expect(box).toEqual({ order: "-1", width: "16px", height: "16px" });
    expect(await checked.evaluate((element) => getComputedStyle(element, "::before").opacity)).toBe("1");
    expect(await unchecked.evaluate((element) => getComputedStyle(element, "::before").opacity)).toBe("0");
    // The box is at the start of the line, before the title.
    const [button, title] = await checked.evaluate((element) => {
      const range = document.createRange();
      range.selectNodeContents(element);
      return [element.getBoundingClientRect().left, range.getBoundingClientRect().left];
    });
    expect(title).toBeGreaterThan((button ?? 0) + 16);
  });

  test("a control size sets the height of what is inside", async ({ page }) => {
    const heights: number[] = [];
    for (const name of ["Small", "Regular", "Large"]) {
      const row = page.locator(".spar-hstack").filter({ has: page.getByRole("button", { name, exact: true }) });
      const button = row.getByRole("button", { name, exact: true });
      const box = await button.boundingBox();
      heights.push(box?.height ?? 0);
      const field = await row.locator("input").boundingBox();
      expect(field?.height).toBe(box?.height);
    }
    expect(heights).toEqual([24, 32, 40]);
  });

});
