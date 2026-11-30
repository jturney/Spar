import { expect, test, type Page } from "@playwright/test";
import { fixture, openRenderer } from "./harness.ts";

/**
 * Search fields, from `Tests/VisualFixtures/searchfields.bin`: screenshots in light and dark, the
 * clear button that CSS alone shows and hides, clearing by button and by Escape, the debounce and
 * what Enter sends. The unit tests for the module are in `test/searchfields.test.ts`; this is the
 * engines' side: `type="search"` without its own decoration, and the real order of key and input
 * events.
 */

/** Opens the fixture; the messages the renderer sends are collected in the returned array. */
async function open(page: Page): Promise<string[]> {
  await openRenderer(page);
  const sent: string[] = [];
  await page.exposeFunction("sparSent", (message: string) => sent.push(message));
  const errors = await page.evaluate((frame) => {
    const root = document.getElementById("root") as HTMLElement;
    root.style.width = "auto";
    root.style.height = "auto";
    const Renderer = (window as unknown as { SparRenderer: new (options: object) => { receive(frame: Uint8Array): unknown[] } })
      .SparRenderer;
    const send = (message: string) => void (window as unknown as { sparSent(m: string): void }).sparSent(message);
    return new Renderer({ root, send }).receive(new Uint8Array(frame));
  }, [...fixture("VisualFixtures/searchfields.bin")]);
  expect(errors).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
  return sent;
}

/** What the page sent, as short text. */
const summary = (sent: string[]) =>
  sent.map((text) => {
    const message = JSON.parse(text) as { kind?: string; value?: string };
    return `${message.kind} ${message.value ?? ""}`.trim();
  });

/** The field of a search group, by its prompt. */
const input = (page: Page, prompt: string) => page.getByRole("searchbox", { name: prompt, exact: true }).first();
/** The clear button next to a field. */
const clearOf = (page: Page, prompt: string) => input(page, prompt).locator("xpath=following-sibling::button");

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 560, height: 520 } });
    test.beforeEach(async ({ page }) => void (await open(page)));

    test("search fields", async ({ page }) => {
      await expect(page.locator("#root")).toHaveScreenshot(`searchfields-${scheme}.png`);
    });

    test("keyboard focus on a search field", async ({ page }) => {
      await page.keyboard.press("Shift");
      await input(page, "Search files").focus();
      await expect(page.locator("#root")).toHaveScreenshot(`searchfields-focus-${scheme}.png`);
    });
  });
}

test.describe("behavior", () => {
  test.use({ colorScheme: "light", viewport: { width: 560, height: 520 } });

  test("the clear button shows only while the field has text", async ({ page }) => {
    await open(page);
    const field = input(page, "Search");
    await expect(clearOf(page, "Search")).toBeHidden();
    await expect(clearOf(page, "Search files")).toBeVisible();
    await field.focus();
    await page.keyboard.type("a");
    await expect(clearOf(page, "Search")).toBeVisible();
    await page.keyboard.press("Backspace");
    await expect(clearOf(page, "Search")).toBeHidden();
  });

  test("a disabled field has no clear button", async ({ page }) => {
    await open(page);
    await expect(input(page, "Locked")).toBeDisabled();
    await expect(clearOf(page, "Locked")).toBeHidden();
  });

  test("the engine's own cancel button and decoration are gone", async ({ page }) => {
    await open(page);
    const appearance = await input(page, "Search files").evaluate((element) => {
      const style = getComputedStyle(element);
      return { appearance: style.getPropertyValue("-webkit-appearance") || style.appearance };
    });
    expect(appearance.appearance).toBe("none");
  });

  test("clicking the clear button empties the field, focuses it and reports an ordinary edit", async ({ page }) => {
    const sent = await open(page);
    const field = input(page, "Search files");
    await clearOf(page, "Search files").click();
    expect(await field.inputValue()).toBe("");
    await expect(field).toBeFocused();
    await expect(clearOf(page, "Search files")).toBeHidden();
    await expect.poll(() => summary(sent)).toEqual(["input"]);
    expect(JSON.parse(sent[0] ?? "{}")).toMatchObject({ kind: "input", value: "", seq: 1 });
  });

  test("Escape clears a field with text and does nothing in an empty one", async ({ page }) => {
    const sent = await open(page);
    const empty = input(page, "Search");
    await empty.focus();
    await page.keyboard.press("Escape");
    await page.waitForTimeout(350);
    expect(sent).toEqual([]);
    const field = input(page, "Search files");
    await field.focus();
    await page.keyboard.press("Escape");
    expect(await field.inputValue()).toBe("");
    await expect.poll(() => summary(sent)).toEqual(["input"]);
  });

  test("a debounced field reports once, after the typing stops", async ({ page }) => {
    const sent = await open(page);
    const field = input(page, "Search files");
    await field.focus();
    await field.press("End");
    await page.keyboard.type("abc", { delay: 40 });
    expect(sent).toEqual([]);
    await expect.poll(() => sent.length, { timeout: 2000 }).toBe(1);
    expect(JSON.parse(sent[0] ?? "{}")).toMatchObject({ kind: "input", value: "quarterlyabc", seq: 1 });
    await page.waitForTimeout(400);
    expect(sent.length).toBe(1);
  });

  test("a field with no debounce reports every keystroke", async ({ page }) => {
    const sent = await open(page);
    await input(page, "Search").focus();
    await page.keyboard.type("ab");
    expect(summary(sent)).toEqual(["input a", "input ab"]);
  });

  test("Enter sends the held text at once and then submits it, in that order", async ({ page }) => {
    const sent = await open(page);
    const field = input(page, "Search files");
    await field.evaluate((element) => {
      const log: string[] = [];
      (window as unknown as { __submits: string[] }).__submits = log;
      element.addEventListener("spar-submit", (event) => log.push((event as CustomEvent).detail as string));
      element.addEventListener("input", () => log.push("input event"));
    });
    await field.focus();
    await field.press("End");
    await page.keyboard.type("x");
    await page.keyboard.press("Enter");
    expect(summary(sent)).toEqual(["input quarterlyx"]);
    expect(await page.evaluate(() => (window as unknown as { __submits: string[] }).__submits)).toEqual([
      "input event",
      "quarterlyx",
    ]);
  });

  test("leaving the field sends what is held", async ({ page }) => {
    const sent = await open(page);
    const field = input(page, "Search files");
    await field.focus();
    await field.press("End");
    await page.keyboard.type("z");
    await page.keyboard.press("Tab");
    expect(summary(sent)).toEqual(["input quarterlyz"]);
  });
});

test.describe("geometry", () => {
  test.use({ colorScheme: "light", viewport: { width: 560, height: 520 } });
  test.beforeEach(async ({ page }) => void (await open(page)));

  test("a field is as tall as a control, with the magnifier inside its start and the button inside its end", async ({ page }) => {
    const field = input(page, "Search files");
    const box = await field.boundingBox();
    expect(box?.height).toBe(32);
    const group = field.locator("xpath=..");
    const magnifier = await group.locator("svg").first().boundingBox();
    const clear = await clearOf(page, "Search files").boundingBox();
    expect(magnifier).not.toBeNull();
    expect(clear).not.toBeNull();
    if (box === null || magnifier === null || clear === null) {
      return;
    }
    expect(magnifier.x).toBeGreaterThanOrEqual(box.x);
    expect(magnifier.x + magnifier.width).toBeLessThanOrEqual(box.x + 36);
    expect(clear.x + clear.width).toBeLessThanOrEqual(box.x + box.width);
    expect(clear.x).toBeGreaterThan(box.x + box.width - 40);
    // Vertically centered.
    expect(Math.abs(magnifier.y + magnifier.height / 2 - (box.y + box.height / 2))).toBeLessThanOrEqual(0.5);
    expect(Math.abs(clear.y + clear.height / 2 - (box.y + box.height / 2))).toBeLessThanOrEqual(0.5);
  });

  test("a toolbar field takes the search width and a sidebar's field the control color", async ({ page }) => {
    const toolbar = page.locator(".spar-search-toolbar");
    expect((await toolbar.boundingBox())?.width).toBe(220);
    const control = await page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue("--spar-color-control").trim());
    const background = (selector: string) =>
      page.locator(selector).locator(".spar-search-input").evaluate((element) => getComputedStyle(element).backgroundColor);
    const probe = await page.evaluate((color) => {
      const element = document.createElement("div");
      element.style.backgroundColor = color;
      document.body.append(element);
      const resolved = getComputedStyle(element).backgroundColor;
      element.remove();
      return resolved;
    }, control);
    expect(await background(".spar-search-sidebar")).toBe(probe);
    expect(await background(".spar-split-sidebar")).toBe(probe);
    expect(await background(".spar-search:not(.spar-search-sidebar):not(.spar-search-toolbar) >> nth=0")).not.toBe(probe);
  });
});
