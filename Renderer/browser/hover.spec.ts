import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";

/**
 * Hover in real engines: `pointerenter` and `pointerleave` reach Swift for a mouse and never for
 * a finger or during a drag, and the hover looks are style rules that apply only where a pointer
 * can hover.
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
}

async function receive(browserPage: Page, bytes: Uint8Array): Promise<void> {
  const errors = await browserPage.evaluate(
    (frame) => (window as unknown as { app: { receive(frame: Uint8Array): unknown[] } }).app.receive(new Uint8Array(frame)),
    [...bytes],
  );
  expect(errors).toEqual([]);
}

/** What the renderer has sent to Swift so far, and forgets it. */
async function sent(browserPage: Page): Promise<unknown[]> {
  return browserPage.evaluate(() => (window as unknown as { sent: unknown[] }).sent.splice(0));
}

/**
 * Three blocks in a column: a draggable one (node 2), a hover one (node 3) that listens with
 * handlers 7 and 8, and a plain one (node 4). Each is 100 by 40 and has its text.
 */
async function mount(browserPage: Page, classes = "", sourceListens = false): Promise<void> {
  await open(browserPage);
  const b = new FrameBuilder();
  const block = (node: number, text: string, extra: (node: number) => void = () => {}) => {
    b.create(node, "div").text(node + 100, text).insert(node, node + 100);
    for (const [key, value] of [["width", "100px"], ["height", "40px"]] as const) {
      b.push({ op: "setStyle", node, key: b.sid(key), value: b.str(value) });
    }
    extra(node);
    b.insert(1, node);
  };
  block(2, "Source", (node) => {
    b.prop(node, "data-spar-drag", b.str("token"));
    if (sourceListens) {
      b.listen(node, "pointerenter", 9).listen(node, "pointerleave", 10);
    }
  });
  block(3, "Over", (node) => {
    if (classes !== "") {
      b.prop(node, "class", b.str(classes));
    }
    b.listen(node, "pointerenter", 7).listen(node, "pointerleave", 8);
  });
  block(4, "Plain");
  await receive(browserPage, b.frame());
  // The renderer's hello is not what these tests are about.
  await sent(browserPage);
}

test.describe("a mouse", () => {
  test("is reported entering and leaving, each once", async ({ page }) => {
    await mount(page);
    const over = page.getByText("Over");
    await over.hover();
    await page.mouse.move(2, 500);
    expect(await sent(page)).toEqual([
      { t: "event", h: 7, kind: "pointerenter" },
      { t: "event", h: 8, kind: "pointerleave" },
    ]);
  });
});

test.describe("a finger", () => {
  test("is never reported, however its pointer events arrive", async ({ page }) => {
    await mount(page);
    await page.evaluate(() => {
      const target = [...document.querySelectorAll("div")].find((each) => each.textContent === "Over");
      for (const type of ["pointerover", "pointerenter", "pointerleave", "pointerout"]) {
        target?.dispatchEvent(
          new PointerEvent(type, { bubbles: false, pointerId: 9, pointerType: "touch", isPrimary: true }),
        );
      }
    });
    expect(await sent(page)).toEqual([]);
  });

  test("a pen is reported like a mouse", async ({ page }) => {
    await mount(page);
    await page.evaluate(() => {
      const target = [...document.querySelectorAll("div")].find((each) => each.textContent === "Over");
      for (const type of ["pointerenter", "pointerleave"]) {
        target?.dispatchEvent(new PointerEvent(type, { pointerId: 3, pointerType: "pen", isPrimary: true }));
      }
    });
    expect(await sent(page)).toEqual([
      { t: "event", h: 7, kind: "pointerenter" },
      { t: "event", h: 8, kind: "pointerleave" },
    ]);
  });
});

test("nothing is reported while a drag runs, and hover works again after it", async ({ page }) => {
  await mount(page);
  const source = (await page.getByText("Source").boundingBox())!;
  const over = (await page.getByText("Over").boundingBox())!;
  await page.mouse.move(source.x + 10, source.y + 10);
  await page.mouse.down();
  // Past the drag threshold, then across the hover block and on to the plain one.
  await page.mouse.move(source.x + 10, source.y + 30, { steps: 4 });
  await expect(page.locator("html")).toHaveClass(/spar-drag-active/);
  await sent(page);
  await page.mouse.move(over.x + 50, over.y + 20, { steps: 4 });
  await page.mouse.move(over.x + 50, over.y + 70, { steps: 4 });
  const during = (await sent(page)).filter((message) => {
    const kind = (message as { kind?: string }).kind;
    return kind === "pointerenter" || kind === "pointerleave";
  });
  expect(during).toEqual([]);
  await page.mouse.up();
  await page.mouse.move(over.x + 50, over.y + 20, { steps: 2 });
  expect(await sent(page)).toContainEqual({ t: "event", h: 7, kind: "pointerenter" });
});

test("a card hovered, dragged away and dropped is told it was entered, then left, once each", async ({ page }) => {
  await mount(page, "", true);
  const source = (await page.getByText("Source").boundingBox())!;
  const plain = (await page.getByText("Plain").boundingBox())!;
  await page.mouse.move(source.x + 10, source.y + 10);
  await page.mouse.down();
  await page.mouse.move(source.x + 10, source.y + 30, { steps: 4 });
  await page.mouse.move(plain.x + 50, plain.y + 20, { steps: 6 });
  await page.mouse.up();
  // Give the browser's own boundary events after the release a frame to arrive.
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
  const hover = (await sent(page)).filter((message) => {
    const kind = (message as { kind?: string }).kind;
    return kind === "pointerenter" || kind === "pointerleave";
  });
  expect(hover).toEqual([
    { t: "event", h: 9, kind: "pointerenter" },
    { t: "event", h: 10, kind: "pointerleave" },
  ]);
});

test("a card dropped back where the pointer began is not told it left", async ({ page }) => {
  await mount(page, "", true);
  const source = (await page.getByText("Source").boundingBox())!;
  await page.mouse.move(source.x + 10, source.y + 10);
  await page.mouse.down();
  await page.mouse.move(source.x + 30, source.y + 20, { steps: 4 });
  await page.mouse.up();
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
  const hover = (await sent(page)).map((message) => (message as { kind?: string }).kind);
  expect(hover).toEqual(["pointerenter"]);
});

test.describe("the hover looks", () => {
  const background = (page: Page, text: string) =>
    page.getByText(text).evaluate((element) => getComputedStyle(element).backgroundColor);
  const shadow = (page: Page, text: string) =>
    page.getByText(text).evaluate((element) => getComputedStyle(element).boxShadow);

  test("a highlighted view takes the control hover color under the mouse", async ({ page }) => {
    await mount(page, "spar-hover-highlight");
    const resting = await background(page, "Over");
    await page.getByText("Over").hover();
    await expect.poll(() => background(page, "Over")).not.toBe(resting);
    const token = await page.evaluate(() => {
      const probe = document.createElement("div");
      probe.style.backgroundColor = "var(--spar-color-control-hover)";
      document.body.append(probe);
      const color = getComputedStyle(probe).backgroundColor;
      probe.remove();
      return color;
    });
    await expect.poll(() => background(page, "Over")).toBe(token);
    await page.mouse.move(2, 500);
    await expect.poll(() => background(page, "Over")).toBe(resting);
  });

  test("a lifted view takes the next shadow under the mouse", async ({ page }) => {
    await mount(page, "spar-hover-lift");
    const resting = await shadow(page, "Over");
    expect(resting).not.toBe("none");
    await page.getByText("Over").hover();
    await expect.poll(() => shadow(page, "Over")).not.toBe(resting);
    await page.mouse.move(2, 500);
    await expect.poll(() => shadow(page, "Over")).toBe(resting);
  });

  test("a view with no effect does not change", async ({ page }) => {
    await mount(page);
    const resting = await background(page, "Plain");
    await page.getByText("Plain").hover();
    expect(await background(page, "Plain")).toBe(resting);
  });

  test("every :hover rule in the stylesheet is inside the hover media query", async ({ page }) => {
    await mount(page);
    const loose = await page.evaluate(() => {
      const found: string[] = [];
      let hover = 0;
      const walk = (rules: CSSRuleList, gated: boolean) => {
        for (const rule of rules) {
          if (rule instanceof CSSMediaRule) {
            const text = rule.conditionText;
            walk(rule.cssRules, gated || (text.includes("hover: hover") && text.includes("pointer: fine")));
          } else if (rule instanceof CSSStyleRule) {
            if (/:hover/.test(rule.selectorText)) {
              hover += 1;
              if (!gated) {
                found.push(rule.selectorText);
              }
            }
          } else if ("cssRules" in rule) {
            walk((rule as CSSGroupingRule).cssRules, gated);
          }
        }
      };
      for (const sheet of document.styleSheets) {
        walk(sheet.cssRules, false);
      }
      return { found, hover };
    });
    expect(loose.hover).toBeGreaterThan(14);
    expect(loose.found).toEqual([]);
  });

  test("where nothing can hover, no hover rule applies", async ({ page, browserName }) => {
    test.skip(browserName !== "chromium", "only Chromium's emulation turns the hover media feature off");
    const context = await page.context().browser()!.newContext({ hasTouch: true, isMobile: true });
    const touchPage = await context.newPage();
    try {
      await mount(touchPage, "spar-hover-highlight");
      expect(await touchPage.evaluate(() => matchMedia("(hover: hover) and (pointer: fine)").matches)).toBe(false);
      const resting = await touchPage.getByText("Over").evaluate((e) => getComputedStyle(e).backgroundColor);
      await touchPage.getByText("Over").tap();
      expect(await touchPage.getByText("Over").evaluate((e) => getComputedStyle(e).backgroundColor)).toBe(resting);
    } finally {
      await context.close();
    }
  });
});
