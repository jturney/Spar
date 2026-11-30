import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, test } from "node:test";

import { splitFrames, startDesktop, suppressWebViewMenu } from "../src/desktop.ts";
import { browserPageDirectory, buildBrowserPage, buildDesktopAssets, webDirectory } from "../scripts/desktop-assets.ts";
import { FrameBuilder } from "./encode.ts";
import { serialize, setup } from "./fake-dom.ts";

describe("desktop transport", () => {
  test("back-to-back frames are split by their header lengths", () => {
    const first = new FrameBuilder().create(2, "p").frame();
    const second = new FrameBuilder().create(3, "p").create(4, "b").frame();
    const joined = new Uint8Array([...first, ...second]);
    assert.deepEqual(splitFrames(joined).map((frame) => [...frame]), [[...first], [...second]]);
  });

  test("a frame that runs past the bytes is passed on whole, for the renderer to reject", () => {
    const frame = new FrameBuilder().create(2, "p").frame();
    const cut = frame.subarray(0, frame.length - 1);
    assert.deepEqual(splitFrames(cut).map((part) => [...part]), [[...cut]]);
    assert.deepEqual(splitFrames(new Uint8Array([0x55, 0x49])).map((part) => [...part]), [[0x55, 0x49]]);
  });

  test("the renderer says hello, then applies the frames the host answers with", async () => {
    const context = setup();
    const sent: string[] = [];
    const answers = [
      new Uint8Array([
        ...new FrameBuilder().create(2, "p").text(3, "hi").insert(2, 3).insert(1, 2).frame(),
      ]),
      new Uint8Array(),
    ];
    await startDesktop({
      root: context.root as unknown as Element,
      send: (message) => sent.push(message),
      fetchFrames: async () => answers.shift() ?? new Uint8Array(),
    });
    assert.deepEqual(sent.map((message) => JSON.parse(message).t), ["hello"]);
    assert.equal(serialize(context.root), '<main class="spar-root"><p>"hi"</></>');
  });

  for (const [web, scope] of [
    ["WebKit", (channel: unknown) => ({ webkit: { messageHandlers: { spar: channel } } })],
    ["WebView2", (channel: unknown) => ({ chrome: { webview: channel } })],
  ] as const) {
    test(`messages go through ${web}'s channel when the page has it`, async () => {
      const context = setup();
      const posted: unknown[] = [];
      const global = globalThis as Record<string, unknown>;
      const added = scope({ postMessage: (message: unknown) => posted.push(message) });
      Object.assign(global, added);
      try {
        await startDesktop({
          root: context.root as unknown as Element,
          plugins: {},
          fetchFrames: async () => new Uint8Array(),
        });
      } finally {
        for (const key of Object.keys(added)) {
          delete global[key];
        }
      }
      assert.deepEqual(posted.map((message) => JSON.parse(message as string).t), ["hello"]);
    });
  }

  test("without a host channel it refuses to start", async () => {
    const context = setup();
    await assert.rejects(startDesktop({ root: context.root as unknown as Element }), /no Spar host/);
  });
});

describe("the desktop host's committed assets", () => {
  test("match a fresh build (run npm run build after changing the renderer or its CSS)", async () => {
    const fresh = await buildDesktopAssets();
    for (const [name, contents] of fresh) {
      const path = join(webDirectory, name);
      assert.ok(existsSync(path), `${name} is missing`);
      assert.ok(Buffer.from(contents).equals(readFileSync(path)), `${name} is stale`);
    }
    // The pages and page.css are written by hand; everything else is built.
    const built = new Set([...fresh.keys(), "index.html", "server.html", "page.css"]);
    const present = readdirSync(webDirectory, { recursive: true, withFileTypes: true })
      .filter((entry) => entry.isFile())
      .map((entry) => join(entry.parentPath, entry.name).slice(webDirectory.length + 1));
    assert.deepEqual(present.filter((name) => !built.has(name)), [], "no stray files");
  });
});

describe("the browser page's committed script", () => {
  test("matches a fresh build (run npm run build after changing the renderer)", async () => {
    const fresh = await buildBrowserPage();
    for (const [name, contents] of fresh) {
      const path = join(browserPageDirectory, name);
      assert.ok(existsSync(path), `${name} is missing`);
      assert.ok(Buffer.from(contents).equals(readFileSync(path)), `${name} is stale`);
    }
  });
});

describe("the web view's own context menu", () => {
  /** A document with a `contextmenu` listener and a root element that may be marked as a debug build. */
  function page(debug: boolean) {
    let listener: ((event: unknown) => void) | undefined;
    const document = {
      documentElement: { hasAttribute: (name: string) => debug && name === "data-spar-debug" },
      addEventListener: (type: string, handler: (event: unknown) => void) => {
        if (type === "contextmenu") {
          listener = handler;
        }
      },
    };
    suppressWebViewMenu(document as unknown as Document);
    return (target: unknown, defaultPrevented = false) => {
      const event = {
        target,
        defaultPrevented,
        preventDefault() {
          this.defaultPrevented = true;
        },
      };
      listener?.(event);
      return event.defaultPrevented;
    };
  }
  const element = (tag: string) => ({
    nodeType: 1,
    closest: (selector: string) => (tag === "input" && selector.startsWith("textarea") ? {} : null),
  });

  test("is suppressed outside editable text in a release build", () => {
    assert.equal(page(false)(element("div")), true);
  });

  test("editable text keeps the editing menu", () => {
    assert.equal(page(false)(element("input")), false);
  });

  test("a debug build keeps it, for Inspect Element", () => {
    assert.equal(page(true)(element("div")), false);
  });
});
