import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";
import { emulatePlatform } from "./harness.ts";

/**
 * Extension instance sessions in a real browser: an app's renderer and an instance's renderer,
 * inside a slot the app made, share one page without reaching each other.
 */

const dist = new URL("../dist/", import.meta.url);

const page = `<!doctype html>
<html><head><meta charset="utf-8"></head>
<body>
  <div id="root"></div>
  <script type="module">
    import { Renderer } from "/spar-renderer.js";
    window.sent = { app: [], instance: [] };
    window.emitted = [];
    window.app = new Renderer({
      root: document.getElementById("root"),
      send: (message) => window.sent.app.push(JSON.parse(message)),
    });
    window.app.start();
    window.startInstance = () => {
      const container = document.createElement("div");
      container.id = "instance";
      document.querySelector("[data-spar-extension]").append(container);
      window.instance = new Renderer({
        root: container,
        send: (message) => window.sent.instance.push(JSON.parse(message)),
        instance: { id: "x1", element: "reports/summary", emit: (json) => window.emitted.push(json) },
      });
      window.instance.start();
    };
  </script>
</body></html>`;

async function open(browserPage: Page): Promise<void> {
  await browserPage.route("http://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
    } else if (path === "/spar-renderer.js" && existsSync(fileURLToPath(new URL("spar-renderer.js", dist)))) {
      await route.fulfill({ contentType: "text/javascript", body: readFileSync(new URL("spar-renderer.js", dist)) });
    } else {
      await route.fulfill({ status: 404 });
    }
  });
  await browserPage.goto("http://spar.test/");
  await browserPage.waitForFunction(() => "app" in window);
}

type Which = "app" | "instance";

function apply(browserPage: Page, which: Which, frame: Uint8Array): Promise<unknown[]> {
  return browserPage.evaluate(
    ([name, bytes]) =>
      (window as unknown as Record<string, { receive(frame: Uint8Array): unknown[] }>)[name as string]?.receive(
        new Uint8Array(bytes as number[]),
      ) ?? ["no renderer"],
    [which, [...frame]] as const,
  );
}

function sent(browserPage: Page, which: Which): Promise<{ t: string; h?: number; kind?: string }[]> {
  return browserPage.evaluate((name) => (window as unknown as { sent: Record<string, never[]> }).sent[name] ?? [], which);
}

/** The app with a button and a slot, and an instance in the slot with a button of its own. */
async function withInstance(browserPage: Page): Promise<{ app: FrameBuilder; instance: FrameBuilder }> {
  await open(browserPage);
  const app = new FrameBuilder();
  const appFrame = app
    .create(2, "button").text(3, "App").insert(2, 3).listen(2, "click", 10).insert(1, 2)
    .create(4, "div").prop(4, "data-spar-extension", app.str("reports/summary")).insert(1, 4)
    .prop(1, "data-spar-shortcuts", app.str("meta+k")).listen(1, "keydown", 11)
    .frame();
  expect(await apply(browserPage, "app", appFrame)).toEqual([]);
  await browserPage.evaluate(() => (window as unknown as { startInstance(): void }).startInstance());
  const instance = new FrameBuilder();
  const instanceFrame = instance
    .create(2, "button").text(3, "Inside").insert(2, 3).listen(2, "click", 20).insert(1, 2)
    .prop(1, "data-spar-shortcuts", instance.str("meta+s")).listen(1, "keydown", 21)
    .push({ op: "setStyle", node: 1, key: instance.sid("--accent"), value: instance.str("red") })
    .frame();
  expect(await apply(browserPage, "instance", instanceFrame)).toEqual([]);
  return { app, instance };
}


// Shortcuts are tested as on a Mac, whatever the runner: a page's platform decides whether a
// shortcut's .command is ⌘ or Ctrl.
test.beforeEach(async ({ page }) => {
  await emulatePlatform(page, "MacIntel");
});

test("an app and an instance render side by side, each into its own root", async ({ page: browserPage }) => {
  await withInstance(browserPage);
  await expect(browserPage.locator("#root > button")).toHaveText("App");
  await expect(browserPage.locator("[data-spar-extension] > #instance.spar-root > button")).toHaveText("Inside");
  expect((await sent(browserPage, "app")).map((message) => message.t)).toEqual(["hello"]);
  expect(await sent(browserPage, "instance")).toEqual([
    { t: "hello", protocol: [2, 8], plugins: [], platform: "apple", timeZone: expect.any(String), instance: "x1", element: "reports/summary" },
  ]);
});

test("events and keys reach only the session that listens, and the instance's events reach the app", async ({
  page: browserPage,
}) => {
  const { instance } = await withInstance(browserPage);
  await browserPage.locator("#instance button").click();
  await browserPage.locator("#root > button").click();
  expect((await sent(browserPage, "instance")).filter((message) => message.t === "event").map((message) => message.h)).toEqual([20]);
  expect((await sent(browserPage, "app")).filter((message) => message.t === "event").map((message) => message.h)).toEqual([10]);

  // The instance's shortcut works only with the focus inside it; the app's works everywhere.
  await browserPage.locator("#instance button").focus();
  await browserPage.keyboard.press("Meta+s");
  await browserPage.keyboard.press("Meta+k");
  await browserPage.locator("#root > button").focus();
  await browserPage.keyboard.press("Meta+s");
  const keys = async (which: Which) =>
    (await sent(browserPage, which)).filter((message) => message.kind === "keydown").map((message) => message.h);
  expect(await keys("instance")).toEqual([21]);
  expect(await keys("app")).toEqual([11]);

  const emit = instance.push({ op: "call", node: 1, method: instance.sid("emitEvent"), args: [instance.str('{"open":{"_0":3}}')] });
  expect(await apply(browserPage, "instance", emit.frame())).toEqual([]);
  expect(await browserPage.evaluate(() => (window as unknown as { emitted: string[] }).emitted)).toEqual(['{"open":{"_0":3}}']);
});

test("ending an instance removes what it rendered and stops its listeners", async ({ page: browserPage }) => {
  await withInstance(browserPage);
  await browserPage.evaluate(() => (window as unknown as { instance: { end(): void } }).instance.end());
  expect(await browserPage.locator("#instance").evaluate((element) => element.outerHTML)).toBe('<div id="instance"></div>');
  expect((await sent(browserPage, "instance")).at(-1)).toEqual({ t: "end" });
  await browserPage.locator("#instance").focus().catch(() => {});
  await browserPage.locator("#instance").dispatchEvent("keydown", { key: "s", metaKey: true });
  expect((await sent(browserPage, "instance")).filter((message) => message.kind === "keydown")).toEqual([]);
  // The app carries on.
  await browserPage.locator("#root > button").click();
  expect((await sent(browserPage, "app")).filter((message) => message.t === "event").map((message) => message.h)).toEqual([10]);
});
