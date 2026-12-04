import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";

/**
 * Opening a URL in real engines, from frames as Swift sends them: a call on the root opens a new
 * tab while the user's click is fresh, and the page answers with a `sparopen` event; without a
 * click, or for a file or any other scheme, it opens nothing and answers not opened.
 *
 * The page plays Swift's side of a click as Wasm does: the click's event message is answered, in
 * the same task, with the frame Swift would send, so the call runs while the activation is live.
 */

const dist = new URL("../dist/", import.meta.url);

/** What the page needs to play Swift: the frames, as byte lists. */
interface Script {
  /** The first frame: the page's buttons and its listener for the answers. */
  ui: number[];
  /** The frame to apply at once for a click's handler. */
  replies: Record<number, number[]>;
  /**
   * A frame to apply by itself, as a timer or a server's message would, once the page has no
   * activation. Absent for a page the test clicks and counts the answers of: on a slow machine the
   * activation lapses mid-test, and the call would add an answer the test doesn't expect.
   */
  later?: number[];
}

/**
 * The page applies every frame itself, from the script in its own source: Playwright's own
 * evaluations carry a user gesture, so nothing may be applied from one if a test is to see a call
 * with no activation.
 */
const page = (script: Script) => `<!doctype html>
<html><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css">
<style>body { margin: 0; background-color: var(--spar-color-bg); color: var(--spar-color-text); font-family: var(--spar-font-family); }</style>
</head>
<body>
  <div id="root"></div>
  <script type="module">
    import { Renderer } from "/spar-renderer.js";
    const script = ${JSON.stringify(script)};
    window.sent = [];
    window.app = new Renderer({
      root: document.getElementById("root"),
      send: (message) => {
        const parsed = JSON.parse(message);
        window.sent.push(parsed);
        const reply = parsed.t === "event" && parsed.kind === "click" ? script.replies[parsed.h] : undefined;
        if (reply !== undefined) {
          window.app.receive(new Uint8Array(reply));
        }
      },
    });
    window.app.start();
    window.app.receive(new Uint8Array(script.ui));
    // The call comes once the page's user activation has run out: a navigation the browser makes
    // itself, as loading this page, starts with one, which lasts a few seconds.
    const waiting = script.later === undefined ? undefined : setInterval(() => {
      if (!navigator.userActivation.isActive) {
        clearInterval(waiting);
        window.app.receive(new Uint8Array(script.later));
        document.body.dataset.later = "applied";
      }
    }, 100);
  </script>
</body></html>`;

const CLICK = { help: 5, file: 6, custom: 7 };
const ANSWER = 9;

/** A button per address, and the frames Swift would answer each click with. */
function script(): Script {
  const b = new FrameBuilder();
  const button = (node: number, title: string, handler: number) =>
    b.create(node, "button").text(node + 100, title).insert(node, node + 100).listen(node, "click", handler).insert(1, node);
  button(2, "Open help", CLICK.help);
  button(3, "Open file", CLICK.file);
  button(4, "Open custom", CLICK.custom);
  b.listen(1, "sparopen", ANSWER);
  // Every string is defined by the first frame, which is the only one every page applies.
  for (const text of ["openURL", "https://docs.example/help", "file:///etc/hosts", "slack://open", "https://docs.example/later"]) {
    b.sid(text);
  }
  const ui = [...b.frame()];
  const call = (id: number, url: string) =>
    [...b.push({ op: "call", node: 1, method: b.sid("openURL"), args: [{ type: "int", value: id }, b.str(url)] }).frame()];
  return {
    ui,
    replies: {
      [CLICK.help]: call(1, "https://docs.example/help"),
      [CLICK.file]: call(2, "file:///etc/hosts"),
      [CLICK.custom]: call(3, "slack://open"),
    },
    later: call(4, "https://docs.example/later"),
  };
}

async function open(browserPage: Page, withClicks = true): Promise<void> {
  const frames = script();
  if (withClicks) {
    delete frames.later;
  }
  const html = page(frames);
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
  if (withClicks) {
    await expect(browserPage.getByRole("button", { name: "Open help" })).toBeVisible();
  }
}

/** The answers the page has told Swift, oldest first. */
async function answers(browserPage: Page): Promise<{ id: number; opened: boolean }[]> {
  const messages = await browserPage.evaluate(() => (window as unknown as { sent: Record<string, unknown>[] }).sent);
  return messages
    .filter((message) => message["kind"] === "sparopen")
    .map((message) => JSON.parse(message["value"] as string) as { id: number; opened: boolean });
}

test("a click that makes Swift open an address opens a new tab, and the page answers opened", async ({ page }) => {
  await open(page);
  const popup = page.waitForEvent("popup");
  await page.getByRole("button", { name: "Open help" }).click();
  const tab = await popup;
  await tab.waitForLoadState();
  expect(tab.url()).toBe("https://docs.example/help");
  // A tab opened for Swift has no way back to the app's page.
  expect(await tab.evaluate(() => window.opener)).toBeNull();
  await expect.poll(() => answers(page)).toEqual([{ id: 1, opened: true }]);
  expect(page.url()).toBe("http://spar.test/");
});

test("a file address or another scheme opens nothing even from a click, and the page answers not opened", async ({ page }) => {
  await open(page);
  await page.getByRole("button", { name: "Open file" }).click();
  await page.getByRole("button", { name: "Open custom" }).click();
  await expect.poll(() => answers(page)).toEqual([
    { id: 2, opened: false },
    { id: 3, opened: false },
  ]);
  expect(page.context().pages()).toHaveLength(1);
});

test("a call that doesn't follow a click opens nothing and answers not opened, so no blocker shows", async ({ page }) => {
  // Nothing here clicks the page, which would give it an activation: its own timer applies the
  // call, once the activation its loading gave it has run out.
  await open(page, false);
  await page.waitForFunction(() => document.body.dataset["later"] === "applied", undefined, { timeout: 30_000 });
  expect(await answers(page)).toEqual([{ id: 4, opened: false }]);
  expect(page.context().pages()).toHaveLength(1);
});

test("a page the test clicks makes no call of its own once its activation has lapsed", async ({ page }) => {
  await open(page);
  await page.getByRole("button", { name: "Open file" }).click();
  await expect.poll(() => answers(page)).toEqual([{ id: 2, opened: false }]);
  // The click's activation runs out after a few seconds; nothing may be applied then.
  await page.waitForFunction(() => !navigator.userActivation.isActive, undefined, { timeout: 30_000 });
  await page.waitForTimeout(500);
  expect(await answers(page)).toEqual([{ id: 2, opened: false }]);
});
