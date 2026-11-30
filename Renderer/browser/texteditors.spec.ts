import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Text editors, from `Tests/VisualFixtures/texteditors.bin`: screenshots in light and dark, and
 * growth to the most lines and then scrolling, with the engine's own `field-sizing: content` and
 * with the renderer's script fallback. Both engines installed for these tests have the CSS
 * feature, so the fallback runs by making the page report that it has none and by turning the
 * CSS off.
 */

type Mode = "field-sizing" | "script";

async function open(page: Page, mode: Mode): Promise<void> {
  if (mode === "script") {
    await page.addInitScript(() => {
      const supports = CSS.supports.bind(CSS);
      CSS.supports = ((property: string, value?: string) =>
        property === "field-sizing" ? false : value === undefined ? supports(property) : supports(property, value)) as typeof CSS.supports;
    });
  }
  await openRenderer(page);
  if (mode === "script") {
    await page.addStyleTag({ content: ".spar-texteditor { field-sizing: fixed !important; }" });
  }
  expect(await applyFrame(page, fixture("VisualFixtures/texteditors.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

/** Line height 20, vertical padding 8 and 1 px borders. */
const heightOf = (lines: number) => lines * 20 + 16 + 2;

const height = (page: Page, name: string) =>
  page.getByRole("textbox", { name, exact: true }).evaluate((element) => element.getBoundingClientRect().height);

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 480, height: 720 } });

    test("text editors", async ({ page }) => {
      await open(page, "field-sizing");
      await expect(page.locator("#root")).toHaveScreenshot(`texteditors-${scheme}.png`);
    });

    test("keyboard focus on a text editor", async ({ page }) => {
      await open(page, "field-sizing");
      await page.keyboard.press("Shift");
      const editor = page.getByRole("textbox", { name: "Notes", exact: true });
      await editor.focus();
      await expect(editor).toBeFocused();
      await expect(page.locator("#root")).toHaveScreenshot(`texteditors-focus-${scheme}.png`);
    });
  });
}

for (const mode of ["field-sizing", "script"] as const) {
  test.describe(`growth with ${mode}`, () => {
    test.use({ colorScheme: "light", viewport: { width: 480, height: 1000 } });
    test.beforeEach(async ({ page }) => open(page, mode));

    test("the mode under test is the one in use", async ({ page }) => {
      const sizing = await page
        .getByRole("textbox", { name: "Empty notes" })
        .evaluate((element) => getComputedStyle(element).fieldSizing);
      expect(sizing).toBe(mode === "script" ? "fixed" : "content");
    });

    test("the fixture's editors start between their limits", async ({ page }) => {
      expect(await height(page, "Empty notes")).toBe(heightOf(3));
      await expect.poll(() => height(page, "Notes")).toBe(heightOf(4));
      await expect.poll(() => height(page, "Long")).toBe(heightOf(8));
      expect(await height(page, "Short")).toBe(heightOf(1));
      expect(await height(page, "Locked")).toBe(heightOf(3));
    });

    test("typing lines grows the editor to the most and then it scrolls", async ({ page }) => {
      const editor = page.getByRole("textbox", { name: "Empty notes" });
      await editor.focus();
      const scrolls = () => editor.evaluate((element) => element.scrollHeight > element.clientHeight);
      for (let line = 1; line <= 10; line++) {
        await page.keyboard.type(`line ${line}`);
        const lines = Math.min(Math.max(line, 3), 8);
        expect(await height(page, "Empty notes"), `after ${line} lines`).toBe(heightOf(lines));
        expect(await scrolls(), `scrolling after ${line} lines`).toBe(line > 8);
        await page.keyboard.press("Enter");
      }
      // Typing at the end of a scrolled editor keeps the caret in view.
      expect(await editor.evaluate((element) => element.scrollTop)).toBeGreaterThan(0);
    });

    test("deleting text shrinks it back", async ({ page }) => {
      const editor = page.getByRole("textbox", { name: "Notes", exact: true });
      await editor.focus();
      await page.keyboard.press("ControlOrMeta+End");
      for (let line = 0; line < 6; line++) {
        await page.keyboard.press("Enter");
      }
      expect(await height(page, "Notes")).toBe(heightOf(8));
      await editor.fill("one");
      expect(await height(page, "Notes")).toBe(heightOf(3));
    });
  });
}
