import { expect, type Page, test } from "@playwright/test";
import { ICON_NAMES } from "../test/icon-names.ts";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Icons in real engines: the sprite's symbols draw, mirror in right-to-left text, survive forced
 * colors, and a label keeps its title as the name of an icon-only button. Screenshots: a sheet of
 * every icon in the manifest, and labels in buttons and beside each text style.
 */

/** Draws every manifest icon, one cell each with its name, into a root the renderer owns. */
async function drawSheet(page: Page): Promise<void> {
  await page.evaluate((icons) => {
    const root = document.getElementById("root") as HTMLElement;
    const svg = "http://www.w3.org/2000/svg";
    root.style.width = "600px";
    root.style.boxSizing = "border-box";
    root.style.display = "grid";
    root.style.gridTemplateColumns = "repeat(6, minmax(0, 1fr))";
    root.style.gap = "12px";
    root.style.padding = "12px";
    for (const icon of icons) {
      const cell = document.createElement("div");
      cell.className = "spar-vstack spar-align-center";
      const drawing = document.createElementNS(svg, "svg");
      drawing.setAttribute("class", icon.directional ? "spar-icon spar-icon-directional" : "spar-icon");
      drawing.setAttribute("viewBox", "0 0 24 24");
      drawing.setAttribute("aria-hidden", "true");
      drawing.setAttribute("data-icon", icon.name);
      const use = document.createElementNS(svg, "use");
      use.setAttribute("href", `#${icon.id}`);
      drawing.append(use);
      const name = document.createElement("span");
      name.className = "spar-text spar-font-caption";
      name.textContent = icon.name;
      cell.append(drawing, name);
      root.append(cell);
    }
  }, [...ICON_NAMES]);
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 640, height: 1400 } });

    test("the icon sheet", async ({ page }) => {
      await openRenderer(page);
      await page.evaluate(() => {
        const root = document.getElementById("root") as HTMLElement;
        const Renderer = (window as unknown as { SparRenderer: new (options: object) => unknown }).SparRenderer;
        new Renderer({ root, send: () => {} });
      });
      await drawSheet(page);
      await page.evaluate(() => document.fonts.ready);
      await expect(page.locator("#root")).toHaveScreenshot(`icons-${scheme}.png`);
    });

    test("labels and icons", async ({ page }) => {
      await openRenderer(page);
      expect(await applyFrame(page, fixture("VisualFixtures/labels.bin"), { width: "auto", height: "auto" })).toEqual([]);
      await page.evaluate(() => document.fonts.ready);
      await expect(page.locator("#root")).toHaveScreenshot(`labels-${scheme}.png`);
    });
  });
}

test.describe("icons draw", () => {
  test.use({ viewport: { width: 640, height: 1400 } });

  test("every symbol has a bounding box", async ({ page }) => {
    await openRenderer(page);
    await page.evaluate(() => {
      const root = document.getElementById("root") as HTMLElement;
      const Renderer = (window as unknown as { SparRenderer: new (options: object) => unknown }).SparRenderer;
      new Renderer({ root, send: () => {} });
    });
    await drawSheet(page);
    const empty = await page.evaluate(() => {
      const missing: string[] = [];
      for (const drawing of document.querySelectorAll<SVGSVGElement>("#root svg[data-icon]")) {
        const use = drawing.querySelector("use") as SVGUseElement;
        const box = use.getBBox();
        // A straight line has no height, and WebKit then reports no box; its length still counts.
        const symbol = document.querySelector(use.getAttribute("href") ?? "");
        const drawn = [...(symbol?.children ?? [])].some(
          (shape) => (shape as SVGGeometryElement).getTotalLength() > 0,
        );
        if (box.width === 0 && box.height === 0 && !drawn) {
          missing.push(drawing.getAttribute("data-icon") ?? "");
        }
      }
      return missing;
    });
    expect(empty).toEqual([]);
    expect(await page.locator("#root svg[data-icon]").count()).toBe(ICON_NAMES.length);
  });

  test("the sprite is outside the root and added once", async ({ page }) => {
    await openRenderer(page);
    expect(
      await applyFrame(page, fixture("VisualFixtures/labels.bin"), { width: "auto", height: "auto" }),
    ).toEqual([]);
    expect(await page.locator("#spar-icon-sprite").count()).toBe(1);
    expect(await page.locator("#root #spar-icon-sprite").count()).toBe(0);
    expect(await page.locator("#spar-icon-sprite").evaluate((sprite) => sprite.getBoundingClientRect().width)).toBe(0);
  });

  test("a directional icon mirrors in right-to-left text and others do not", async ({ page }) => {
    await openRenderer(page);
    expect(
      await applyFrame(page, fixture("VisualFixtures/labels.bin"), { width: "auto", height: "auto" }),
    ).toEqual([]);
    const transforms = async () =>
      page.evaluate(() => ({
        directional: getComputedStyle(document.querySelector(".spar-icon-directional") as Element).transform,
        plain: getComputedStyle(document.querySelector(".spar-icon:not(.spar-icon-directional)") as Element).transform,
      }));
    expect(await transforms()).toEqual({ directional: "none", plain: "none" });
    await page.evaluate(() => document.documentElement.setAttribute("dir", "rtl"));
    expect(await transforms()).toEqual({ directional: "matrix(-1, 0, 0, 1, 0, 0)", plain: "none" });
  });

  test("icons keep their stroke in forced colors", async ({ page }) => {
    await page.emulateMedia({ forcedColors: "active" });
    await openRenderer(page);
    expect(
      await applyFrame(page, fixture("VisualFixtures/labels.bin"), { width: "auto", height: "auto" }),
    ).toEqual([]);
    const stroke = await page.evaluate(() => {
      const drawing = document.querySelector(".spar-icon") as Element;
      const style = getComputedStyle(drawing);
      return { stroke: style.stroke, color: style.color };
    });
    expect(stroke.stroke).not.toBe("none");
    expect(stroke.stroke).toBe(stroke.color);
  });

  test("an icon-only label names its button", async ({ page }) => {
    await openRenderer(page);
    expect(
      await applyFrame(page, fixture("VisualFixtures/labels.bin"), { width: "auto", height: "auto" }),
    ).toEqual([]);
    for (const name of ["Settings", "Search", "Share"]) {
      const button = page.getByRole("button", { name });
      await expect(button).toBeVisible();
      const box = await button.boundingBox();
      expect(box?.width ?? 0).toBeLessThan(80);
    }
    // The icons beside the titles are decorative, and a labelled one is an image.
    await expect(page.getByRole("img", { name: "Warning" })).toBeVisible();
    expect(await page.getByRole("img").count()).toBe(4);
  });

  test("an icon follows the size of the text beside it", async ({ page }) => {
    await openRenderer(page);
    expect(
      await applyFrame(page, fixture("VisualFixtures/labels.bin"), { width: "auto", height: "auto" }),
    ).toEqual([]);
    const sizes = await page.evaluate(() =>
      [...document.querySelectorAll<SVGElement>(".spar-label-icon > .spar-icon")]
        .slice(0, 5)
        .map((icon) => Math.round(icon.getBoundingClientRect().width)),
    );
    expect(sizes).toEqual([28, 20, 16, 16, 14]);
  });
});
