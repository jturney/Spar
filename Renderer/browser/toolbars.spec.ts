import { readFileSync } from "node:fs";
import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Toolbars, from `Tests/VisualFixtures/toolbar*.bin`: a bar that stays at the top of a column
 * that scrolls and is padded for the window's title bar, the focus ring at the bar's edge, the
 * renderer's arrow keys, a menu from the bar, and screenshots in light and dark.
 */

/** The desktop page's own rules for the columns, which pad them by the title bar's height. */
const pageCSS = readFileSync(new URL("../../Sources/SparNative/Web/page.css", import.meta.url), "utf8");

/** Stands for the title bar's height, as the host reports it. */
const SAFE_AREA = 40;

async function open(
  page: Page,
  name: "toolbar" | "toolbar-split" | "split-plain" | "text",
  size: { width: number; height: number },
  options: { desktop?: boolean; safeArea?: number } = {},
): Promise<void> {
  await openRenderer(page);
  if (options.desktop === true) {
    await page.addStyleTag({ content: pageCSS });
    await page.evaluate((area) => {
      document.documentElement.style.setProperty("--spar-safe-area-top", `${area}px`);
    }, options.safeArea ?? SAFE_AREA);
  }
  const errors = await applyFrame(page, fixture(`VisualFixtures/${name}.bin`), size);
  expect(errors).toEqual([]);
  if (options.desktop === true) {
    // The desktop page's app element is the renderer's root.
    await page.evaluate(() => {
      const root = document.getElementById("root") as HTMLElement;
      root.id = "app";
      root.style.removeProperty("height");
      root.style.removeProperty("width");
    });
  }
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

const focusedLabel = (page: Page) =>
  page.evaluate(() => {
    const element = document.activeElement;
    return element?.getAttribute("aria-label") ?? element?.textContent ?? "";
  });

const frames = (page: Page) =>
  page.evaluate(
    () => new Promise<void>((resolve) => requestAnimationFrame(() => requestAnimationFrame(() => resolve()))),
  );

/**
 * Content never shows in the strip the window's title bar covers, in any column or with none, with
 * or without a toolbar: the strip is a border of what scrolls, so a point in it hits that element
 * itself, never what has scrolled under it.
 */
test.describe("the safe-area strip", () => {
  test.use({ viewport: { width: 720, height: 360 } });

  const cases = [
    { name: "toolbar-split", scrollers: [".spar-split-sidebar", ".spar-split-detail"] },
    { name: "split-plain", scrollers: [".spar-split-sidebar", ".spar-split-detail"] },
  ] as const;

  // Without a split view the document scrolls and a fixed strip of the page's color covers the
  // area: a point in it hits the body, which owns the strip, never the content.
  test("a long page: nothing scrolls into the strip, and the strip is opaque", async ({ page }) => {
    await open(page, "text", { width: 720, height: 360 }, { desktop: true });
    await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
    await frames(page);
    expect(await page.evaluate(() => window.scrollY)).toBeGreaterThan(100);
    const strip = await page.evaluate((height) => {
      const hits: string[] = [];
      for (const x of [0.1, 0.5, 0.9]) {
        for (const y of [0.1, 0.5, 0.9]) {
          const at = document.elementFromPoint(window.innerWidth * x, height * y);
          if (at !== document.body) {
            hits.push(`${at?.tagName}.${at?.className}`);
          }
        }
      }
      const style = getComputedStyle(document.body, "::before");
      return { hits, color: style.backgroundColor, height: style.height };
    }, SAFE_AREA);
    expect(strip.hits).toEqual([]);
    expect(strip.height).toBe(`${SAFE_AREA}px`);
    expect(strip.color).toMatch(/^rgb\(/);
  });

  test("a sticky bar on a long page sticks below the strip", async ({ page }) => {
    await open(page, "toolbar", { width: 560, height: 200 }, { desktop: true });
    // Make the page long: the frame's bar is the first child of the app element.
    await page.evaluate(() => {
      const frame = document.querySelector(".spar-toolbar-frame") as HTMLElement;
      frame.style.minHeight = "2000px";
      frame.style.flexShrink = "0";
      frame.style.justifyContent = "flex-start";
    });
    await page.evaluate(() => window.scrollTo(0, 400));
    await frames(page);
    expect(await page.evaluate(() => window.scrollY)).toBeGreaterThan(300);
    expect((await page.locator(".spar-toolbar").boundingBox())?.y).toBe(SAFE_AREA);
  });

  for (const { name, scrollers } of cases) {
    for (const area of [SAFE_AREA, 0]) {
      test(`${name}: nothing scrolls into a ${area}px strip`, async ({ page }) => {
        await open(page, name, { width: 720, height: 360 }, { desktop: true, safeArea: area });
        for (const selector of scrollers) {
          const scroller = page.locator(selector).first();
          const max = await scroller.evaluate((element) => {
            element.scrollTop = element.scrollHeight;
            return element.scrollTop;
          });
          expect(max).toBeGreaterThan(100);
          await frames(page);
          const strip = await scroller.evaluate((element, height) => {
            const rect = element.getBoundingClientRect();
            const hits: string[] = [];
            for (const x of [0.1, 0.5, 0.9]) {
              for (const y of [0.1, 0.5, 0.9]) {
                const at = document.elementFromPoint(rect.left + rect.width * x, rect.top + height * y);
                if (at !== element) {
                  hits.push(`${at?.tagName}.${at?.className}`);
                }
              }
            }
            return { height, hits, border: parseFloat(getComputedStyle(element).borderTopWidth) };
          }, area);
          expect(strip.border).toBe(area);
          if (area > 0) {
            expect(strip.hits, `${selector} shows content in the strip`).toEqual([]);
          }
        }
      });
    }
  }
});

test.describe("keyboard scrolling of a long page without a split view", () => {
  test.use({ viewport: { width: 720, height: 360 } });

  for (const key of ["PageDown", "Space", "ArrowDown", "End"]) {
    test(`${key} scrolls it with nothing focused`, async ({ page, browserName }) => {
      // Playwright's WebKit does not scroll on an arrow key with the body focused, with or
      // without this page's rules; the other keys do.
      test.skip(key === "ArrowDown" && browserName === "webkit", "headless WebKit ignores the arrow key");
      await open(page, "text", { width: 720, height: 360 }, { desktop: true });
      expect(await page.evaluate(() => document.activeElement === document.body)).toBe(true);
      const first = page.locator(".spar-text").first();
      const before = (await first.boundingBox())?.y ?? Number.NaN;
      await page.keyboard.press(key);
      await frames(page);
      await expect.poll(async () => (await first.boundingBox())?.y ?? Number.NaN).toBeLessThan(before);
    });
  }
});

test.describe("sticky in a padded column", () => {
  test.use({ viewport: { width: 720, height: 360 } });

  for (const column of ["detail", "sidebar"] as const) {
    test(`the bar stays below the padding of the ${column} column while it scrolls`, async ({ page }) => {
      await open(page, "toolbar-split", { width: 720, height: 360 }, { desktop: true });
      const scroller = page.locator(`.spar-split-${column}`);
      const bar = scroller.locator(".spar-toolbar");
      const before = await bar.boundingBox();
      const top = (await scroller.boundingBox())?.y ?? Number.NaN;
      expect(before?.y).toBe(top + SAFE_AREA);

      await scroller.evaluate((element) => {
        element.scrollTop = 400;
      });
      await frames(page);
      expect(await scroller.evaluate((element) => element.scrollTop)).toBeGreaterThan(300);
      const after = await bar.boundingBox();
      expect(after?.y).toBe(top + SAFE_AREA);
      expect(after?.height).toBe(before?.height);

      // The bar is above what scrolls under it: the point in its middle hits the bar.
      const hit = await bar.evaluate((element) => {
        const rect = element.getBoundingClientRect();
        const at = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
        return at !== null && element.contains(at);
      });
      expect(hit).toBe(true);
    });
  }

  test("a sticky bar over the sidebar is opaque and nothing shows through it", async ({ page }) => {
    await open(page, "toolbar-split", { width: 720, height: 360 }, { desktop: true });
    const scroller = page.locator(".spar-split-sidebar");
    await scroller.evaluate((element) => {
      element.scrollTop = 300;
    });
    await frames(page);
    const colors = await page.evaluate(() => {
      const bar = document.querySelector(".spar-split-sidebar .spar-toolbar") as HTMLElement;
      const probe = document.createElement("div");
      probe.style.backgroundColor = "var(--spar-color-surface)";
      document.body.append(probe);
      const surface = getComputedStyle(probe).backgroundColor;
      probe.remove();
      return { bar: getComputedStyle(bar).backgroundColor, surface };
    });
    // The desktop sidebar is clear, so the bar takes the surface color, fully opaque.
    expect(colors.bar).toBe(colors.surface);
    expect(colors.bar).toMatch(/^rgb\(/);
    // With the browser's styling the column has that same color, so the bar matches it.
    await open(page, "toolbar-split", { width: 720, height: 360 });
    const match = await page.evaluate(() => {
      const column = document.querySelector(".spar-split-sidebar") as HTMLElement;
      const bar = column.querySelector(".spar-toolbar") as HTMLElement;
      return [getComputedStyle(bar).backgroundColor, getComputedStyle(column).backgroundColor];
    });
    expect(match[0]).toBe(match[1]);
  });

  test("the bar is at the top of the column when the page has no safe area", async ({ page }) => {
    await open(page, "toolbar-split", { width: 720, height: 360 });
    const scroller = page.locator(".spar-split-detail");
    await scroller.evaluate((element) => {
      element.scrollTop = 400;
    });
    await frames(page);
    expect(await scroller.evaluate((element) => element.scrollTop)).toBeGreaterThan(300);
    const top = (await scroller.boundingBox())?.y ?? Number.NaN;
    expect((await scroller.locator(".spar-toolbar").boundingBox())?.y).toBe(top);
  });
});

for (const scheme of ["light", "dark"] as const) {
  test.describe(`${scheme} screenshots`, () => {
    test.use({ colorScheme: scheme, viewport: { width: 720, height: 360 } });

    test("a toolbar with an item in each placement", async ({ page }) => {
      await open(page, "toolbar", { width: 560, height: 200 });
      await expect(page.locator("#root")).toHaveScreenshot(`toolbar-${scheme}.png`);
    });

    test("a toolbar over each column of a split view", async ({ page }) => {
      await open(page, "toolbar-split", { width: 720, height: 360 });
      await expect(page.locator("#root")).toHaveScreenshot(`toolbar-split-${scheme}.png`);
    });

    test("a toolbar over a scrolled column", async ({ page }) => {
      await open(page, "toolbar-split", { width: 720, height: 360 });
      await page.locator(".spar-split-detail").evaluate((element) => {
        element.scrollTop = 200;
      });
      await frames(page);
      await expect(page.locator("#root")).toHaveScreenshot(`toolbar-scrolled-${scheme}.png`);
    });

    test("the sidebar scrolled under its bar, with the desktop page's styling", async ({ page }) => {
      await open(page, "toolbar-split", { width: 720, height: 360 }, { desktop: true });
      await page.locator(".spar-split-sidebar").evaluate((element) => {
        element.scrollTop = 300;
      });
      await frames(page);
      await expect(page.locator("#app")).toHaveScreenshot(`toolbar-sidebar-desktop-${scheme}.png`);
    });

    test("keyboard focus on a toolbar button", async ({ page }) => {
      await open(page, "toolbar", { width: 560, height: 200 });
      await page.keyboard.press("Shift");
      await page.getByRole("button", { name: "Back" }).focus();
      await expect(page.locator("#root")).toHaveScreenshot(`toolbar-focus-${scheme}.png`);
    });
  });
}

test.describe("keyboard", () => {
  test.use({ viewport: { width: 720, height: 360 } });

  test("the focus ring of the first and last control stays inside the bar", async ({ page }) => {
    await open(page, "toolbar", { width: 560, height: 200 });
    await page.keyboard.press("Shift");
    const barBox = await page.getByRole("toolbar").boundingBox();
    for (const name of ["Back", "New note"]) {
      const button = page.getByRole("button", { name });
      await button.focus();
      const ring = await button.evaluate((element) => {
        const style = getComputedStyle(element);
        const rect = element.getBoundingClientRect();
        const reach = parseFloat(style.outlineWidth) + parseFloat(style.outlineOffset);
        return {
          left: rect.left - reach,
          right: rect.right + reach,
          top: rect.top - reach,
          bottom: rect.bottom + reach,
        };
      });
      expect(ring.left).toBeGreaterThanOrEqual(barBox?.x ?? Number.NaN);
      expect(ring.right).toBeLessThanOrEqual((barBox?.x ?? 0) + (barBox?.width ?? 0));
      expect(ring.top).toBeGreaterThanOrEqual(barBox?.y ?? Number.NaN);
      expect(ring.bottom).toBeLessThanOrEqual((barBox?.y ?? 0) + (barBox?.height ?? 0));
    }
  });

  test("the arrow keys move among the controls, wrapping, and Home and End go to the ends", async ({ page }) => {
    await open(page, "toolbar", { width: 560, height: 200 });
    await page.getByRole("button", { name: "Back" }).focus();
    for (const name of ["Filter", "More", "New note", "Back"]) {
      await page.keyboard.press("ArrowRight");
      expect(await focusedLabel(page)).toContain(name);
    }
    await page.keyboard.press("ArrowLeft");
    expect(await focusedLabel(page)).toContain("New note");
    await page.keyboard.press("Home");
    expect(await focusedLabel(page)).toContain("Back");
    await page.keyboard.press("End");
    expect(await focusedLabel(page)).toContain("New note");
  });

  test("Left and Right swap in right-to-left text", async ({ page }) => {
    await open(page, "toolbar", { width: 560, height: 200 });
    await page.evaluate(() => document.documentElement.setAttribute("dir", "rtl"));
    await page.getByRole("button", { name: "Back" }).focus();
    await page.keyboard.press("ArrowLeft");
    expect(await focusedLabel(page)).toContain("Filter");
    await page.keyboard.press("ArrowRight");
    expect(await focusedLabel(page)).toContain("Back");
  });

  test("Tab still reaches every control, one at a time", async ({ page }) => {
    await open(page, "toolbar", { width: 560, height: 200 });
    await page.getByRole("button", { name: "Back" }).focus();
    for (const name of ["Filter", "More", "New note"]) {
      await page.keyboard.press("Tab");
      expect(await focusedLabel(page)).toContain(name);
    }
  });

  test("a text field in the bar keeps the arrow keys and is not a stop for them", async ({ page }) => {
    await open(page, "toolbar-split", { width: 720, height: 360 });
    const field = page.getByRole("textbox", { name: "Search" });
    await field.fill("abc");
    // The bar leaves every one of its keys alone while the field has the focus.
    await page.evaluate(() => {
      const prevented: string[] = [];
      (window as unknown as { prevented: string[] }).prevented = prevented;
      document.addEventListener("keydown", (event) => {
        if (event.defaultPrevented) {
          prevented.push(event.key);
        }
      });
    });
    await field.press("ArrowLeft");
    await field.press("Home");
    await field.press("End");
    expect(await page.evaluate(() => (window as unknown as { prevented: string[] }).prevented)).toEqual([]);
    expect(await field.evaluate((element) => document.activeElement === element)).toBe(true);
    // The arrows skip the field: from the button before it, the next stop is the button itself.
    await page.getByRole("button", { name: "New note" }).focus();
    await page.keyboard.press("ArrowRight");
    expect(await focusedLabel(page)).toContain("New note");
  });

  test("a menu in the bar opens below its button, above the bar", async ({ page }) => {
    await open(page, "toolbar", { width: 560, height: 200 });
    const button = page.getByRole("button", { name: "More" });
    await button.click();
    const menu = page.getByRole("menu");
    await expect(menu).toBeVisible();
    const buttonBox = await button.boundingBox();
    const menuBox = await menu.boundingBox();
    expect(menuBox?.y).toBeGreaterThanOrEqual((buttonBox?.y ?? 0) + (buttonBox?.height ?? 0));
    // The menu is in the top layer, above the bar and its z-index.
    const hit = await menu.evaluate((element) => {
      const rect = element.getBoundingClientRect();
      const at = document.elementFromPoint(rect.left + 10, rect.top + 10);
      return at !== null && element.contains(at);
    });
    expect(hit).toBe(true);
    // Opened from the keyboard, the menu keeps its own keys: Right does not move along the bar.
    await page.keyboard.press("Escape");
    await expect(menu).toBeHidden();
    await button.focus();
    await page.keyboard.press("ArrowDown");
    await expect(page.getByRole("menuitem", { name: "Rename" })).toBeFocused();
    await page.keyboard.press("ArrowDown");
    await expect(page.getByRole("menuitem", { name: "Share" })).toBeFocused();
    await page.keyboard.press("ArrowRight");
    expect(await page.evaluate(() => document.activeElement?.closest('[role="menu"]') !== null)).toBe(true);
  });
});
