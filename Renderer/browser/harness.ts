import { existsSync, readFileSync } from "node:fs";
import { extname } from "node:path";
import { fileURLToPath } from "node:url";
import { expect, type Page } from "@playwright/test";

/** Helpers for browser tests that apply Swift-rendered frames with the built renderer. */

const dist = new URL("../dist/", import.meta.url);

const types: Record<string, string> = {
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".woff2": "font/woff2",
  ".map": "application/json",
};

const page = `<!doctype html>
<html>
  <head>
    <meta charset="utf-8">
    <link rel="stylesheet" href="/spar.css">
    <style>body { margin: 0; background-color: var(--spar-color-bg); }</style>
  </head>
  <body>
    <div id="root"></div>
    <script type="module">
      import { Renderer } from "/spar-renderer.js";
      window.SparRenderer = Renderer;
    </script>
  </body>
</html>`;

/** Opens a blank page with the built renderer and stylesheet, served from a made-up origin. */
export async function openRenderer(browserPage: Page): Promise<void> {
  await browserPage.route("http://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
      return;
    }
    const file = fileURLToPath(new URL(`.${path}`, dist));
    const type = types[extname(file)];
    if (type === undefined || !existsSync(file)) {
      await route.fulfill({ status: 404 });
      return;
    }
    await route.fulfill({ contentType: type, body: readFileSync(file) });
  });
  await browserPage.goto("http://spar.test/");
  await browserPage.waitForFunction(() => "SparRenderer" in window);
}

/**
 * Applies one frame to a fresh renderer on `#root`, sized as given (`auto` leaves an axis to
 * the content), and returns the messages the renderer sent.
 */
export async function applyFrame(
  browserPage: Page,
  frame: Uint8Array,
  size: { width: number | "auto"; height: number | "auto" },
): Promise<string[]> {
  return browserPage.evaluate(
    ({ frame, size }) => {
      const root = document.getElementById("root") as HTMLElement;
      root.style.width = size.width === "auto" ? "auto" : `${size.width}px`;
      root.style.height = size.height === "auto" ? "auto" : `${size.height}px`;
      const messages: string[] = [];
      const Renderer = (window as unknown as {
        SparRenderer: new (options: object) => { receive(frame: Uint8Array): unknown[] };
      }).SparRenderer;
      new Renderer({ root, send: (message: string) => messages.push(message) }).receive(new Uint8Array(frame));
      return messages;
    },
    { frame: [...frame], size },
  );
}

/** Reads a fixture file from `Tests/`. */
export function fixture(path: string): Uint8Array {
  return readFileSync(new URL(`../../Tests/${path}`, import.meta.url));
}

const examples = new URL("../../.build/examples/", import.meta.url);

const exampleTypes: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".wasm": "application/wasm",
  ".woff2": "font/woff2",
  ".map": "application/json",
  ".json": "application/json",
  ".png": "image/png",
  ".svg": "image/svg+xml",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".gif": "image/gif",
  ".webp": "image/webp",
  ".avif": "image/avif",
};

/**
 * The Spar servers to open examples from instead of their Wasm builds, by product, as the
 * server tests' configuration sets them (`playwright.server.config.ts`).
 */
function exampleServers(): Record<string, string> {
  return JSON.parse(process.env["SPAR_EXAMPLE_SERVERS"] ?? "{}") as Record<string, string>;
}

/**
 * Opens an example built by `npm run example -- <Product>` into `.build/examples/<Product>/web/`,
 * serving its files from disk, and waits for its first render. Where the server tests name a
 * server for the product, it opens the example from that server instead, with its Swift running
 * there.
 */
export async function openExample(page: Page, product: string, firstText: string, fragment = ""): Promise<string[]> {
  const problems: string[] = [];
  page.on("console", (message) => {
    if (message.type() === "error" || message.type() === "warning") {
      problems.push(`${message.type()}: ${message.text()}`);
    }
  });
  page.on("pageerror", (error) => problems.push(`page error: ${error.message}`));
  const server = exampleServers()[product];
  if (server !== undefined) {
    await page.goto(`${server}/${fragment}`);
    await expect(page.getByText(firstText, { exact: true })).toBeVisible();
    return problems;
  }
  const web = new URL(`${product}/web/`, examples);
  if (!existsSync(fileURLToPath(web))) {
    throw new Error(`${product} isn't built; run: npm run example -- ${product}`);
  }
  // HTTPS, since only a secure context can check an extension's hash.
  await page.route("https://spar.test/**", async (route) => {
    const path = new URL(route.request().url()).pathname;
    const file = new URL(`.${path === "/" ? "/index.html" : path}`, web);
    const type = exampleTypes[extname(file.pathname)];
    if (type === undefined || !existsSync(fileURLToPath(file))) {
      await route.fulfill({ status: 404 });
      return;
    }
    await route.fulfill({ contentType: type, body: readFileSync(fileURLToPath(file)) });
  });
  await page.goto(`https://spar.test/${fragment}`);
  await expect(page.getByText(firstText, { exact: true })).toBeVisible();
  return problems;
}

/**
 * Makes the pages a test opens report a platform, as `navigator.platform` and
 * `navigator.userAgentData` do: a page's `hello` names it, and it decides what a shortcut's
 * `.command` means (⌘ on a Mac, Ctrl elsewhere), so tests pin it rather than inherit the
 * runner's. The last call before a page loads wins.
 */
export async function emulatePlatform(page: Page, platform: "MacIntel" | "Linux x86_64" | "Win32"): Promise<void> {
  await page.addInitScript((platform) => {
    Object.defineProperty(Navigator.prototype, "platform", { configurable: true, get: () => platform });
    const name = platform === "MacIntel" ? "macOS" : platform === "Win32" ? "Windows" : "Linux";
    Object.defineProperty(Navigator.prototype, "userAgentData", { configurable: true, get: () => ({ platform: name }) });
  }, platform);
}
