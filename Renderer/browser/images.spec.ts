import { expect, type Locator, type Page, test } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Images, from `Tests/VisualFixtures/images.bin`: screenshots in light and dark, and the sizes the
 * layout rules in `docs/layout.md` give a fixed image, a resizable one in a frame, and one with an
 * aspect ratio, with the names assistive technology reads.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/images.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  // Every picture has decoded, so a screenshot never catches one half drawn.
  await page.evaluate(() => Promise.all([...document.images].map((image) => image.decode())));
}

async function box(locator: Locator): Promise<{ width: number; height: number }> {
  const rect = await locator.boundingBox();
  return { width: Math.round((rect?.width ?? 0) * 100) / 100, height: Math.round((rect?.height ?? 0) * 100) / 100 };
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 440, height: 900 } });

    test("captioned, fit and fill, ratios and pixel sizes", async ({ page }) => {
      await open(page);
      await expect(page.locator("#root")).toHaveScreenshot(`images-${scheme}.png`);
    });
  });
}

test.describe("sizes", () => {
  test.use({ colorScheme: "light", viewport: { width: 440, height: 900 } });
  test.beforeEach(async ({ page }) => open(page));

  test("every image decodes and draws", async ({ page }) => {
    const states = await page.evaluate(() =>
      [...document.images].map((image) => ({ complete: image.complete, width: image.naturalWidth })),
    );
    expect(states.length).toBe(9);
    for (const state of states) {
      expect(state.complete).toBe(true);
      expect(state.width).toBeGreaterThan(0);
    }
  });

  test("a resizable image takes the width it is offered, with the height of its picture", async ({ page }) => {
    const captioned = page.getByRole("img", { name: "A harbor at dusk" }).first();
    expect(await box(captioned)).toEqual({ width: 240, height: 160 });
  });

  test("a frame that fixes both sizes sets the box, fit letterboxes and fill covers it", async ({ page }) => {
    const fit = page.getByRole("img", { name: "Fit", exact: true });
    const fill = page.getByRole("img", { name: "Fill", exact: true });
    expect(await box(fit)).toEqual({ width: 120, height: 120 });
    expect(await box(fill)).toEqual({ width: 120, height: 120 });
    expect(await fit.evaluate((element) => getComputedStyle(element).objectFit)).toBe("contain");
    expect(await fill.evaluate((element) => getComputedStyle(element).objectFit)).toBe("cover");
  });

  test("fit shows the whole picture and fill crops it", async ({ page }) => {
    // Looks at the drawn pixels. Fit leaves bands of the page above and below the landscape
    // picture in a square box; fill covers the box, so its corner is the picture's sky. The mark
    // is a few pixels in, clear of the frame's one pixel border.
    const pixel = async (name: string) => {
      const png = await page.getByRole("img", { name, exact: true }).screenshot();
      return page.evaluate(async (base64) => {
        const bytes = Uint8Array.from(atob(base64), (character) => character.charCodeAt(0));
        const bitmap = await createImageBitmap(new Blob([bytes], { type: "image/png" }));
        const canvas = document.createElement("canvas");
        canvas.width = bitmap.width;
        canvas.height = bitmap.height;
        const context = canvas.getContext("2d") as CanvasRenderingContext2D;
        context.drawImage(bitmap, 0, 0);
        return [...context.getImageData(6, 6, 1, 1).data];
      }, png.toString("base64"));
    };
    const [fitRed, , fitBlue] = await pixel("Fit");
    const [fillRed, , fillBlue] = await pixel("Fill");
    // The sky is clearly blue; the page behind a fitted picture is neutral.
    expect((fillBlue ?? 0) - (fillRed ?? 0)).toBeGreaterThan(60);
    expect(Math.abs((fitBlue ?? 0) - (fitRed ?? 0))).toBeLessThan(20);
  });

  test("an aspect ratio makes the box that shape from the width it is given", async ({ page }) => {
    expect(await box(page.getByRole("img", { name: "Square, filled" }))).toEqual({ width: 100, height: 100 });
    expect(await box(page.getByRole("img", { name: "Wide, fitted" }))).toEqual({ width: 160, height: 90 });
  });

  test("a ratio in a frame that fixes both sizes is as wide as the frame and centered in it", async ({ page }) => {
    const image = page.getByRole("img", { name: "Ratio in a frame" });
    expect(await box(image)).toEqual({ width: 120, height: 60 });
    const frame = await image.locator("xpath=..").boundingBox();
    const inner = await image.boundingBox();
    expect((inner?.y ?? 0) - (frame?.y ?? 0)).toBe(30);
  });

  test("a fixed image is its pixel size divided by its scale", async ({ page }) => {
    expect(await box(page.getByRole("img", { name: "At 2x" }))).toEqual({ width: 120, height: 80 });
    // The decorative one is not in the accessibility tree, so find it by its source.
    const decorative = page.locator("img[role=presentation]");
    expect(await decorative.count()).toBe(1);
    expect(await box(decorative)).toEqual({ width: 40, height: 40 });
  });

  test("a captioned overlay sits on the picture's own box", async ({ page }) => {
    const layers = page.locator(".spar-layers").filter({ has: page.getByText("Harbor", { exact: true }) });
    const picture = layers.locator("img");
    const caption = layers.getByText("Harbor", { exact: true });
    const pictureBox = await picture.boundingBox();
    const captionBox = await caption.boundingBox();
    expect(pictureBox?.width).toBe(240);
    expect((captionBox?.y ?? 0) + (captionBox?.height ?? 0)).toBeLessThanOrEqual((pictureBox?.y ?? 0) + (pictureBox?.height ?? 0) + 0.5);
    expect(captionBox?.x).toBeGreaterThanOrEqual(pictureBox?.x ?? 0);
  });

  test("labelled images are named and the decorative one is skipped", async ({ page }) => {
    const names = await page.getByRole("img").evaluateAll((elements) => elements.map((element) => element.getAttribute("alt")));
    expect(names).toEqual([
      "A harbor at dusk", "A harbor at dusk", "Fit", "Fill", "Square, filled", "Wide, fitted", "Ratio in a frame", "At 2x",
    ]);
  });

  test("nothing makes the page scroll sideways", async ({ page }) => {
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
  });
});
