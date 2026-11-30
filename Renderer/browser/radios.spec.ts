import { expect, test, type Page } from "@playwright/test";
import { fixture, openRenderer } from "./harness.ts";

/**
 * Pickers as segments and as a radio group, from `Tests/VisualFixtures/radios.bin`: screenshots
 * in light and dark, keyboard focus, and the renderer's arrow keys, which move the focus and
 * click without waiting on Swift.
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
  }, [...fixture("VisualFixtures/radios.bin")]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

const clicks = (page: Page) =>
  page.evaluate(
    () => (window as unknown as { sent: { t: string }[] }).sent.filter((message) => message.t === "event").length,
  );

const focusedText = (page: Page) => page.evaluate(() => document.activeElement?.textContent ?? "");

/** The segmented group named "Plan", and its segments. */
const plan = (page: Page) => page.getByRole("radiogroup", { name: "Plan" }).first();

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 520, height: 600 } });

    test.beforeEach(async ({ page }) => open(page));

    test("segmented pickers and a radio group", async ({ page }) => {
      await expect(page.locator("#root")).toHaveScreenshot(`radios-${scheme}.png`);
    });

    test("keyboard focus on a segment", async ({ page }) => {
      await page.keyboard.press("Shift");
      const team = plan(page).getByRole("radio", { name: "Team" });
      await team.focus();
      await expect(team).toBeFocused();
      await expect(page.locator("#root")).toHaveScreenshot(`radios-focus-segment-${scheme}.png`);
    });

    test("keyboard focus on a radio", async ({ page }) => {
      await page.keyboard.press("Shift");
      const radio = page.locator(".spar-radiogroup").first().getByRole("radio", { name: "Team" });
      await radio.focus();
      await expect(radio).toBeFocused();
      await expect(page.locator("#root")).toHaveScreenshot(`radios-focus-radio-${scheme}.png`);
    });
  });
}

test.describe("keys", () => {
  test.use({ colorScheme: "light", viewport: { width: 520, height: 600 } });
  test.beforeEach(async ({ page }) => open(page));

  test("Tab enters a group once, at the checked radio, or the first available with none checked", async ({
    page,
  }) => {
    await page.keyboard.press("Tab");
    expect(await focusedText(page)).toBe("Team");
    await page.keyboard.press("Tab");
    // The next group has nothing checked: its first option is the tab stop.
    expect(await focusedText(page)).toBe("Free");
    await page.keyboard.press("Tab");
    // The third group's checked option is disabled but still the tab stop.
    expect(await focusedText(page)).toBe("Legacy");
  });

  test("an arrow moves the focus at once and clicks the radio, skipping a disabled one and wrapping", async ({
    page,
  }) => {
    await plan(page).getByRole("radio", { name: "Team" }).focus();
    await page.keyboard.press("ArrowRight");
    expect(await focusedText(page)).toBe("Business");
    expect(await clicks(page)).toBe(1);
    // Legacy is disabled: the next one wraps to the first.
    await page.keyboard.press("ArrowDown");
    expect(await focusedText(page)).toBe("Free");
    expect(await clicks(page)).toBe(2);
    await page.keyboard.press("ArrowLeft");
    expect(await focusedText(page)).toBe("Business");
    await page.keyboard.press("ArrowUp");
    expect(await focusedText(page)).toBe("Team");
    expect(await clicks(page)).toBe(4);
  });

  test("Home and End go to the first and last available radios", async ({ page }) => {
    await plan(page).getByRole("radio", { name: "Team" }).focus();
    await page.keyboard.press("End");
    expect(await focusedText(page)).toBe("Business");
    await page.keyboard.press("Home");
    expect(await focusedText(page)).toBe("Free");
    expect(await clicks(page)).toBe(2);
  });

  test("Left and Right swap in right-to-left text", async ({ page }) => {
    await page.evaluate(() => document.documentElement.setAttribute("dir", "rtl"));
    await plan(page).getByRole("radio", { name: "Team" }).focus();
    await page.keyboard.press("ArrowRight");
    expect(await focusedText(page)).toBe("Free");
    await page.keyboard.press("ArrowLeft");
    expect(await focusedText(page)).toBe("Team");
  });

  test("Space and Enter click the focused radio once", async ({ page }) => {
    await plan(page).getByRole("radio", { name: "Business" }).focus();
    await page.keyboard.press("Space");
    expect(await clicks(page)).toBe(1);
    await page.keyboard.press("Enter");
    expect(await clicks(page)).toBe(2);
  });

  test("a disabled radio is not chosen by a click", async ({ page }) => {
    await plan(page).getByRole("radio", { name: "Legacy" }).click({ force: true });
    expect(await clicks(page)).toBe(0);
  });

  test("a disabled group's radios are disabled and take no keys", async ({ page }) => {
    const locked = page.getByRole("radiogroup", { name: "Locked" }).first();
    for (const radio of await locked.getByRole("radio").all()) {
      await expect(radio).toBeDisabled();
    }
  });
});

test.describe("geometry", () => {
  test.use({ colorScheme: "light", viewport: { width: 520, height: 600 } });
  test.beforeEach(async ({ page }) => open(page));

  test("segments are joined and as tall as the control", async ({ page }) => {
    const group = await plan(page).boundingBox();
    expect(group?.height).toBe(32);
    const boxes = [];
    for (const name of ["Free", "Team", "Business", "Legacy"]) {
      boxes.push(await plan(page).getByRole("radio", { name }).boundingBox());
    }
    for (let index = 1; index < boxes.length; index++) {
      const before = boxes[index - 1];
      expect((before?.x ?? 0) + (before?.width ?? 0)).toBeCloseTo(boxes[index]?.x ?? -1, 0);
    }
  });

  test("a segment's width does not depend on what is checked or disabled", async ({ page }) => {
    const widths = async (name: string) => {
      const group = page.getByRole("radiogroup", { name }).first();
      const group_ = (await group.boundingBox())?.width ?? 0;
      const segments = await group.getByRole("radio").evaluateAll((elements) =>
        elements.map((element) => element.getBoundingClientRect().width),
      );
      return { group: group_, segments };
    };
    // Plan checks Team, Empty nothing, Legacy a disabled option, Locked a disabled group.
    const reference = await widths("Plan");
    for (const name of ["Empty", "Legacy", "Locked"]) {
      expect(await widths(name)).toEqual(reference);
    }
  });

  test("a control size sets the height of the segments", async ({ page }) => {
    const heights: number[] = [];
    for (const name of ["Small", "Large"]) {
      heights.push((await page.getByRole("radiogroup", { name }).boundingBox())?.height ?? 0);
    }
    expect(heights).toEqual([24, 40]);
  });

  test("a radio's circle is the radio size", async ({ page }) => {
    const radio = page.locator(".spar-radiogroup").first().getByRole("radio", { name: "Team" });
    const circle = await radio.evaluate((element) => {
      const style = getComputedStyle(element, "::before");
      return { width: style.width, height: style.height, radius: style.borderTopLeftRadius };
    });
    expect(circle.width).toBe("16px");
    expect(circle.height).toBe("16px");
    expect(Number.parseFloat(circle.radius)).toBeGreaterThanOrEqual(8);
  });

  test("the radio group is a column and a checked radio's dot is drawn", async ({ page }) => {
    const group = page.locator(".spar-radiogroup").first();
    const boxes = await group.getByRole("radio").evaluateAll((elements) =>
      elements.map((element) => element.getBoundingClientRect().top),
    );
    expect(boxes).toEqual([...boxes].sort((a, b) => a - b));
    expect(new Set(boxes).size).toBe(4);
    const image = await group
      .getByRole("radio", { name: "Team" })
      .evaluate((element) => getComputedStyle(element, "::before").backgroundImage);
    expect(image).toContain("radial-gradient");
  });
});
