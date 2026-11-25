import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { build } from "esbuild";
import { FrameBuilder } from "../test/encode.ts";

/**
 * Plugin modules in a real browser: a test plugin's renderer, `test-plugins/test.ts`, loads
 * the first time its element appears, and only then.
 */

const dist = new URL("../dist/", import.meta.url);

const page = `<!doctype html>
<html><head><meta charset="utf-8"></head>
<body>
  <div id="root"></div>
  <script type="module">
    import { Renderer } from "/spar-renderer.js";
    window.sent = [];
    window.renderer = new Renderer({
      root: document.getElementById("root"),
      send: (message) => window.sent.push(JSON.parse(message)),
      plugins: { test: "/plugins/test.js", missing: "/plugins/missing.js" },
    });
    window.renderer.start();
  </script>
</body></html>`;

async function testPlugin(): Promise<string> {
  const result = await build({
    entryPoints: [fileURLToPath(new URL("../test-plugins/test.ts", import.meta.url))],
    bundle: true,
    write: false,
    format: "esm",
    target: "es2022",
  });
  return result.outputFiles[0]?.text ?? "";
}

/** Opens the page and returns the paths the page has requested so far, kept up to date. */
async function open(browserPage: Page): Promise<string[]> {
  const module = await testPlugin();
  const requested: string[] = [];
  await browserPage.route("http://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    requested.push(path);
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
    } else if (path === "/plugins/test.js") {
      await route.fulfill({ contentType: "text/javascript", body: module });
    } else if (path === "/spar-renderer.js" && existsSync(fileURLToPath(new URL("spar-renderer.js", dist)))) {
      await route.fulfill({ contentType: "text/javascript", body: readFileSync(new URL("spar-renderer.js", dist)) });
    } else {
      await route.fulfill({ status: 404 });
    }
  });
  await browserPage.goto("http://spar.test/");
  await browserPage.waitForFunction(() => "renderer" in window);
  return requested;
}

function apply(browserPage: Page, frame: Uint8Array): Promise<unknown[]> {
  return browserPage.evaluate(
    (bytes) => (window as unknown as { renderer: { receive(frame: Uint8Array): unknown[] } }).renderer.receive(new Uint8Array(bytes)),
    [...frame],
  );
}

test("a plugin's renderer loads once, the first time its element appears, and its patches and calls take", async ({
  page: browserPage,
}) => {
  const requested = await open(browserPage);
  const builder = new FrameBuilder();
  expect(await apply(browserPage, builder.create(2, "div").insert(1, 2).frame())).toEqual([]);
  await browserPage.waitForTimeout(100);
  expect(requested.filter((path) => path.startsWith("/plugins/"))).toEqual([]);
  expect(await browserPage.evaluate(() => (window as { __testLoads?: number }).__testLoads)).toBeUndefined();

  // Patches and a call before the renderer has loaded: a property, an attribute, a call.
  expect(
    await apply(
      browserPage,
      builder.create(3, "test/badge").prop(3, "label", builder.str("new")).prop(3, ".count", { type: "int", value: 5 })
        .insert(2, 3)
        .push({ op: "call", node: 3, method: builder.sid("flash"), args: [{ type: "int", value: 1 }] })
        .push({ op: "call", node: 3, method: builder.sid("flash"), args: [{ type: "int", value: 2 }] })
        .frame(),
    ),
  ).toEqual([]);
  await expect(browserPage.locator("spar-test-badge")).toHaveText("badge new 5");
  expect(await browserPage.evaluate(() => (window as { __flashes?: number[] }).__flashes)).toEqual([1, 2]);

  // A second badge, after the load, uses the same module.
  await apply(browserPage, builder.create(4, "test/badge").prop(4, "label", builder.str("two")).insert(2, 4).frame());
  await expect(browserPage.locator("spar-test-badge").nth(1)).toHaveText("badge two 0");
  expect(requested.filter((path) => path.startsWith("/plugins/"))).toEqual(["/plugins/test.js"]);
  expect(await browserPage.evaluate(() => (window as { __testLoads?: number }).__testLoads)).toBe(1);
  expect(await browserPage.evaluate(() => (window as unknown as { sent: { t: string }[] }).sent.filter((m) => m.t === "error"))).toEqual([]);
});

test("a plugin whose renderer doesn't load is reported once", async ({ page: browserPage }) => {
  await open(browserPage);
  const builder = new FrameBuilder();
  await apply(browserPage, builder.create(2, "missing/thing").insert(1, 2).create(3, "missing/thing").insert(1, 3).frame());
  await browserPage.waitForFunction(() => (window as unknown as { sent: { t: string }[] }).sent.some((m) => m.t === "error"));
  await browserPage.waitForTimeout(100);
  const errors = await browserPage.evaluate(() =>
    (window as unknown as { sent: { t: string; code: string; offset: number }[] }).sent.filter((m) => m.t === "error"),
  );
  expect(errors.map((error) => [error.code, error.offset])).toEqual([["pluginLoadFailed", 0]]);
});
