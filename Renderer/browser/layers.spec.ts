import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Layers, from `Tests/VisualFixtures/layers.bin`: screenshots in light and dark, paint order of
 * backgrounds, bases and overlays, and the colors and text colors of the background styles. The
 * geometry is checked by the layout fixtures.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/layers.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

/** A token's color, as the browser computes it. */
function tokenColor(page: Page, token: string): Promise<string> {
  return page.evaluate((name) => {
    const probe = document.createElement("div");
    probe.style.color = `var(${name})`;
    document.body.append(probe);
    const value = getComputedStyle(probe).color;
    probe.remove();
    return value;
  }, token);
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 400, height: 720 } });

    test("badges, selected rows and backgrounds", async ({ page }) => {
      await open(page);
      await expect(page.locator("#root")).toHaveScreenshot(`layers-${scheme}.png`);
    });

    test("each background style pairs its color with its text color", async ({ page }) => {
      await open(page);
      const pairs: [string, string, string][] = [
        ["Surface", "--spar-color-surface", "--spar-color-text"],
        ["Elevated", "--spar-color-elevated", "--spar-color-text"],
        ["Control", "--spar-color-control", "--spar-color-text"],
        ["Selection", "--spar-color-selection", "--spar-color-text"],
        ["Accent", "--spar-color-accent", "--spar-color-text-on-accent"],
        ["Destructive", "--spar-color-destructive", "--spar-color-text-on-destructive"],
        ...[1, 2, 3, 4, 5, 6].map((n): [string, string, string] => [
          `Tag${n}`,
          `--spar-color-category-${n}`,
          `--spar-color-text-on-category-${n}`,
        ]),
      ];
      for (const [text, background, color] of pairs) {
        // The style is on the padding element around the text.
        const style = await page.getByText(text, { exact: true }).locator("..").evaluate((element) => {
          const computed = getComputedStyle(element);
          return { background: computed.backgroundColor, color: computed.color };
        });
        expect(style, text).toEqual({
          background: await tokenColor(page, background),
          color: await tokenColor(page, color),
        });
      }
    });
  });
}

test.describe("paint order and size", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 720 } });
  test.beforeEach(async ({ page }) => open(page));

  test("an overlay is a layer above its base, exactly the base's box", async ({ page }) => {
    const wrapper = page.locator(".spar-layers").filter({ hasText: "Inbox" }).first();
    const badge = wrapper.getByText("3", { exact: true });
    const button = wrapper.getByRole("button", { name: "Inbox" });
    const layer = wrapper.locator(".spar-layer-front");
    expect(await layer.boundingBox()).toEqual(await button.boundingBox());
    expect(await layer.evaluate((element) => getComputedStyle(element).zIndex)).toBe("1");
    // It receives pointer events: the point at its badge hits the badge, and one at the button's
    // edge hits the layer rather than the button.
    const center = await centerOf(badge);
    const box = await button.boundingBox();
    const middle = { x: (box?.x ?? 0) + 4, y: (box?.y ?? 0) + (box?.height ?? 0) / 2 };
    const hits = await page.evaluate(
      ({ center, middle }) => ({
        badge: document.elementFromPoint(center.x, center.y)?.textContent,
        edge: document.elementFromPoint(middle.x, middle.y)?.classList.contains("spar-layer-front"),
      }),
      { center, middle },
    );
    expect(hits.badge).toBe("3");
    expect(hits.edge).toBe(true);
  });

  test("a background view lies below the base and does not change its size", async ({ page }) => {
    const wrapper = page.locator(".spar-layers").filter({ hasText: "A tile" }).first();
    const text = wrapper.getByText("A tile", { exact: true });
    // The padding is below the background, so the wrapper is the text plus 12 px on each side.
    const textBox = await text.boundingBox();
    const wrapperBox = await wrapper.boundingBox();
    expect(wrapperBox?.width).toBeCloseTo((textBox?.width ?? 0) + 24, 0);
    expect(wrapperBox?.height).toBeCloseTo((textBox?.height ?? 0) + 24, 0);
    const layer = wrapper.locator(".spar-layer-back");
    expect(await layer.boundingBox()).toEqual(wrapperBox);
    const zIndex = await layer.evaluate((element) => getComputedStyle(element).zIndex);
    expect(zIndex).toBe("-1");
    // The text is not covered: the point at its center hits it.
    const center = await centerOf(text);
    expect(await page.evaluate(({ x, y }) => document.elementFromPoint(x, y)?.textContent, center)).toBe("A tile");
  });

  test("a ZStack is as large as its largest child", async ({ page }) => {
    const stack = page.locator(".spar-zstack");
    const box = await stack.boundingBox();
    expect(box?.width).toBe(160);
    expect(box?.height).toBe(64);
    const caption = stack.getByText("Caption");
    const captionBox = await caption.boundingBox();
    expect((captionBox?.y ?? 0) + (captionBox?.height ?? 0)).toBeCloseTo((box?.y ?? 0) + 64 - 6, 0);
    expect(captionBox?.x).toBeCloseTo((box?.x ?? 0) + 6, 0);
  });
});

async function centerOf(locator: ReturnType<Page["locator"]>): Promise<{ x: number; y: number }> {
  const box = await locator.boundingBox();
  return { x: (box?.x ?? 0) + (box?.width ?? 0) / 2, y: (box?.y ?? 0) + (box?.height ?? 0) / 2 };
}
