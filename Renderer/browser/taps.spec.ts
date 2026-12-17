import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { fixture } from "./harness.ts";

/**
 * Taps in real engines, from `Tests/VisualFixtures/taps.bin`: a card tapped as a whole, whose own
 * menu, button, toggle and link keep their clicks, a view inside that is dragged, and one with a
 * double tap of its own.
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
  value?: string;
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
  await browserPage.goto("http://spar.test/");
  await browserPage.waitForFunction(() => "app" in window);
  const errors = await browserPage.evaluate(
    (frame) => (window as unknown as { app: { receive(frame: Uint8Array): unknown[] } }).app.receive(new Uint8Array(frame)),
    [...fixture("VisualFixtures/taps.bin")],
  );
  expect(errors).toEqual([]);
  // Which element each tap went to, by the counts it listens for.
  await browserPage.evaluate(() => {
    const taps: string[] = [];
    (window as unknown as { taps: string[] }).taps = taps;
    document.addEventListener(
      "spar-tap",
      (event) => taps.push(`${(event.target as Element).getAttribute("data-spar-tap")}:${(event as CustomEvent).detail}`),
      true,
    );
  });
  await sent(browserPage);
}

/** The event messages the renderer has sent to Swift so far, and forgets them. */
async function sent(browserPage: Page): Promise<Sent[]> {
  const messages = await browserPage.evaluate(() => (window as unknown as { sent: Sent[] }).sent.splice(0));
  return messages.filter((message) => message.t === "event");
}

/** The taps dispatched so far, as `<the element's counts>:<the count>`, and forgets them. */
function taps(browserPage: Page): Promise<string[]> {
  return browserPage.evaluate(() => (window as unknown as { taps: string[] }).taps.splice(0));
}

test.beforeEach(async ({ page }) => open(page));

test("a click on the card's text taps the card, once, and tells Swift the count", async ({ page }) => {
  await page.getByText("A note with a bold idea").click();
  expect(await taps(page)).toEqual(["1:1"]);
  expect((await sent(page)).map(({ kind, value }) => ({ kind, value }))).toEqual([{ kind: "spar-tap", value: "1" }]);
});

test("a click on the card's padding taps it too", async ({ page }) => {
  const card = page.locator("[data-spar-tap='1']");
  const box = await card.boundingBox();
  expect(box).not.toBeNull();
  await page.mouse.click((box?.x ?? 0) + 4, (box?.y ?? 0) + 4);
  expect(await taps(page)).toEqual(["1:1"]);
});

test("the card's own button runs its action and doesn't tap the card", async ({ page }) => {
  await page.getByRole("button", { name: "Pin" }).click();
  expect(await taps(page)).toEqual([]);
  expect((await sent(page)).map(({ kind }) => kind)).toEqual(["click"]);
});

test("the card's own menu opens, runs its command, and doesn't tap the card", async ({ page }) => {
  await page.getByRole("button", { name: "More" }).click();
  const copy = page.getByRole("menuitem", { name: "Copy" });
  await expect(copy).toBeVisible();
  // A click on the open menu's own padding doesn't tap the card either.
  const menu = page.getByRole("menu");
  const box = await menu.boundingBox();
  await page.mouse.click((box?.x ?? 0) + 2, (box?.y ?? 0) + 2);
  await expect(copy).toBeVisible();
  await copy.click();
  expect(await taps(page)).toEqual([]);
  expect((await sent(page)).map(({ kind }) => kind)).toEqual(["click"]);
});

test("the card's own toggle and link keep their clicks", async ({ page }) => {
  await page.getByRole("switch", { name: "Starred" }).click();
  expect(await taps(page)).toEqual([]);
  const link = page.getByRole("link", { name: "Docs" });
  // A click on the link would open a tab; its click is heard and stopped from the page.
  await link.evaluate((element) => element.addEventListener("click", (event) => event.preventDefault()));
  await link.click();
  expect(await taps(page)).toEqual([]);
});

test("a double click taps the card once, then the view inside that listens for two", async ({ page }) => {
  await page.getByText("Double", { exact: true }).dblclick();
  // The first click of the two lets the inner view's tap through to the card; the second is the
  // inner view's own.
  expect(await taps(page)).toEqual(["1:1", "2:2"]);
});

test("a double click on the card taps it only once: it listens for single taps", async ({ page }) => {
  await page.getByText("A note with a bold idea").dblclick();
  expect(await taps(page)).toEqual(["1:1"]);
});

test("dragging a view inside the card doesn't tap it", async ({ page }) => {
  const source = page.getByText("Drag me", { exact: true });
  const box = await source.boundingBox();
  expect(box).not.toBeNull();
  const x = (box?.x ?? 0) + (box?.width ?? 0) / 2;
  const y = (box?.y ?? 0) + (box?.height ?? 0) / 2;
  await page.mouse.move(x, y);
  await page.mouse.down();
  await page.mouse.move(x + 30, y + 30, { steps: 6 });
  await page.mouse.move(x + 40, y + 10, { steps: 4 });
  await page.mouse.up();
  expect((await sent(page)).map(({ kind }) => kind)).toContain("spar-dragstart");
  expect(await taps(page)).toEqual([]);
  // A plain click on it afterwards is a tap again.
  await page.waitForTimeout(600);
  await source.click();
  expect(await taps(page)).toEqual(["1:1"]);
});

test("a secondary click doesn't tap", async ({ page }) => {
  await page.getByText("A note with a bold idea").click({ button: "right" });
  expect(await taps(page)).toEqual([]);
});

test("the keyboard can't reach a tap, and the card's cursor is unchanged", async ({ page }) => {
  const card = page.locator("[data-spar-tap='1']");
  expect(await card.getAttribute("tabindex")).toBeNull();
  expect(await card.evaluate((element) => getComputedStyle(element).cursor)).toBe("auto");
});
