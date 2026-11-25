import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { build } from "esbuild";
import { FrameBuilder } from "../test/encode.ts";

/**
 * Extensions in a real browser: the Stamps example extension, a Wasm module with its own Spar
 * runtime, rendering into slots an app's frames make. Atlas's build puts it in
 * `.build/examples/Atlas/web/extensions/`, with its index.
 */

const dist = new URL("../dist/", import.meta.url);
const atlas = new URL("../../.build/examples/Atlas/", import.meta.url);

const page = `<!doctype html>
<html><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css"></head>
<body>
  <div id="root"></div>
  <script type="module">
    import { ExtensionLoader, Renderer, Switchboard } from "/spar-renderer.js";
    import { init } from "/loader.js";
    window.sent = [];
    const index = new URLSearchParams(location.search).get("index") ?? "/extensions.json";
    const loader = new ExtensionLoader({ index, instantiate: (module) => init({ module }) }, document);
    window.app = new Renderer({
      root: document.getElementById("root"),
      send: (message) => window.sent.push(JSON.parse(message)),
      slots: new Switchboard(loader),
    });
    window.app.start();
  </script>
</body></html>`;

/** The page's Spar loader: PackageToJS's, bundled with its WASI shim. */
async function loader(): Promise<string> {
  const result = await build({
    entryPoints: [fileURLToPath(new URL("package/index.js", atlas))],
    bundle: true,
    write: false,
    format: "esm",
    target: "es2022",
    nodePaths: [fileURLToPath(new URL("../node_modules", import.meta.url))],
  });
  return result.outputFiles[0]?.text ?? "";
}

/** Console errors and uncaught exceptions, by page. */
const problems = new WeakMap<Page, string[]>();

test.afterEach(({ page: browserPage }) => {
  expect(problems.get(browserPage) ?? []).toEqual([]);
});

/** Opens the page and returns the paths it has requested so far, kept up to date. */
async function open(browserPage: Page, query = ""): Promise<string[]> {
  if (!existsSync(fileURLToPath(new URL("web/extensions.json", atlas)))) {
    throw new Error("Atlas and its extensions aren't built; run: npm run example -- Atlas");
  }
  const seen: string[] = [];
  problems.set(browserPage, seen);
  browserPage.on("pageerror", (error) => seen.push(error.message));
  browserPage.on("console", (message) => {
    if (message.type() === "error" || message.type() === "warning") {
      seen.push(`${message.type()}: ${message.text()}`);
    }
  });
  const script = await loader();
  const index = JSON.parse(readFileSync(new URL("web/extensions.json", atlas), "utf8")) as Record<string, { module: string; sha256: string }>;
  const requested: string[] = [];
  await browserPage.route("https://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    requested.push(path);
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
    } else if (path === "/loader.js") {
      await route.fulfill({ contentType: "text/javascript", body: script });
    } else if (path === "/spar-renderer.js") {
      await route.fulfill({ contentType: "text/javascript", body: readFileSync(new URL("spar-renderer.js", dist)) });
    } else if (path === "/spar.css" || path === "/InterVariable.woff2") {
      await route.fulfill({ path: fileURLToPath(new URL(`web${path}`, atlas)) });
    } else if (path === "/extensions.json") {
      await route.fulfill({ contentType: "application/json", body: JSON.stringify(index) });
    } else if (path === "/tampered.json") {
      const tampered = { stamps: { ...index["stamps"], sha256: "0".repeat(64) } };
      await route.fulfill({ contentType: "application/json", body: JSON.stringify(tampered) });
    } else if (path.startsWith("/extensions/")) {
      await route.fulfill({ contentType: "application/wasm", path: fileURLToPath(new URL(`web${path}`, atlas)) });
    } else {
      await route.fulfill({ status: 404 });
    }
  });
  await browserPage.goto(`https://spar.test/${query}`);
  await browserPage.waitForFunction(() => "app" in window);
  return requested;
}

function apply(browserPage: Page, frame: Uint8Array): Promise<unknown[]> {
  return browserPage.evaluate(
    (bytes) => (window as unknown as { app: { receive(frame: Uint8Array): unknown[] } }).app.receive(new Uint8Array(bytes)),
    [...frame],
  );
}

/** The `value`s of the event messages for a handler. */
function values(browserPage: Page, handler: number): Promise<string[]> {
  return browserPage.evaluate(
    (h) =>
      (window as unknown as { sent: { t: string; h: number; value: string }[] }).sent
        .filter((message) => message.t === "event" && message.h === h)
        .map((message) => message.value),
    handler,
  );
}

/** Adds a Stamps card slot for a city, with its status heard by `10 * node` and events by `+1`. */
function slot(builder: FrameBuilder, node: number, city: string): FrameBuilder {
  return builder
    .create(node, "div")
    .prop(node, "data-spar-extension", builder.str("stamps/card"))
    .prop(node, "data-spar-input", builder.str(JSON.stringify({ city })))
    .prop(node, "id", builder.str(`slot-${node}`))
    .listen(node, "spar-extension-status", node * 10)
    .listen(node, "spar-extension-event", node * 10 + 1)
    .insert(1, node);
}

test("an extension's module loads only when its first slot appears, once for all its instances", async ({ page: browserPage }) => {
  const requested = await open(browserPage);
  const builder = new FrameBuilder();
  expect(await apply(browserPage, builder.create(2, "p").text(3, "The app").insert(2, 3).insert(1, 2).frame())).toEqual([]);
  await browserPage.waitForTimeout(200);
  expect(requested.filter((path) => path.startsWith("/extensions"))).toEqual([]);

  expect(await apply(browserPage, slot(slot(builder, 4, "Kyoto"), 5, "Quito").frame())).toEqual([]);
  await expect(browserPage.locator("#slot-4")).toContainText("Passport: Kyoto");
  await expect(browserPage.locator("#slot-5")).toContainText("Passport: Quito");
  expect(requested.filter((path) => path.startsWith("/extensions"))).toEqual(["/extensions.json", "/extensions/stamps/Stamps.wasm"]);
  await expect.poll(() => values(browserPage, 40)).toEqual(["loading", "ready"]);
  await expect.poll(() => values(browserPage, 50)).toEqual(["loading", "ready"]);
});

test("inputs and events cross both ways, and an instance's state survives a new input", async ({ page: browserPage }) => {
  await open(browserPage);
  const builder = new FrameBuilder();
  await apply(browserPage, slot(slot(builder, 4, "Kyoto"), 5, "Quito").frame());
  const card = browserPage.locator("#slot-4");
  await expect(card).toContainText("Stamped 0 times");

  await card.getByRole("button", { name: "Stamp" }).click();
  await expect(card).toContainText("Stamped once");
  await expect.poll(() => values(browserPage, 41)).toEqual(['{"stamped":{"city":"Kyoto"}}']);
  expect(await values(browserPage, 51)).toEqual([]);

  await apply(browserPage, builder.prop(4, "data-spar-input", builder.str(JSON.stringify({ city: "Lisbon" }))).frame());
  await expect(card).toContainText("Passport: Lisbon");
  await expect(card).toContainText("Stamped once");
  await expect(browserPage.locator("#slot-5")).toContainText("Stamped 0 times");

  // Removing a slot ends its instance; the other carries on.
  await apply(browserPage, builder.push({ op: "remove", node: 4 }).frame());
  await expect(card).toHaveCount(0);
  await browserPage.locator("#slot-5").getByRole("button", { name: "Stamp" }).click();
  await expect(browserPage.locator("#slot-5")).toContainText("Stamped once");
  await expect.poll(() => values(browserPage, 51)).toEqual(['{"stamped":{"city":"Quito"}}']);
});

test("a module whose hash doesn't match the index is refused, and the app keeps working", async ({ page: browserPage }) => {
  const requested = await open(browserPage, "?index=/tampered.json");
  const builder = new FrameBuilder();
  await apply(browserPage, slot(builder, 4, "Kyoto").frame());
  await expect.poll(() => values(browserPage, 40)).toEqual([
    "loading",
    `failed: extension "stamps"'s module doesn't match its SHA-256 in the extension index`,
  ]);
  expect(await browserPage.locator("#slot-4").innerText()).toBe("");
  expect(requested).toContain("/extensions/stamps/Stamps.wasm");
  expect(await apply(browserPage, builder.create(6, "p").text(7, "Still here").insert(6, 7).insert(1, 6).frame())).toEqual([]);
  await expect(browserPage.getByText("Still here")).toBeVisible();
});
