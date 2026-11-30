import { expect, test, type Locator, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Line limits and multiline alignment, from `Tests/VisualFixtures/text.bin`: screenshots in
 * light and dark, the ellipsis, the title a cut text gets, and a limited text in a row.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/text.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

/** The Text that follows a heading, whose content starts with `start` when given. */
function textAfter(page: Page, heading: string): Locator {
  return page
    .getByText(heading, { exact: true })
    .locator("xpath=following-sibling::*[1]");
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 400, height: 1000 } });

    test("every limit and alignment", async ({ page }) => {
      await open(page);
      await expect(page.locator("#root")).toHaveScreenshot(`text-${scheme}.png`);
    });
  });
}

test.describe("line limits", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 1000 } });
  test.beforeEach(async ({ page }) => open(page));

  test("a text with no limit wraps to every line", async ({ page }) => {
    const height = (await textAfter(page, "No limit").boundingBox())?.height ?? 0;
    expect(height).toBeGreaterThan(3 * 20);
  });

  test("each limit shows that many lines and ends in an ellipsis", async ({ page }) => {
    const lineHeight = await textAfter(page, "No limit").evaluate((element) =>
      Number.parseFloat(getComputedStyle(element).lineHeight),
    );
    for (const [heading, lines] of [
      ["One line", 1],
      ["Two lines", 2],
      ["Three lines", 3],
    ] as const) {
      const text = textAfter(page, heading);
      const box = await text.boundingBox();
      expect(box?.height, heading).toBeCloseTo(lines * lineHeight, 0);
      const style = await text.evaluate((element) => {
        const computed = getComputedStyle(element);
        return { overflow: computed.overflowX, ellipsis: computed.textOverflow };
      });
      expect(style, heading).toEqual({ overflow: "hidden", ellipsis: "ellipsis" });
    }
  });

  test("a limited text is as wide as the stack it is offered, not wider", async ({ page }) => {
    const container = await page.locator("#root").boundingBox();
    const text = await textAfter(page, "One line").boundingBox();
    expect(text!.x + text!.width).toBeLessThanOrEqual(container!.x + container!.width);
  });

  test("a text that is cut gets its full text as its title, and one that fits gets none", async ({ page }) => {
    for (const heading of ["One line", "Two lines", "Three lines"]) {
      const text = textAfter(page, heading);
      expect(await text.getAttribute("title"), `${heading} before the pointer`).toBeNull();
      await text.hover();
      expect(await text.getAttribute("title"), heading).toBe(await text.textContent());
    }
    const short = textAfter(page, "Fits within its limit");
    await short.hover();
    expect(await short.getAttribute("title")).toBeNull();
  });

  test("a title goes when a wider page lets the text fit", async ({ page }) => {
    const text = textAfter(page, "Three lines");
    await text.hover();
    expect(await text.getAttribute("title")).not.toBeNull();
    await page.setViewportSize({ width: 1400, height: 1000 });
    await page.locator("#root > *").first().evaluate((element) => ((element as HTMLElement).style.width = "1300px"));
    await page.mouse.move(0, 0);
    await text.hover({ position: { x: 5, y: 5 } });
    expect(await text.getAttribute("title")).toBeNull();
  });

  test("a limit reaches the texts below it, and no limit lifts it", async ({ page }) => {
    const limited = page.getByText("A limit reaches every text inside it", { exact: false });
    const lifted = page.getByText("Except one that lifts it", { exact: false });
    const overflow = (locator: Locator) => locator.evaluate((element) => getComputedStyle(element).overflowX);
    expect(await overflow(limited)).toBe("hidden");
    expect(await overflow(lifted)).toBe("visible");
    expect(await lifted.evaluate((element) => getComputedStyle(element).whiteSpace)).toBe("normal");
  });

  test("a limited text in a row gives up width for the button, which keeps its size", async ({ page }) => {
    const row = textAfter(page, "In a row");
    const text = row.locator(":scope > .spar-text");
    const button = row.getByRole("button", { name: "Open" });
    const rowBox = await row.boundingBox();
    const textBox = await text.boundingBox();
    const buttonBox = await button.boundingBox();
    expect(textBox!.width).toBeLessThan(await text.evaluate((element) => element.scrollWidth));
    expect(buttonBox!.x + buttonBox!.width).toBeCloseTo(rowBox!.x + rowBox!.width, 0);
    // Only the text gave up width: the spacer is at its minimum, between the two.
    const spacer = await row.locator(":scope > .spar-spacer").boundingBox();
    expect(spacer!.width).toBeCloseTo(8, 0);
    expect(textBox!.x + textBox!.width + 8).toBeCloseTo(spacer!.x, 0);
    expect(buttonBox!.width).toBeGreaterThan(30);
  });
});

test.describe("multiline alignment", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 1000 } });
  test.beforeEach(async ({ page }) => open(page));

  test("the lines of a wrapped text line up as asked", async ({ page }) => {
    const align = (heading: string) =>
      textAfter(page, heading).evaluate((element) => getComputedStyle(element).textAlign);
    expect(await align("Centered, two lines")).toBe("center");
    expect(await align("Trailing, three lines")).toMatch(/^(end|right)$/);
  });

  test("a cut text ends in an ellipsis whatever its alignment", async ({ page }) => {
    // Chromium draws the ellipsis after the cut line's text, so a line aligned to the end or the
    // middle needs room for it. The ellipsis is dots on the baseline, where the end of a word
    // reaches the height of the line, so read the pixels at the end of the last line.
    const cases: [string, number][] = [
      ["Two lines", 2],
      ["Three lines", 3],
      ["Centered, two lines", 2],
      ["Trailing, three lines", 3],
    ];
    for (const [heading, lines] of cases) {
      const box = (await textAfter(page, heading).boundingBox())!;
      const margin = 24;
      const width = Math.min(box.width + margin, 400 - box.x);
      const png = await page.screenshot({ clip: { x: box.x, y: box.y, width, height: box.height } });
      const result = await page.evaluate(
        async ({ data, lines }) => {
          const image = new Image();
          image.src = `data:image/png;base64,${data}`;
          await image.decode();
          const canvas = document.createElement("canvas");
          canvas.width = image.width;
          canvas.height = image.height;
          const context = canvas.getContext("2d")!;
          context.drawImage(image, 0, 0);
          const top = Math.round(image.height - image.height / lines);
          const rows = image.height - top;
          const pixels = context.getImageData(0, top, image.width, rows).data;
          const inked = (x: number, y: number) => {
            const at = (y * image.width + x) * 4;
            return (pixels[at]! + pixels[at + 1]! + pixels[at + 2]!) / 3 < 128;
          };
          const scale = image.width / (image.width / (window.devicePixelRatio || 1));
          let right = -1;
          for (let x = image.width - 1; x >= 0 && right < 0; x--) {
            for (let y = 0; y < rows; y++) {
              if (inked(x, y)) {
                right = x;
                break;
              }
            }
          }
          // The highest inked row among the last few columns of ink.
          let highest = rows;
          for (let x = Math.max(0, right - Math.round(3 * scale)); x <= right; x++) {
            for (let y = 0; y < rows; y++) {
              if (inked(x, y)) {
                highest = Math.min(highest, y);
                break;
              }
            }
          }
          return { rows, highest, right };
        },
        { data: png.toString("base64"), lines },
      );
      expect(result.right, heading).toBeGreaterThan(0);
      expect(result.highest / result.rows, `${heading}: the last line ends in dots`).toBeGreaterThan(0.5);
    }
  });
});
