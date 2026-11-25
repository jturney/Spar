import { existsSync, readFileSync } from "node:fs";
import { extname } from "node:path";
import { fileURLToPath } from "node:url";
import type { Page } from "@playwright/test";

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
