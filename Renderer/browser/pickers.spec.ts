import { expect, test, type Page } from "@playwright/test";
import { applyFrame, fixture, openRenderer } from "./harness.ts";

/**
 * Pickers in the menu style, from `Tests/VisualFixtures/pickers.bin`: screenshots closed, open
 * and focused in light and dark, the menu's focus and scrolling, and the button's size.
 */

async function open(page: Page): Promise<void> {
  await openRenderer(page);
  await page.evaluate((bytes) => {
    const root = document.getElementById("root") as HTMLElement;
    const sent: unknown[] = [];
    (window as unknown as { sent: unknown[] }).sent = sent;
    const Renderer = (window as unknown as {
      SparRenderer: new (options: object) => { receive(frame: Uint8Array): unknown[] };
    }).SparRenderer;
    const errors = new Renderer({ root, send: (message: string) => sent.push(JSON.parse(message)) }).receive(
      new Uint8Array(bytes),
    );
    if (errors.length > 0) {
      throw new Error(`frame errors: ${JSON.stringify(errors)}`);
    }
  }, [...fixture("VisualFixtures/pickers.bin")]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

const events = (page: Page) =>
  page.evaluate(() =>
    (window as unknown as { sent: { t: string }[] }).sent.filter((message) => message.t === "event").length,
  );

const focusedText = (page: Page) => page.evaluate(() => document.activeElement?.textContent ?? "");

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 520, height: 520 } });

    test.beforeEach(async ({ page }) => open(page));

    test("pickers, closed", async ({ page }) => {
      await expect(page.locator("#root")).toHaveScreenshot(`pickers-${scheme}.png`);
    });

    test("a picker's menu, open at the checked item", async ({ page }) => {
      await page.getByRole("button", { name: "Plan: Team" }).click();
      await expect(page.getByRole("menuitemradio", { name: "Team" })).toBeFocused();
      await expect(page).toHaveScreenshot(`pickers-open-${scheme}.png`);
    });

    test("an empty optional picker's menu, with its clear item", async ({ page }) => {
      await page.getByRole("button", { name: "Owner: Choose an owner" }).click();
      await expect(page.getByRole("menuitemradio", { name: "No owner" })).toBeFocused();
      await expect(page).toHaveScreenshot(`pickers-empty-open-${scheme}.png`);
    });

    test("a long list's menu, scrolled to the checked item", async ({ page }) => {
      await page.getByRole("button", { name: "Number: Item 120" }).click();
      await expect(page.getByRole("menuitemradio", { name: "Item 120" })).toBeFocused();
      await expect(page).toHaveScreenshot(`pickers-long-open-${scheme}.png`);
    });

    test("keyboard focus on a picker's button", async ({ page }) => {
      await page.keyboard.press("Shift");
      const button = page.getByRole("button", { name: "Plan: Team" });
      await button.focus();
      await expect(button).toBeFocused();
      await expect(page.locator("#root")).toHaveScreenshot(`pickers-focus-${scheme}.png`);
    });
  });
}

test.describe("behavior", () => {
  test.use({ colorScheme: "light", viewport: { width: 520, height: 520 } });
  test.beforeEach(async ({ page }) => open(page));

  test("the button is named for its title and value, and has no accessible sizers", async ({ page }) => {
    const button = page.getByRole("button", { name: "Plan: Team" });
    await expect(button).toHaveAttribute("aria-haspopup", "menu");
    await expect(button).toHaveAttribute("aria-expanded", "false");
    expect(await button.locator(".spar-picker-sizer[aria-hidden=true]").count()).toBe(4);
    await button.click();
    await expect(button).toHaveAttribute("aria-expanded", "true");
  });

  test("the button is as wide as its widest option", async ({ page }) => {
    const widths = await page.evaluate(() => {
      const button = document.querySelector<HTMLElement>(".spar-picker-button") as HTMLElement;
      const label = button.querySelector<HTMLElement>(".spar-picker-label") as HTMLElement;
      const sizers = [...button.querySelectorAll<HTMLElement>(".spar-picker-sizer")];
      return {
        label: label.getBoundingClientRect().width,
        widest: Math.max(...sizers.map((sizer) => sizer.getBoundingClientRect().width)),
        value: (button.querySelector(".spar-picker-value") as HTMLElement).getBoundingClientRect().width,
      };
    });
    expect(widths.label).toBeCloseTo(widths.widest, 1);
    expect(widths.value).toBeCloseTo(widths.widest, 1);
  });

  test("the keyboard opens the menu, moves through it and chooses", async ({ page }) => {
    const button = page.getByRole("button", { name: "Plan: Team" });
    await button.focus();
    await page.keyboard.press("ArrowDown");
    await expect(page.getByRole("menuitemradio", { name: "Team" })).toBeFocused();
    await page.keyboard.press("ArrowDown");
    expect(await focusedText(page)).toBe("Business");
    // A disabled option is skipped.
    await page.keyboard.press("ArrowDown");
    expect(await focusedText(page)).toBe("Free");
    await page.keyboard.press("Escape");
    await expect(button).toBeFocused();
    expect(await events(page)).toBe(0);

    await page.keyboard.press("Enter");
    await page.keyboard.press("ArrowDown");
    await page.keyboard.press("Enter");
    expect(await events(page)).toBe(1);
    await expect(page.getByRole("menu").first()).toBeHidden();
    await expect(button).toBeFocused();
  });

  test("a disabled option is shown but cannot be chosen", async ({ page }) => {
    await page.getByRole("button", { name: "Plan: Team" }).click();
    const legacy = page.getByRole("menuitemradio", { name: "Legacy" });
    await expect(legacy).toHaveAttribute("aria-disabled", "true");
    await legacy.click({ force: true });
    expect(await events(page)).toBe(0);
  });

  test("a disabled picker's button is disabled", async ({ page }) => {
    await expect(page.getByRole("button", { name: "Locked: Free" })).toBeDisabled();
  });

  test("a long list scrolls inside the menu and opens at the checked item", async ({ page }) => {
    await page.getByRole("button", { name: "Number: Item 120" }).click();
    const checked = page.getByRole("menuitemradio", { name: "Item 120" });
    await expect(checked).toBeFocused();
    const geometry = await page.evaluate(() => {
      const menu = [...document.querySelectorAll<HTMLElement>("[role=menu]")].find((each) => each.matches(":popover-open"))!;
      const item = document.activeElement as HTMLElement;
      const menuBox = menu.getBoundingClientRect();
      const itemBox = item.getBoundingClientRect();
      return {
        height: menuBox.height,
        top: menuBox.top,
        bottom: menuBox.bottom,
        scrolls: menu.scrollHeight > menu.clientHeight,
        scrolled: menu.scrollTop > 0,
        itemInside: itemBox.top >= menuBox.top && itemBox.bottom <= menuBox.bottom,
        limit: Number.parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--spar-menu-max-height")),
      };
    });
    expect(geometry.limit).toBe(320);
    expect(geometry.height).toBeLessThanOrEqual(320);
    expect(geometry.scrolls).toBe(true);
    expect(geometry.scrolled).toBe(true);
    expect(geometry.itemInside).toBe(true);
    expect(geometry.top).toBeGreaterThanOrEqual(0);
    expect(geometry.bottom).toBeLessThanOrEqual(520);
  });

  test("a menu is lowered to fit a short window", async ({ page }) => {
    await page.setViewportSize({ width: 520, height: 240 });
    await page.getByRole("button", { name: "Plan: Team" }).focus();
    await page.keyboard.press("Enter");
    const box = await page.evaluate(() => {
      const menu = [...document.querySelectorAll<HTMLElement>("[role=menu]")].find((each) => each.matches(":popover-open"))!;
      const rect = menu.getBoundingClientRect();
      return { top: rect.top, bottom: rect.bottom };
    });
    expect(box.top).toBeGreaterThanOrEqual(0);
    expect(box.bottom).toBeLessThanOrEqual(240);
  });

  test("the control size sets the button's height", async ({ page }) => {
    const heights: number[] = [];
    for (const name of ["Small: Free", "Regular: Free", "Large: Free"]) {
      heights.push((await page.getByRole("button", { name }).boundingBox())?.height ?? 0);
    }
    expect(heights).toEqual([24, 32, 40]);
  });

  test("the placeholder reads in the placeholder color", async ({ page }) => {
    const colors = await page.evaluate(() => {
      const placeholder = document.querySelector(".spar-picker-placeholder") as HTMLElement;
      const probe = document.createElement("span");
      probe.style.color = "var(--spar-color-text-placeholder)";
      document.body.append(probe);
      const expected = getComputedStyle(probe).color;
      probe.remove();
      return { actual: getComputedStyle(placeholder).color, expected };
    });
    expect(colors.actual).toBe(colors.expected);
  });
});

test.describe("a title wider than the button", () => {
  test.use({ colorScheme: "light", viewport: { width: 520, height: 520 } });

  test("is cut with an ellipsis, keeps its full name, and the menu lists the full title", async ({ page }) => {
    const title = "Archived: kept for reference elsewhere, with its full history";
    await openRenderer(page);
    await applyFrame(page, fixture("LayoutFixtures/menu-picker-fits-its-column.bin"), { width: 400, height: 300 });
    await page.evaluate(() => document.fonts.ready);

    const button = page.getByRole("button", { name: `Status: ${title}` });
    await expect(button).toHaveCount(1);
    const cut = await button.evaluate((element) => {
      const value = element.querySelector(".spar-picker-value") as HTMLElement;
      return {
        width: element.getBoundingClientRect().width,
        ellipsis: getComputedStyle(value).textOverflow,
        overflowing: value.scrollWidth > value.clientWidth,
        text: value.textContent,
      };
    });
    expect(cut.width).toBe(284);
    expect(cut.ellipsis).toBe("ellipsis");
    expect(cut.overflowing).toBe(true);
    expect(cut.text).toBe(title);

    await button.click();
    await expect(page.getByRole("menuitemradio", { name: title })).toBeVisible();
  });

  const title = "Archived: kept for reference elsewhere, with its full history";

  async function openCut(page: Page) {
    await openRenderer(page);
    await applyFrame(page, fixture("LayoutFixtures/menu-picker-fits-its-column.bin"), { width: 400, height: 300 });
    await page.evaluate(() => document.fonts.ready);
    return page.getByRole("button", { name: `Status: ${title}` });
  }

  test("shows its full title in the tooltip on hover", async ({ page }) => {
    const button = await openCut(page);
    await button.hover();
    const tip = page.locator(".spar-tooltip");
    await expect(tip).toBeVisible();
    await expect(tip).toHaveText(title);
  });

  test("shows its own help rather than the title", async ({ page }) => {
    const button = await openCut(page);
    await button.evaluate((element) => element.setAttribute("data-spar-help", "Where the item stands"));
    await button.hover();
    await expect(page.locator(".spar-tooltip")).toHaveText("Where the item stands");
  });

  test("whose title is not cut shows no tooltip", async ({ page }) => {
    await open(page);
    const button = page.getByRole("button", { name: "Plan: Team" });
    const overflowing = await button.evaluate((element) => {
      const value = element.querySelector(".spar-picker-value") as HTMLElement;
      return value.scrollWidth > value.clientWidth;
    });
    expect(overflowing).toBe(false);
    await button.hover();
    // Past the tooltip's delay, which is 500ms.
    await page.waitForTimeout(900);
    await expect(page.locator(".spar-tooltip")).toBeHidden();
  });
});
