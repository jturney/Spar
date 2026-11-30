import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Steppers and progress views, from
 * `Tests/VisualFixtures/inputs.bin`: screenshots in light and dark, geometry, focus, and the
 * reduced-motion rest states.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/inputs.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 520, height: 720 } });

    test.beforeEach(async ({ page }) => open(page));

    test("steppers and progress views", async ({ page }) => {
      await expect(page.locator("#root")).toHaveScreenshot(`inputs-${scheme}.png`);
    });

    test("keyboard focus on a stepper button", async ({ page }) => {
      await page.keyboard.press("Shift");
      const increase = page.getByRole("button", { name: "Increase Quantity" });
      await increase.focus();
      await expect(increase).toBeFocused();
      await expect(page.locator("#root")).toHaveScreenshot(`inputs-focus-${scheme}.png`);
    });
  });
}

test.describe("geometry", () => {
  test.use({ colorScheme: "light", viewport: { width: 520, height: 720 } });
  test.beforeEach(async ({ page }) => open(page));

  test("a stepper follows the control size", async ({ page }) => {
    const sizes: number[] = [];
    for (const name of ["Small", "Regular", "Large"]) {
      const box = await page.getByRole("button", { name: `Increase ${name}` }).boundingBox();
      expect(box?.width).toBe(box?.height);
      sizes.push(box?.height ?? 0);
    }
    expect(sizes).toEqual([24, 32, 40]);
  });

  test("a stepper's buttons are a joined square pair", async ({ page }) => {
    const down = await page.getByRole("button", { name: "Decrease Quantity" }).boundingBox();
    const up = await page.getByRole("button", { name: "Increase Quantity" }).boundingBox();
    expect(down?.width).toBe(32);
    expect(down?.height).toBe(32);
    expect((down?.x ?? 0) + (down?.width ?? 0)).toBe(up?.x);
  });

  test("activating a button at its bound leaves the focus where it was", async ({ page }) => {
    const decrease = page.getByRole("button", { name: "Decrease At minimum" });
    await expect(decrease).toHaveAttribute("aria-disabled", "true");
    expect(await decrease.evaluate((element) => (element as HTMLButtonElement).disabled)).toBe(false);
    await decrease.focus();
    // Safari does not focus a button on a mouse click, so the keyboard is the portable test.
    await page.keyboard.press("Enter");
    await page.keyboard.press("Space");
    await expect(decrease).toBeFocused();
  });

  test("the bar's fill is the value's share of the track", async ({ page }) => {
    const bar = page.getByRole("progressbar", { name: "Partway" });
    await expect(bar).toHaveAttribute("aria-valuenow", "40");
    const track = await bar.locator(".spar-progress-track").boundingBox();
    const fill = await bar.locator(".spar-progress-fill").boundingBox();
    expect(Math.abs((fill?.width ?? 0) / (track?.width ?? 1) - 0.4)).toBeLessThan(0.02);
    // The thickness token, inside the track's one-pixel border.
    expect(track?.height).toBe(8);
    const indeterminate = page.getByRole("progressbar", { name: "Indeterminate" });
    expect(await indeterminate.getAttribute("aria-valuenow")).toBeNull();
  });
});

test.describe("motion", () => {
  test.use({ colorScheme: "light", viewport: { width: 700, height: 1000 } });

  const animation = (page: Page, selector: string) =>
    page.locator(selector).first().evaluate((element) => getComputedStyle(element).animationName);

  test("indeterminate views animate", async ({ page }) => {
    await open(page);
    expect(await animation(page, ".spar-progress-indeterminate .spar-progress-fill")).toBe("spar-progress-slide");
    expect(await animation(page, ".spar-progress-indeterminate .spar-progress-circle")).toBe("spar-progress-spin");
  });

  test.describe("reduced motion", () => {
    test.use({ reducedMotion: "reduce" });

    test("nothing moves and the rest state does not read as a value", async ({ page }) => {
      await open(page);
      expect(await animation(page, ".spar-progress-indeterminate .spar-progress-fill")).toBe("none");
      expect(await animation(page, ".spar-progress-indeterminate .spar-progress-circle")).toBe("none");
      const stripe = await page
        .locator(".spar-progress-indeterminate .spar-progress-fill")
        .evaluate((element) => ({
          image: getComputedStyle(element).backgroundImage,
          fill: element.getBoundingClientRect().width / (element.parentElement?.getBoundingClientRect().width ?? 1),
        }));
      expect(stripe.image).toContain("repeating-linear-gradient");
      expect(stripe.fill).toBeGreaterThan(0.95);
      const arc = await page
        .locator(".spar-progress-indeterminate .spar-progress-circle-fill")
        .evaluate((element) => getComputedStyle(element).strokeDasharray);
      expect(arc).toBe("75px, 100px");
      await expect(page.locator("#root")).toHaveScreenshot("inputs-reduced-motion.png");
    });
  });
});
