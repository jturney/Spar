import { expect, test } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Screenshots of every primitive, from `Tests/VisualFixtures/gallery.bin`, in light and dark,
 * at rest and with keyboard focus, and of a sheet and an alert. A change to how anything looks fails until its new
 * screenshot is reviewed and committed (`npx playwright test --update-snapshots`).
 */

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 480, height: 800 } });

    test.beforeEach(async ({ page }) => {
      await openRenderer(page);
      expect(await applyFrame(page, fixture("VisualFixtures/gallery.bin"), { width: "auto", height: "auto" })).toEqual([]);
      await page.evaluate(() => document.fonts.ready);
      expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
    });

    test("every primitive", async ({ page }) => {
      await expect(page.locator("#root")).toHaveScreenshot(`gallery-${scheme}.png`);
    });

    for (const [name, locate] of [
      ["button", "role=button[name='Save']"],
      ["toggle", "role=switch[name='Monthly summary']"],
      ["field", "role=textbox[name='Name']"],
    ] as const) {
      test(`keyboard focus on a ${name}`, async ({ page }) => {
        // A key press first, so the browser treats the focus as keyboard focus and shows the ring.
        await page.keyboard.press("Shift");
        await page.locator(locate).focus();
        await expect(page.locator(locate)).toBeFocused();
        await expect(page.locator("#root")).toHaveScreenshot(`focus-${name}-${scheme}.png`);
      });
    }
  });
}

/** Sheets and alerts sit in the page's top layer over a dimmed page, so the whole viewport is shot. */
for (const scheme of ["light", "dark"] as const) {
  test.describe(`${scheme} dialogs`, () => {
    test.use({ colorScheme: scheme, viewport: { width: 640, height: 480 } });

    for (const name of ["sheet", "alert"] as const) {
      test(`a ${name}`, async ({ page }) => {
        await openRenderer(page);
        expect(await applyFrame(page, fixture(`VisualFixtures/${name}.bin`), { width: 640, height: 480 })).toEqual([]);
        await page.evaluate(() => document.fonts.ready);
        await expect(page.locator("dialog")).toHaveJSProperty("open", true);
        await expect(page).toHaveScreenshot(`${name}-${scheme}.png`);
      });
    }
  });
}
