import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Locator, type Page, test } from "@playwright/test";
import { fixture } from "./harness.ts";

/**
 * Text in runs in real engines, from `Tests/VisualFixtures/text-runs.bin`: styled runs, a font's
 * weight, italics and family, runs that wrap, are cut by a line limit, are selected together and
 * break a long word, and links in text that open natively and that the app opens itself.
 */

const dist = new URL("../dist/", import.meta.url);

const page = `<!doctype html>
<html><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css"></head>
<body>
  <div id="root"></div>
  <script type="module">
    import { Renderer } from "/spar-renderer.js";
    window.sent = [];
    window.app = new Renderer({
      root: document.getElementById("root"),
      send: (message) => window.sent.push(JSON.parse(message)),
    });
    window.app.start();
  </script>
</body></html>`;

interface Sent {
  t: string;
  h?: number;
  kind?: string;
}

async function open(browserPage: Page): Promise<void> {
  await browserPage.route("http://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    const file = { "/spar-renderer.js": "spar-renderer.js", "/spar.css": "spar.css" }[path];
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
    } else if (file !== undefined && existsSync(fileURLToPath(new URL(file, dist)))) {
      await route.fulfill({
        contentType: file.endsWith(".css") ? "text/css" : "text/javascript",
        body: readFileSync(new URL(file, dist)),
      });
    } else {
      await route.fulfill({ status: 404 });
    }
  });
  // A link the browser follows lands on a page of its own, not the network.
  await browserPage.context().route("https://docs.example/**", (route) =>
    route.fulfill({ contentType: "text/html", body: "<!doctype html><title>Guide</title>" }),
  );
  await browserPage.goto("http://spar.test/");
  await browserPage.waitForFunction(() => "app" in window);
  const errors = await browserPage.evaluate(
    (frame) => (window as unknown as { app: { receive(frame: Uint8Array): unknown[] } }).app.receive(new Uint8Array(frame)),
    [...fixture("VisualFixtures/text-runs.bin")],
  );
  expect(errors).toEqual([]);
  await sent(browserPage);
}

/** The event messages the renderer has sent to Swift so far, and forgets them. */
async function sent(browserPage: Page): Promise<Sent[]> {
  const messages = await browserPage.evaluate(() => (window as unknown as { sent: Sent[] }).sent.splice(0));
  return messages.filter((message) => message.t === "event");
}

/** The Text whose text starts with `start`. */
function text(browserPage: Page, start: string): Locator {
  return browserPage.locator(".spar-text").filter({ hasText: new RegExp(`^${start}`) });
}

/** Each line box an element's text sits in, as its top. */
function lineTops(locator: Locator): Promise<number[]> {
  return locator.evaluate((element) => {
    const range = document.createRange();
    range.selectNodeContents(element);
    const tops = [...range.getClientRects()].filter((rect) => rect.width > 0).map((rect) => Math.round(rect.top));
    return [...new Set(tops)].sort((a, b) => a - b);
  });
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(`text runs, ${scheme}`, () => {
    test.use({ colorScheme: scheme, viewport: { width: 480, height: 720 } });

    test("look as they should", async ({ page }) => {
      await open(page);
      await expect(page.locator("#root")).toHaveScreenshot(`text-runs-${scheme}.png`);
    });
  });
}

test.describe("text runs", () => {
  test.use({ colorScheme: "light", viewport: { width: 480, height: 720 } });

  test("are one span with a span for each run, styled from tokens", async ({ page }) => {
    await open(page);
    const note = text(page, "A note with a");
    await expect(note).toHaveCount(1);
    const style = (selector: string, property: string) =>
      note.locator(selector).evaluate((element, name) => getComputedStyle(element).getPropertyValue(name), property);
    expect(await style(".spar-run-bold", "font-weight")).toBe("700");
    expect(await style(".spar-run-italic", "font-style")).toBe("italic");
    expect(await style(".spar-run-mono", "font-family")).toContain("monospace");
    expect(await style(".spar-run-strike", "text-decoration-line")).toBe("line-through");
    const accent = await page.evaluate(() =>
      getComputedStyle(document.documentElement).getPropertyValue("--spar-color-text-accent").trim(),
    );
    const probe = await page.evaluate((color) => {
      const element = document.createElement("span");
      element.style.color = color;
      document.body.append(element);
      const value = getComputedStyle(element).color;
      element.remove();
      return value;
    }, accent);
    expect(await style(".spar-foreground-accent", "color")).toBe(probe);
    // A run is inline: the runs flow as one paragraph.
    expect(await note.locator(".spar-run").first().evaluate((element) => getComputedStyle(element).display)).toBe(
      "inline",
    );
  });

  test("take a font's weight, italics and family", async ({ page }) => {
    await open(page);
    const weight = (name: string) =>
      text(page, name).evaluate((element) => getComputedStyle(element).fontWeight);
    expect(await weight("Thin")).toBe("200");
    expect(await weight("Light")).toBe("300");
    expect(await weight("Medium")).toBe("500");
    expect(await weight("Heavy")).toBe("800");
    expect(await weight("Black")).toBe("900");
    expect(await text(page, "Italic").evaluate((element) => getComputedStyle(element).fontStyle)).toBe("italic");
    expect(await text(page, "Mono").evaluate((element) => getComputedStyle(element).fontFamily)).toContain("monospace");
    // A run of a title keeps the title's size; the title's color class is on its own run.
    const heading = text(page, "Heading");
    const size = await heading.evaluate((element) => getComputedStyle(element).fontSize);
    expect(await heading.locator(".spar-run").last().evaluate((element) => getComputedStyle(element).fontSize)).toBe(size);
  });

  test("wrap as one paragraph across runs", async ({ page }) => {
    await open(page);
    const wrapping = text(page, "Runs that wrap");
    const tops = await lineTops(wrapping);
    expect(tops.length).toBeGreaterThanOrEqual(3);
    // The bold run starts on the line the first run ends on, and itself wraps.
    const first = await lineTops(wrapping.locator(".spar-run").first());
    const bold = await lineTops(wrapping.locator(".spar-run-bold"));
    expect(bold[0]).toBe(first[first.length - 1]);
    expect(bold.length).toBeGreaterThanOrEqual(2);
    const box = await wrapping.boundingBox();
    expect(box?.width).toBeLessThanOrEqual(200);
  });

  test("are cut together by a line limit", async ({ page }) => {
    await open(page);
    const limited = text(page, "Two lines at most");
    const lineHeight = await limited.evaluate((element) => parseFloat(getComputedStyle(element).lineHeight));
    const box = await limited.boundingBox();
    expect(box?.height).toBeCloseTo(2 * lineHeight, 0);
    // The text runs on past what shows, and the last run is cut.
    expect(await limited.evaluate((element) => element.scrollHeight > element.clientHeight)).toBe(true);
    const last = await limited.locator(".spar-run").last().boundingBox();
    expect((last?.y ?? 0) + (last?.height ?? 0)).toBeGreaterThan((box?.y ?? 0) + (box?.height ?? 0));
  });

  test("are selected together", async ({ page }) => {
    await open(page);
    const note = text(page, "A note with a");
    const runs = note.locator(".spar-run");
    const start = await runs.first().boundingBox();
    const end = await runs.last().boundingBox();
    if (start === null || end === null) throw new Error("no runs");
    await page.mouse.move(start.x + 1, start.y + start.height / 2);
    await page.mouse.down();
    await page.mouse.move(end.x + end.width - 1, end.y + end.height / 2, { steps: 8 });
    await page.mouse.up();
    const selected = await page.evaluate(() => window.getSelection()?.toString() ?? "");
    expect(selected.replace(/\s+/g, " ")).toMatch(/^A note with a bold word, an italic one, some code, a struck word and a colored one/);
  });

  test("break a long word in a bold run", async ({ page }) => {
    await open(page);
    const long = text(page, "Long:");
    expect((await lineTops(long.locator(".spar-run-bold"))).length).toBeGreaterThanOrEqual(2);
    const box = await long.boundingBox();
    expect(box?.width).toBeLessThanOrEqual(160);
  });

  test("keep a word whole in a row or a grid cell, wrapping between runs instead", async ({ page }) => {
    await open(page);
    for (const start of ["Row:", "Grid:"]) {
      const squeezed = text(page, start);
      // The Text wraps, but its bold word stays on one line, as a one-run Text's longest word does.
      expect((await lineTops(squeezed)).length, start).toBeGreaterThanOrEqual(2);
      expect(await lineTops(squeezed.locator(".spar-run-bold")), start).toHaveLength(1);
      // The row or grid stays inside its 200 points.
      const bounds = await squeezed.evaluate((element) => {
        const container = element.closest(".spar-hstack, .spar-grid") as Element;
        const outer = container.parentElement as Element;
        return {
          right: container.getBoundingClientRect().right,
          limit: outer.getBoundingClientRect().left + 200,
        };
      });
      expect(bounds.right, start).toBeLessThanOrEqual(bounds.limit + 0.5);
    }
  });
});

test.describe("links in text", () => {
  test.use({ colorScheme: "light", viewport: { width: 480, height: 720 } });

  test("open natively under the platform's action", async ({ page }) => {
    await open(page);
    const guide = page.locator("a.spar-run-link", { hasText: "guide" });
    await expect(guide).toHaveAttribute("href", "https://docs.example/guide");
    await expect(guide).toHaveAttribute("target", "_blank");
    await expect(page.locator("a.spar-run-link", { hasText: "help" })).toHaveAttribute(
      "href",
      "mailto:help@docs.example",
    );
    const popup = page.context().waitForEvent("page");
    await guide.click();
    const opened = await popup;
    await opened.waitForLoadState();
    expect(opened.url()).toBe("https://docs.example/guide");
    await opened.close();
    // Nothing goes to Swift: the browser opened it.
    expect(await sent(page)).toEqual([]);
    // It's focusable, and Enter opens it too.
    await guide.focus();
    await expect(guide).toBeFocused();
    const second = page.context().waitForEvent("page");
    await page.keyboard.press("Enter");
    await (await second).close();
  });

  test("go to the app's action, never the browser, when the app sets one", async ({ page }) => {
    await open(page);
    const note = page.locator("a.spar-run-link", { hasText: "the note" });
    await expect(note).toHaveAttribute("data-spar-link", "");
    await expect(note).toHaveAttribute("href", "app://note/7");
    await expect(note).not.toHaveAttribute("target", /.*/);
    let popups = 0;
    page.context().on("page", () => popups++);
    const url = page.url();
    // Whether the browser was kept from following each click, as the page sees it last.
    await page.evaluate(() => {
      const kept: boolean[] = [];
      (window as unknown as { kept: boolean[] }).kept = kept;
      for (const type of ["click", "auxclick"]) {
        document.addEventListener(type, (event) => kept.push(event.defaultPrevented));
      }
    });
    await note.click();
    expect((await sent(page)).map((message) => message.kind)).toEqual(["click"]);
    await note.click({ button: "middle" });
    await note.focus();
    await page.keyboard.press("Enter");
    expect((await sent(page)).map((message) => message.kind)).toEqual(["click"]);
    expect(page.url()).toBe(url);
    expect(popups).toBe(0);
    const kept = await page.evaluate(() => (window as unknown as { kept: boolean[] }).kept);
    expect(kept.length).toBeGreaterThanOrEqual(3);
    expect(kept.every(Boolean)).toBe(true);
    // A link that opens natively is left to the browser.
    await page.evaluate(() => (window as unknown as { kept: boolean[] }).kept.splice(0));
    await page.locator("a.spar-run-link", { hasText: "guide" }).dispatchEvent("click");
    expect(await page.evaluate(() => (window as unknown as { kept: boolean[] }).kept)).toEqual([false]);
  });

  test("of a scheme the page refuses are links by their role", async ({ page }) => {
    await open(page);
    const run = page.locator("a.spar-run-link", { hasText: "run it" });
    await expect(run).not.toHaveAttribute("href", /.*/);
    await expect(run).toHaveAttribute("role", "link");
    await run.focus();
    await expect(run).toBeFocused();
    await page.keyboard.press("Enter");
    expect((await sent(page)).map((message) => message.kind)).toEqual(["click"]);
    await run.click();
    expect((await sent(page)).map((message) => message.kind)).toEqual(["click"]);
  });

  test("show a focus ring", async ({ page }) => {
    await open(page);
    await page.keyboard.press("Tab");
    const focused = page.locator(":focus");
    await expect(focused).toHaveClass(/spar-run-link/);
    expect(await focused.evaluate((element) => getComputedStyle(element).outlineStyle)).not.toBe("none");
  });
});
