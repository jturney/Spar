import { expect, test, type Page } from "@playwright/test";
import { fixture, openRenderer } from "./harness.ts";

/**
 * Lists, from `Tests/VisualFixtures/lists.bin` and `lists-sidebar.bin`: screenshots in light and
 * dark, and the keyboard and pointer of a selectable list in real engines. The unit tests for the
 * module are in `test/lists.test.ts`; this is the engines' side: focus and `tabindex`, the keys
 * the page sends as `spar-select`, and a right click that selects nothing. Swift's side, which
 * answers with `aria-selected`, is in `Tests/SparRuntimeTests/ListTests.swift`.
 */

/** Opens a fixture; the messages the renderer sends are collected in the returned array. */
async function open(page: Page, name: string): Promise<string[]> {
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
    const app = new Renderer({ root, send });
    (window as unknown as { sparApp: unknown }).sparApp = app;
    return app.receive(new Uint8Array(frame));
  }, [...fixture(`VisualFixtures/${name}.bin`)]);
  expect(errors).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
  return sent;
}

/** Applies another frame to the session `open` made, as Swift's answer to what the page sent. */
async function receive(page: Page, name: string): Promise<void> {
  const errors = await page.evaluate((frame) => {
    const app = (window as unknown as { sparApp: { receive(frame: Uint8Array): unknown[] } }).sparApp;
    return app.receive(new Uint8Array(frame));
  }, [...fixture(`VisualFixtures/${name}.bin`)]);
  expect(errors).toEqual([]);
}

/** The rows of a windowed list the page asked for, `first,end`. */
const ranges = (sent: string[]) =>
  sent
    .map((text) => JSON.parse(text) as { kind?: string; value?: string })
    .filter((message) => message.kind === "spar-range")
    .map((message) => message.value);

/** The selection requests the page sent, as the mode each asked for. */
const requests = (sent: string[]) =>
  sent
    .map((text) => JSON.parse(text) as { kind?: string; value?: string })
    .filter((message) => message.kind === "spar-select")
    .map((message) => message.value);

/** The first selectable list: one row selected. */
const single = (page: Page) => page.getByRole("listbox").first();
/** The second: sections, several rows selected. */
const several = (page: Page) => page.getByRole("listbox").nth(1);
const rowsOf = (list: ReturnType<typeof single>) => list.getByRole("option");

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 460, height: 640 } });

    test("plain lists", async ({ page }) => {
      await open(page, "lists");
      await expect(page.locator("#root")).toHaveScreenshot(`lists-${scheme}.png`);
    });

    test("keyboard focus on a row", async ({ page }) => {
      await open(page, "lists");
      await page.keyboard.press("Shift");
      await rowsOf(single(page)).nth(2).focus();
      await expect(page.locator("#root")).toHaveScreenshot(`lists-focus-${scheme}.png`);
    });

    test("a sidebar list in a split view", async ({ page }) => {
      await open(page, "lists-sidebar");
      await expect(page.locator("#root")).toHaveScreenshot(`lists-sidebar-${scheme}.png`);
    });
  });
}

test.describe("tab stops", () => {
  test.use({ colorScheme: "light", viewport: { width: 460, height: 640 } });

  test("the selected row takes the Tab stop, and every other row none", async ({ page }) => {
    await open(page, "lists");
    const stops = await rowsOf(single(page)).evaluateAll((rows) => rows.map((row) => row.getAttribute("tabindex")));
    expect(stops).toEqual(["-1", "0", "-1", "-1"]);
    // With no selected row, the first takes it; the second list selects its first and last.
    const second = await rowsOf(several(page)).evaluateAll((rows) => rows.map((row) => row.getAttribute("tabindex")));
    expect(second).toEqual(["0", "-1", "-1", "-1"]);
  });

  test("Tab reaches the selected row, and the focus moves the stop", async ({ page }) => {
    await open(page, "lists");
    await page.keyboard.press("Tab");
    await expect(rowsOf(single(page)).nth(1)).toBeFocused();
    await rowsOf(single(page)).nth(3).focus();
    const stops = await rowsOf(single(page)).evaluateAll((rows) => rows.map((row) => row.getAttribute("tabindex")));
    expect(stops).toEqual(["-1", "-1", "-1", "0"]);
  });
});

test.describe("keyboard", () => {
  test.use({ colorScheme: "light", viewport: { width: 460, height: 640 } });

  test("an arrow moves the focus and, with one row selectable, asks to select it", async ({ page }) => {
    const sent = await open(page, "lists");
    await rowsOf(single(page)).nth(1).focus();
    await page.keyboard.press("ArrowDown");
    await expect(rowsOf(single(page)).nth(2)).toBeFocused();
    await page.keyboard.press("ArrowUp");
    await page.keyboard.press("ArrowUp");
    await expect(rowsOf(single(page)).nth(0)).toBeFocused();
    // The first row is the end: another Up goes nowhere and asks for nothing.
    await page.keyboard.press("ArrowUp");
    await expect(rowsOf(single(page)).nth(0)).toBeFocused();
    expect(requests(sent)).toEqual(["replace", "replace", "replace"]);
  });

  test("with several rows selectable an arrow only moves the focus, and Shift extends", async ({ page }) => {
    const sent = await open(page, "lists");
    await rowsOf(several(page)).nth(0).focus();
    await page.keyboard.press("ArrowDown");
    await expect(rowsOf(several(page)).nth(1)).toBeFocused();
    expect(requests(sent)).toEqual([]);
    await page.keyboard.press("Shift+ArrowDown");
    await expect(rowsOf(several(page)).nth(2)).toBeFocused();
    expect(requests(sent)).toEqual(["extend"]);
  });

  test("Home, End and Page Down go to the ends, across sections", async ({ page }) => {
    await open(page, "lists");
    await rowsOf(several(page)).nth(1).focus();
    await page.keyboard.press("End");
    await expect(rowsOf(several(page)).nth(3)).toBeFocused();
    await page.keyboard.press("Home");
    await expect(rowsOf(several(page)).nth(0)).toBeFocused();
    await page.keyboard.press("PageDown");
    await expect(rowsOf(several(page)).nth(3)).toBeFocused();
    await page.keyboard.press("PageUp");
    await expect(rowsOf(several(page)).nth(0)).toBeFocused();
  });

  test("Space toggles with several selectable and replaces with one", async ({ page }) => {
    const sent = await open(page, "lists");
    await rowsOf(single(page)).nth(0).focus();
    await page.keyboard.press("Space");
    await rowsOf(several(page)).nth(2).focus();
    await page.keyboard.press("Space");
    expect(requests(sent)).toEqual(["replace", "toggle"]);
  });

  test("Control or Command with A selects every row, only where several can be", async ({ page }) => {
    const sent = await open(page, "lists");
    await rowsOf(several(page)).nth(0).focus();
    await page.keyboard.press("ControlOrMeta+A");
    await rowsOf(single(page)).nth(0).focus();
    await page.keyboard.press("ControlOrMeta+A");
    expect(requests(sent)).toEqual(["all"]);
  });

  test("a letter moves to the next row that starts with it, and typing a word narrows it", async ({ page }) => {
    const sent = await open(page, "lists");
    const rows = rowsOf(single(page));
    await rows.nth(0).focus();
    await page.keyboard.press("s");
    await expect(rows.nth(2)).toBeFocused();
    await page.keyboard.press("a");
    // "sa" matches nothing: the focus stays.
    await expect(rows.nth(2)).toBeFocused();
    await page.waitForTimeout(800);
    await page.keyboard.press("a");
    await expect(rows.nth(3)).toBeFocused();
    expect(requests(sent)).toEqual(["replace", "replace"]);
  });
});

test.describe("pointer", () => {
  test.use({ colorScheme: "light", viewport: { width: 460, height: 640 } });

  test("a click asks to replace; Command or Control toggles and Shift extends with several", async ({ page }) => {
    const sent = await open(page, "lists");
    await rowsOf(single(page)).nth(2).click();
    await rowsOf(single(page)).nth(0).click({ modifiers: ["ControlOrMeta"] });
    // With one row selectable the modifiers mean nothing.
    expect(requests(sent)).toEqual(["replace", "replace"]);
    await rowsOf(several(page)).nth(1).click();
    await rowsOf(several(page)).nth(3).click({ modifiers: ["Shift"] });
    await rowsOf(several(page)).nth(2).click({ modifiers: ["ControlOrMeta"] });
    expect(requests(sent).slice(2)).toEqual(["replace", "extend", "toggle"]);
  });

  test("a right click asks to select nothing", async ({ page }) => {
    const sent = await open(page, "lists");
    await rowsOf(single(page)).nth(3).click({ button: "right" });
    expect(requests(sent)).toEqual([]);
  });

  test("a row with a context menu open is drawn as its target", async ({ page }) => {
    await open(page, "lists");
    const row = rowsOf(single(page)).nth(0);
    await row.evaluate((element) => element.setAttribute("data-spar-context", ""));
    const outline = await row.evaluate((element) => getComputedStyle(element).outlineStyle);
    expect(outline).toBe("solid");
    await row.evaluate((element) => element.removeAttribute("data-spar-context"));
    expect(await row.evaluate((element) => getComputedStyle(element).outlineStyle)).toBe("none");
  });

  test("a Shift-click selects no text between rows", async ({ page }) => {
    await open(page, "lists");
    await rowsOf(several(page)).nth(0).click();
    await rowsOf(several(page)).nth(3).click({ modifiers: ["Shift"] });
    expect(await page.evaluate(() => window.getSelection()?.toString() ?? "")).toBe("");
  });
});

test.describe("structure", () => {
  test.use({ colorScheme: "light", viewport: { width: 460, height: 640 } });

  test("sections are named groups and their headers are hidden from assistive technology", async ({ page }) => {
    await open(page, "lists");
    await expect(page.getByRole("group", { name: "Pinned" })).toBeVisible();
    await expect(page.getByRole("group", { name: "Other" })).toBeVisible();
    await expect(page.locator(".spar-list-section-header").first()).toHaveAttribute("aria-hidden", "true");
  });

  test("a list with no selection is a list of items with no tab stops", async ({ page }) => {
    await open(page, "lists");
    const list = page.getByRole("list");
    await expect(list).toHaveCount(1);
    const items = await list.getByRole("listitem").evaluateAll((rows) => rows.map((row) => row.getAttribute("tabindex")));
    expect(items).toEqual([null, null, null]);
  });

  test("in a split view's sidebar the automatic style is the sidebar's, with rows a gap apart", async ({ page }) => {
    await open(page, "lists-sidebar");
    const sidebar = page.locator(".spar-split-sidebar .spar-list").first();
    const rows = sidebar.getByRole("option");
    const first = await rows.nth(0).boundingBox();
    const second = await rows.nth(1).boundingBox();
    // Rows are one row height apart, the gap being inside each row's transparent border.
    expect((second?.y ?? 0) - (first?.y ?? 0)).toBeCloseTo(first?.height ?? 0, 0);
    expect(await rows.nth(0).evaluate((row) => getComputedStyle(row).borderTopLeftRadius)).toBe("6px");
    expect(await sidebar.evaluate((list) => getComputedStyle(list).backgroundColor)).toBe("rgba(0, 0, 0, 0)");
    // The same rows in the detail column keep the plain style: no radius, a divider.
    const plain = page.locator(".spar-split-detail .spar-list").first().getByRole("option").first();
    expect(await plain.evaluate((row) => getComputedStyle(row).borderTopLeftRadius)).toBe("0px");
    expect(await plain.evaluate((row) => getComputedStyle(row).borderBottomWidth)).toBe("1px");
  });
});

test.describe("windowing", () => {
  test.use({ colorScheme: "light", viewport: { width: 340, height: 360 } });

  test("ten thousand rows render a bounded number, in a body as tall as all of them", async ({ page }) => {
    const sent = await open(page, "lists-windowed");
    const list = page.getByRole("listbox");
    expect(await list.getByRole("option").count()).toBe(60);
    // Sixty rows is more than the view needs, so the page asks for fewer.
    await expect.poll(() => ranges(sent)).toEqual(["0,20"]);
    expect(await list.locator(".spar-list-body").evaluate((body) => body.getBoundingClientRect().height)).toBe(320_000);
    expect(await list.evaluate((element) => element.scrollHeight)).toBe(320_000);
    // The list is the scroller, 320 pixels of the 10,000 rows.
    expect(await list.evaluate((element) => element.clientHeight)).toBe(320);
    await expect(list.getByRole("option").first()).toHaveAttribute("aria-posinset", "1");
    await expect(list.getByRole("option").first()).toHaveAttribute("aria-setsize", "10000");
  });

  test("a row is one row height and clips what is taller", async ({ page }) => {
    await open(page, "lists-windowed");
    const heights = await page
      .getByRole("option")
      .evaluateAll((rows) => rows.slice(0, 5).map((row) => row.getBoundingClientRect().height));
    expect(heights).toEqual([32, 32, 32, 32, 32]);
  });

  test("scrolling to the end asks for the rows there, and the frame that answers is drawn in place", async ({ page }) => {
    const sent = await open(page, "lists-windowed");
    const list = page.getByRole("listbox");
    await list.evaluate((element) => {
      element.scrollTop = element.scrollHeight;
    });
    await expect.poll(() => ranges(sent)).toContain("9980,10000");
    await receive(page, "lists-windowed-end");
    const rows = list.getByRole("option");
    expect(await rows.count()).toBe(20);
    await expect(rows.first()).toHaveAttribute("aria-posinset", "9981");
    // The rows sit where they would if every row were there: the last at the bottom.
    const last = await rows.last().boundingBox();
    const box = await list.boundingBox();
    expect((last?.y ?? 0) + (last?.height ?? 0)).toBeCloseTo((box?.y ?? 0) + (box?.height ?? 0), 0);
    await expect(list.getByRole("option", { selected: true })).toHaveText("Row 9990");
  });

  test("End from the keyboard scrolls to the last row, waits for it, then focuses and selects it", async ({ page }) => {
    const sent = await open(page, "lists-windowed");
    await page.getByRole("option").first().focus();
    await page.keyboard.press("End");
    await expect.poll(() => ranges(sent)).toContain("9980,10000");
    // Nothing is selected until the row exists.
    expect(requests(sent)).toEqual([]);
    await receive(page, "lists-windowed-end");
    const last = page.getByRole("option").last();
    await expect(last).toBeFocused();
    await expect(last).toHaveAttribute("aria-posinset", "10000");
    expect(requests(sent)).toEqual(["replace"]);
  });

  test("the focus ring of a row in a windowed list is not clipped", async ({ page }) => {
    await open(page, "lists-windowed");
    await page.keyboard.press("Shift");
    await page.getByRole("option").nth(2).focus();
    await expect(page.getByRole("listbox")).toHaveScreenshot("lists-windowed-focus-light.png");
  });
});

test.describe("motion", () => {
  test.use({ colorScheme: "light", viewport: { width: 300, height: 300 } });

  // A leaving row is hidden from assistive technology, so rows are found by class.
  const row = (page: Page, title: string) => page.locator(".spar-list-row").filter({ hasText: title });
  const opacity = (page: Page, title: string) =>
    row(page, title).evaluate((element) => Number(getComputedStyle(element).opacity));

  async function pauseAt(page: Page, fraction: number): Promise<void> {
    await page.evaluate((fraction) => {
      for (const animation of document.getAnimations()) {
        animation.pause();
        animation.currentTime = Number(animation.effect?.getComputedTiming().duration ?? 0) * fraction;
      }
    }, fraction);
  }

  async function finishAll(page: Page): Promise<void> {
    await page.evaluate(async () => {
      for (const animation of document.getAnimations()) {
        animation.finish();
      }
      await new Promise((resolve) => setTimeout(resolve, 0));
    });
  }

  test("the transition is on the row element, which leaves in place and is then reported left", async ({ page }) => {
    const sent = await open(page, "lists-motion");
    await expect(page.getByRole("listitem")).toHaveCount(3);
    await expect(row(page, "Drafts")).toHaveAttribute("data-spar-transition", /.+/);
    await receive(page, "lists-motion-leave");
    // The row is out of flow, inert and hidden, where it was, and fading out.
    const leaving = row(page, "Drafts");
    await expect(leaving).toHaveCount(1);
    expect(await leaving.evaluate((element) => getComputedStyle(element).position)).toBe("absolute");
    expect(await leaving.evaluate((element) => element.hasAttribute("inert"))).toBe(true);
    await pauseAt(page, 0.5);
    const fading = await opacity(page, "Drafts");
    expect(fading).toBeGreaterThan(0);
    expect(fading).toBeLessThan(1);
    // The slide moves the row sideways as well as fading it.
    expect(await leaving.evaluate((element) => getComputedStyle(element).transform)).not.toBe("none");
    expect(sent.map((text) => JSON.parse(text) as { t: string }).filter((message) => message.t === "left")).toEqual([]);
    await finishAll(page);
    await expect
      .poll(() => sent.map((text) => JSON.parse(text) as { t: string }).filter((message) => message.t === "left").length)
      .toBe(1);
    await receive(page, "lists-motion-freed");
    await expect(page.getByRole("listitem")).toHaveCount(2);
    await expect(row(page, "Drafts")).toHaveCount(0);
  });

  test("an inserted row plays the transition in, while the rows below make room", async ({ page }) => {
    await open(page, "lists-motion");
    await receive(page, "lists-motion-leave");
    await finishAll(page);
    await receive(page, "lists-motion-freed");
    await receive(page, "lists-motion-insert");
    await expect(row(page, "Notes")).toHaveCount(1);
    await pauseAt(page, 0.5);
    const entering = await opacity(page, "Notes");
    expect(entering).toBeGreaterThan(0);
    expect(entering).toBeLessThan(1);
    await finishAll(page);
    expect(await opacity(page, "Notes")).toBe(1);
    expect(await page.evaluate(() => document.getAnimations().length)).toBe(0);
  });
});
