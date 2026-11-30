import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Sections, from `Tests/VisualFixtures/sections.bin`: screenshots in light and dark, the space
 * between sections, and the group a string title makes for assistive technology.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/sections.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 400, height: 520 } });

    test("a settings column of sections", async ({ page }) => {
      await open(page);
      await expect(page.locator("#root")).toHaveScreenshot(`sections-${scheme}.png`);
    });
  });
}

test.describe("structure", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 520 } });
  test.beforeEach(async ({ page }) => open(page));

  test("a section after another is set off by its margin and the stack's gap", async ({ page }) => {
    const sections = page.locator(".spar-section");
    await expect(sections).toHaveCount(3);
    const boxes = await sections.evaluateAll((elements) =>
      elements.map((element) => {
        const rect = element.getBoundingClientRect();
        return { top: rect.top, bottom: rect.bottom, margin: getComputedStyle(element).marginBlockStart };
      }),
    );
    expect(boxes[0]?.margin).toBe("0px");
    expect(boxes[1]?.margin).toBe("16px");
    expect(boxes[2]?.margin).toBe("16px");
    // The stack's 8 px gap plus the 16 px margin.
    expect((boxes[1]?.top ?? 0) - (boxes[0]?.bottom ?? 0)).toBe(24);
    expect((boxes[2]?.top ?? 0) - (boxes[1]?.bottom ?? 0)).toBe(24);
  });

  test("a string title makes a named group and a view header does not", async ({ page }) => {
    await expect(page.getByRole("group", { name: "Profile" })).toHaveCount(1);
    const unnamed = page.locator(".spar-section").nth(1);
    expect(await unnamed.getAttribute("role")).toBeNull();
    expect(await unnamed.getAttribute("aria-label")).toBeNull();
  });

  test("a footer is secondary text in the caption size", async ({ page }) => {
    const footer = page.getByText("Shown to people you write to.");
    const style = await footer.evaluate((element) => {
      const computed = getComputedStyle(element);
      return { size: computed.fontSize, color: computed.color };
    });
    const header = await page.getByText("Profile", { exact: true }).evaluate((element) => {
      const computed = getComputedStyle(element);
      return { size: computed.fontSize, weight: computed.fontWeight, color: computed.color };
    });
    expect(parseFloat(style.size)).toBeLessThan(parseFloat(header.size));
    expect(style.color).not.toBe(header.color);
    expect(Number(header.weight)).toBeGreaterThanOrEqual(600);
  });
});
