import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";

/**
 * A `Link` in real engines, from the frames Swift sends for it: an anchor with `target="_blank"`
 * and `rel="noopener noreferrer"`, which the browser itself opens in a new tab. No call, event or
 * user-activation check of the page's is involved, so a click opens the tab however late Swift
 * would have answered, and nothing here depends on how long ago the page was activated.
 */

const dist = new URL("../dist/", import.meta.url);
const ADDRESS = "https://docs.example/help";

/** The first frame: a link, one with no address (as Swift sends a disabled one), and a button. */
function ui(): number[] {
  const b = new FrameBuilder();
  b.create(2, "a").text(102, "Help link").insert(2, 102);
  b.prop(2, "href", b.str(ADDRESS)).prop(2, "target", b.str("_blank")).prop(2, "rel", b.str("noopener noreferrer"));
  b.push({ op: "setClass", node: 2, classes: b.sid("spar-link") });
  b.insert(1, 2);
  b.create(3, "a").text(103, "Inert link").insert(3, 103);
  b.prop(3, "aria-disabled", b.str("true"));
  b.push({ op: "setClass", node: 3, classes: b.sid("spar-link") });
  b.insert(1, 3);
  return [...b.frame()];
}

async function open(browserPage: Page): Promise<void> {
  const frame = ui();
  const html = `<!doctype html>
<html><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css">
<style>body { margin: 24px; background-color: var(--spar-color-bg); color: var(--spar-color-text); font-family: var(--spar-font-family); }</style>
</head>
<body>
  <div id="root"></div>
  <script type="module">
    import { Renderer } from "/spar-renderer.js";
    window.sent = [];
    window.app = new Renderer({ root: document.getElementById("root"), send: (message) => window.sent.push(JSON.parse(message)) });
    window.app.start();
    window.app.receive(new Uint8Array(${JSON.stringify(frame)}));
  </script>
</body></html>`;
  await browserPage.route("http://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    const file = { "/spar-renderer.js": "spar-renderer.js", "/spar.css": "spar.css", "/InterVariable.woff2": "InterVariable.woff2" }[path];
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: html });
    } else if (file !== undefined && existsSync(fileURLToPath(new URL(file, dist)))) {
      const type = file.endsWith(".css") ? "text/css" : file.endsWith(".woff2") ? "font/woff2" : "text/javascript";
      await route.fulfill({ contentType: type, body: readFileSync(new URL(file, dist)) });
    } else {
      await route.fulfill({ status: 404 });
    }
  });
  // Where a new tab goes: nothing leaves the machine.
  await browserPage.context().route("https://docs.example/**", (route) => route.fulfill({ contentType: "text/html", body: "<title>Docs</title>docs" }));
  await browserPage.goto("http://spar.test/");
  await expect(browserPage.getByRole("link", { name: "Help link" })).toBeVisible();
}

/** The messages the page has sent to Swift. */
async function sent(browserPage: Page): Promise<unknown[]> {
  return browserPage.evaluate(() => (window as unknown as { sent: unknown[] }).sent);
}

test("a click opens the address in a new tab that has no way back, and the page stays", async ({ page }) => {
  await open(page);
  const popup = page.waitForEvent("popup");
  await page.getByRole("link", { name: "Help link" }).click();
  const tab = await popup;
  await tab.waitForLoadState();
  expect(tab.url()).toBe(ADDRESS);
  expect(await tab.evaluate(() => window.opener)).toBeNull();
  expect(page.url()).toBe("http://spar.test/");
  // The page needs nothing from Swift to open the tab: no call came, and no answer went.
  expect(await sent(page)).toEqual(expect.not.arrayContaining([expect.objectContaining({ kind: "sparopen" })]));
});

test("Enter on the focused link and a middle click open new tabs too", async ({ page }) => {
  await open(page);
  const link = page.getByRole("link", { name: "Help link" });
  await link.focus();
  const viaKey = page.waitForEvent("popup");
  await page.keyboard.press("Enter");
  expect((await viaKey).url()).toBe(ADDRESS);

  // A middle click opens a background tab, which the browser doesn't tie to the page.
  const viaMiddle = page.context().waitForEvent("page");
  await link.click({ button: "middle" });
  const background = await viaMiddle;
  await background.waitForLoadState();
  expect(background.url()).toBe(ADDRESS);
  expect(page.url()).toBe("http://spar.test/");
});

test("a link with no address does nothing and isn't in the tab order", async ({ page }) => {
  await open(page);
  const inert = page.getByText("Inert link");
  await inert.click();
  expect(page.context().pages()).toHaveLength(1);
  expect(page.url()).toBe("http://spar.test/");
  expect(
    await inert.evaluate((element) => {
      (element as HTMLElement).focus();
      return document.activeElement === element;
    }),
  ).toBe(false);
});

test("a link reads the accent text color, is underlined, and shows the focus ring from the tokens", async ({ page }) => {
  await open(page);
  const link = page.getByRole("link", { name: "Help link" });
  const read = (name: string) => page.evaluate((property) => {
    const probe = document.createElement("span");
    probe.style.color = `var(${property})`;
    document.body.append(probe);
    const color = getComputedStyle(probe).color;
    probe.remove();
    return color;
  }, name);
  const style = () => link.evaluate((element) => {
    const computed = getComputedStyle(element);
    return { color: computed.color, decoration: computed.textDecorationLine, outlineStyle: computed.outlineStyle, outlineColor: computed.outlineColor };
  });
  const resting = await style();
  expect(resting.color).toBe(await read("--spar-color-text-accent"));
  expect(resting.decoration).toBe("underline");
  expect(resting.outlineStyle).toBe("none");

  // Keyboard focus shows the one ring every control has.
  await link.focus();
  await expect(link).toBeFocused();
  const focused = await style();
  expect(focused.outlineStyle).toBe("solid");
  expect(focused.outlineColor).toBe(await read("--spar-color-focus-ring"));

  // A link with no address is secondary text with no underline.
  const inert = await page.getByText("Inert link").evaluate((element) => {
    const computed = getComputedStyle(element);
    return { color: computed.color, decoration: computed.textDecorationLine };
  });
  expect(inert.color).toBe(await read("--spar-color-text-secondary"));
  expect(inert.decoration).toBe("none");
});

test("under a fine pointer, hovering a link takes the text color and keeps the underline", async ({ page }) => {
  await open(page);
  const link = page.getByRole("link", { name: "Help link" });
  const fine = await page.evaluate(() => matchMedia("(hover: hover) and (pointer: fine)").matches);
  test.skip(!fine, "this engine has no fine hovering pointer");
  await link.hover();
  // The color change runs over a short transition; wait for it to settle.
  await expect
    .poll(() => link.evaluate((element) => getComputedStyle(element).color))
    .toBe(await page.evaluate(() => getComputedStyle(document.body).color));
  expect(await link.evaluate((element) => getComputedStyle(element).textDecorationLine)).toBe("underline");
});
