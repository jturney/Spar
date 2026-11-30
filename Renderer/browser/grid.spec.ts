import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Grids, from `Tests/VisualFixtures/grid.bin`: screenshots in light and dark, and the tracks the
 * runtime sends. The geometry of the cases is checked by the layout fixtures.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/grid.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 440, height: 520 } });

    test("a settings panel and a table of figures", async ({ page }) => {
      await open(page);
      await expect(page.locator("#root")).toHaveScreenshot(`grid-${scheme}.png`);
    });
  });
}

test.describe("tracks", () => {
  test.use({ colorScheme: "light", viewport: { width: 440, height: 520 } });
  test.beforeEach(async ({ page }) => open(page));

  test("the value column takes the width the label column leaves", async ({ page }) => {
    const grid = page.locator(".spar-grid").first();
    const box = await grid.boundingBox();
    // The 400 px frame less 32 px of padding.
    expect(box?.width).toBe(368);
    const label = await page.getByText("Email", { exact: true }).boundingBox();
    const field = await page.getByRole("textbox", { name: "Email" }).boundingBox();
    expect(field).not.toBeNull();
    expect((field?.x ?? 0) + (field?.width ?? 0)).toBeCloseTo((box?.x ?? 0) + (box?.width ?? 0), 0);
    // The field starts after the widest label and the 8 px gap.
    const widest = await page.getByText("Alerts", { exact: true }).boundingBox();
    expect(field?.x).toBeCloseTo((widest?.x ?? 0) + (widest?.width ?? 0) + 8, 0);
    // The label column is trailing aligned: "Name" ends where "Alerts" does.
    const name = await page.getByText("Name", { exact: true }).boundingBox();
    expect((name?.x ?? 0) + (name?.width ?? 0)).toBeCloseTo((widest?.x ?? 0) + (widest?.width ?? 0), 0);
    expect((label?.x ?? 0) + (label?.width ?? 0)).toBeCloseTo((widest?.x ?? 0) + (widest?.width ?? 0), 0);
  });

  test("a note spans the columns and a divider spans the grid", async ({ page }) => {
    const grid = page.locator(".spar-grid").first();
    const box = await grid.boundingBox();
    const divider = await grid.locator(".spar-divider").boundingBox();
    expect(divider?.x).toBeCloseTo(box?.x ?? 0, 0);
    expect(divider?.width).toBeCloseTo(box?.width ?? 0, 0);
    expect(divider?.height).toBe(1);
    const note = await page.getByText("Changes apply the next time the app starts.").boundingBox();
    expect(note?.x).toBeCloseTo(box?.x ?? 0, 0);
  });

  test("numbers in the figures table end at the same edge", async ({ page }) => {
    const right = async (text: string) => {
      const box = await page.getByText(text, { exact: true }).boundingBox();
      return (box?.x ?? 0) + (box?.width ?? 0);
    };
    expect(await right("12")).toBeCloseTo(await right("3"), 0);
    expect(await right("4.50")).toBeCloseTo(await right("12.00"), 0);
    expect(await right("12.00")).toBeCloseTo(await right("90.00"), 0);
    expect(await right("Qty")).toBeCloseTo(await right("15"), 0);
  });
});
