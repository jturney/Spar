import { expect, test, type Locator, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Button styles beyond the colors `modifiers.spec.ts` covers, from
 * `Tests/VisualFixtures/buttons.bin`: the plain style's metrics and paint, and screenshots.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  expect(await applyFrame(page, fixture("VisualFixtures/buttons.bin"), { width: "auto", height: "auto" })).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
}

/** A token's color, as the browser computes it, for comparing with an element's. */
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

function computed(locator: Locator, property: string, pseudo?: string): Promise<string> {
  return locator.evaluate(
    (element, [property, pseudo]) => getComputedStyle(element, pseudo).getPropertyValue(property as string),
    [property, pseudo ?? null] as const,
  );
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 480, height: 480 } });
    test.beforeEach(async ({ page }) => open(page));

    test("plain buttons", async ({ page }) => {
      await expect(page.locator("#root")).toHaveScreenshot(`buttons-plain-${scheme}.png`);
    });
  });
}

test.describe("the plain style", () => {
  test.use({ colorScheme: "light", viewport: { width: 480, height: 480 } });
  test.beforeEach(async ({ page }) => open(page));

  test("draws the label alone: no padding, border, fill, shadow or minimum height", async ({ page }) => {
    const button = page.getByRole("button", { name: "Plain button" });
    expect(
      await button.evaluate((element) => {
        const style = getComputedStyle(element);
        return {
          padding: [style.paddingTop, style.paddingRight, style.paddingBottom, style.paddingLeft],
          border: [style.borderTopWidth, style.borderRightWidth, style.borderBottomWidth, style.borderLeftWidth],
          background: style.backgroundColor,
          shadow: style.boxShadow,
        };
      }),
    ).toEqual({
      padding: ["0px", "0px", "0px", "0px"],
      border: ["0px", "0px", "0px", "0px"],
      background: "rgba(0, 0, 0, 0)",
      shadow: "none",
    });
    // As tall as one line of its label, not the control height.
    const box = await button.boundingBox();
    const label = await button.locator(".spar-text").boundingBox();
    expect(box?.height).toBe(label?.height);
    expect(box?.width).toBe(label?.width);
  });

  test("takes no fill under the pointer or when pressed", async ({ page }) => {
    const button = page.getByRole("button", { name: "Plain button" });
    await button.hover();
    await page.waitForTimeout(300);
    expect(await computed(button, "background-color")).toBe("rgba(0, 0, 0, 0)");
    await page.mouse.down();
    await page.waitForTimeout(300);
    expect(await computed(button, "background-color")).toBe("rgba(0, 0, 0, 0)");
    await page.mouse.up();
  });

  test("inherits the color and font of the text around it", async ({ page }) => {
    const button = page.getByRole("button", { name: "Plain button" });
    const parent = button.locator("..");
    for (const property of ["color", "font-weight", "font-size", "font-family", "line-height"]) {
      expect(await computed(button, property), property).toBe(await computed(parent, property));
    }
    expect(await computed(button, "color")).toBe(await tokenColor(page, "--spar-color-text"));
    const secondary = page.getByRole("button", { name: "Plain in secondary" });
    expect(await computed(secondary, "color")).toBe(await tokenColor(page, "--spar-color-text-secondary"));
    // The menu's button too.
    const menu = page.getByRole("button", { name: "Plain menu" });
    expect(await computed(menu, "color")).toBe(await tokenColor(page, "--spar-color-text"));
    expect(await computed(menu, "padding-left")).toBe("0px");
  });

  test("a destructive or disabled plain button keeps its meaning in the label color", async ({ page }) => {
    const destructive = page.getByRole("button", { name: "Plain destructive" });
    expect(await computed(destructive, "color")).toBe(await tokenColor(page, "--spar-color-text-destructive"));
    expect(await computed(destructive, "background-color")).toBe("rgba(0, 0, 0, 0)");
    const disabled = page.getByRole("button", { name: "Plain disabled" });
    await expect(disabled).toBeDisabled();
    expect(await computed(disabled, "color")).toBe(await tokenColor(page, "--spar-color-text-secondary"));
    expect(await computed(disabled, "background-color")).toBe("rgba(0, 0, 0, 0)");
  });

  test("keeps the focus ring and the button's keyboard action", async ({ page }) => {
    await page.keyboard.press("Shift");
    const button = page.getByRole("button", { name: "Plain button" });
    await button.focus();
    await expect(button).toBeFocused();
    expect(await computed(button, "outline-style")).toBe("solid");
    expect(await computed(button, "outline-width")).not.toBe("0px");
  });

  test("leaves the other styles as they were", async ({ page }) => {
    const filled = page.getByRole("button", { name: "Default" });
    expect(await computed(filled, "background-color")).toBe(await tokenColor(page, "--spar-color-accent"));
    expect(await computed(filled, "padding-left")).not.toBe("0px");
  });
});
