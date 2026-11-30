import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";
import { fixture, openRenderer } from "./harness.ts";

/**
 * Popovers in real engines: the page opens one beside its anchor on a `showPopover` call from
 * Swift, places it, light-dismisses it, and Swift hears only a `spar-dismiss` event.
 */

const dist = new URL("../dist/", import.meta.url);

const page = `<!doctype html>
<html><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css">
<style>body { margin: 0; background-color: var(--spar-color-bg); }</style></head>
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

/** The session's frames come from one builder, since its string table lasts the session. */
let builder = new FrameBuilder();

async function open(browserPage: Page): Promise<void> {
  builder = new FrameBuilder();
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

async function receive(browserPage: Page, build: (b: FrameBuilder) => void): Promise<unknown[]> {
  const b = builder;
  build(b);
  return browserPage.evaluate(
    (bytes) =>
      (window as unknown as { app: { receive(frame: Uint8Array): unknown[] } }).app.receive(new Uint8Array(bytes)),
    [...b.frame()],
  );
}

/** The handlers of the events Swift has heard, in order. */
function heard(browserPage: Page): Promise<number[]> {
  return browserPage.evaluate(() =>
    (window as unknown as { sent: { t: string; h?: number }[] }).sent
      .filter((message) => message.t === "event")
      .map((message) => message.h ?? 0),
  );
}

/** Waits for the events Swift has heard to be exactly these: a `toggle` event arrives a task after the close. */
async function expectHeard(browserPage: Page, expected: number[]): Promise<void> {
  await expect.poll(() => heard(browserPage)).toEqual(expected);
}

const DISMISS = 20;
const ANCHOR_CLICK = 21;
const MENU_CHOICE = 22;

interface Options {
  edge?: string;
  /** Style for the anchor, to put it somewhere. */
  anchorStyle?: string;
  /** Whether the page has a menu button inside the popover. */
  withMenu?: boolean;
  /** Whether to open the popover as part of the first frame. */
  openNow?: boolean;
}

/**
 * An anchor button (id `anchor`, click handler 21), then its popover: an arrow, a field, a
 * button (`inside`) and, with `withMenu`, a menu button with a one-item menu (handler 22), all
 * with a dismiss listener (20); then an `outside` button. The popover is opened by a second
 * frame, as Swift does after the frame that mounts it.
 */
async function withPopover(browserPage: Page, options: Options = {}): Promise<void> {
  await open(browserPage);
  const errors = await receive(browserPage, (b) => {
    const attribute = (node: number, key: string, value: string) => b.prop(node, key, b.str(value));
    b.create(2, "div");
    attribute(2, "class", "spar-popover-anchor");
    b.create(3, "button").text(103, "Anchor").insert(3, 103);
    attribute(3, "type", "button");
    attribute(3, "id", "anchor");
    attribute(3, "class", "spar-button");
    if (options.anchorStyle !== undefined) {
      attribute(3, "style", options.anchorStyle);
    }
    b.listen(3, "click", ANCHOR_CLICK);
    b.create(4, "div");
    attribute(4, "class", "spar-popover");
    attribute(4, "popover", "auto");
    attribute(4, "role", "dialog");
    attribute(4, "tabindex", "-1");
    attribute(4, "data-spar-edge", options.edge ?? "bottom");
    attribute(4, "id", "popover");
    b.listen(4, "spar-dismiss", DISMISS);
    b.create(5, "div");
    attribute(5, "class", "spar-popover-arrow");
    attribute(5, "aria-hidden", "true");
    b.create(6, "input");
    attribute(6, "type", "text");
    attribute(6, "id", "field");
    b.create(7, "button").text(107, "Inside").insert(7, 107);
    attribute(7, "type", "button");
    attribute(7, "id", "inside");
    b.insert(4, 5).insert(4, 6).insert(4, 7);
    if (options.withMenu === true) {
      b.create(10, "button").text(110, "More").insert(10, 110);
      attribute(10, "type", "button");
      attribute(10, "aria-haspopup", "menu");
      attribute(10, "id", "more");
      b.create(11, "div");
      attribute(11, "class", "spar-menu");
      attribute(11, "role", "menu");
      attribute(11, "popover", "auto");
      b.create(12, "button").text(112, "Pick").insert(12, 112);
      attribute(12, "type", "button");
      attribute(12, "role", "menuitem");
      attribute(12, "class", "spar-menu-item");
      b.listen(12, "click", MENU_CHOICE);
      b.insert(11, 12).insert(4, 10).insert(4, 11);
    }
    b.insert(2, 3).insert(2, 4).insert(1, 2);
    b.create(8, "button").text(108, "Outside").insert(8, 108);
    attribute(8, "type", "button");
    attribute(8, "id", "outside");
    attribute(8, "style", "position: fixed; left: 10px; bottom: 10px");
    b.insert(1, 8);
    if (options.openNow !== false) {
      b.push({ op: "call", node: 4, method: b.sid("showPopover"), args: [] });
    }
  });
  expect(errors).toEqual([]);
}

const popover = (browserPage: Page) => browserPage.locator("#popover");
const activeId = (browserPage: Page) => browserPage.evaluate(() => document.activeElement?.id ?? "");

test("it opens below the anchor with the arrow, and the focus moves inside", async ({ page: browserPage }) => {
  await withPopover(browserPage, { anchorStyle: "position: fixed; left: 300px; top: 100px" });
  await expect(popover(browserPage)).toBeVisible();
  const anchor = (await browserPage.locator("#anchor").boundingBox())!;
  const box = (await popover(browserPage).boundingBox())!;
  expect(Math.round(box.y)).toBe(Math.round(anchor.y + anchor.height + 8));
  expect(Math.round(box.x + box.width / 2)).toBe(Math.round(anchor.x + anchor.width / 2));
  expect(await popover(browserPage).getAttribute("data-spar-side")).toBe("bottom");
  expect(await activeId(browserPage)).toBe("field");
  const arrow = (await browserPage.locator(".spar-popover-arrow").boundingBox())!;
  expect(Math.abs(arrow.x + arrow.width / 2 - (anchor.x + anchor.width / 2))).toBeLessThan(1.5);
});

test("each edge puts the popover on that side", async ({ page: browserPage }) => {
  for (const [edge, side] of [["top", "top"], ["leading", "left"], ["trailing", "right"]] as const) {
    await withPopover(browserPage, { edge, anchorStyle: "position: fixed; left: 400px; top: 250px" });
    await expect(popover(browserPage)).toBeVisible();
    const anchor = (await browserPage.locator("#anchor").boundingBox())!;
    const box = (await popover(browserPage).boundingBox())!;
    expect(await popover(browserPage).getAttribute("data-spar-side")).toBe(side);
    if (side === "top") {
      expect(Math.round(box.y + box.height + 8)).toBe(Math.round(anchor.y));
    } else if (side === "left") {
      expect(Math.round(box.x + box.width + 8)).toBe(Math.round(anchor.x));
    } else {
      expect(Math.round(box.x)).toBe(Math.round(anchor.x + anchor.width + 8));
    }
  }
});

test("near the window's bottom it flips above, and near the right edge it is held inside", async ({ page: browserPage }) => {
  await browserPage.setViewportSize({ width: 500, height: 400 });
  await withPopover(browserPage, { anchorStyle: "position: fixed; right: 4px; bottom: 60px" });
  await expect(popover(browserPage)).toBeVisible();
  const anchor = (await browserPage.locator("#anchor").boundingBox())!;
  const box = (await popover(browserPage).boundingBox())!;
  expect(await popover(browserPage).getAttribute("data-spar-side")).toBe("top");
  expect(box.y + box.height).toBeLessThanOrEqual(anchor.y);
  expect(box.x + box.width).toBeLessThanOrEqual(500 - 8 + 0.5);
  const arrow = (await browserPage.locator(".spar-popover-arrow").boundingBox())!;
  expect(Math.abs(arrow.x + arrow.width / 2 - (anchor.x + anchor.width / 2))).toBeLessThan(1.5);
});

test("Escape dismisses it, Swift hears one spar-dismiss, and the anchor gets the focus back", async ({
  page: browserPage,
}) => {
  await withPopover(browserPage, { openNow: false });
  await browserPage.locator("#anchor").focus();
  await receive(browserPage, (b) => b.push({ op: "call", node: 4, method: b.sid("showPopover"), args: [] }));
  await expect(popover(browserPage)).toBeVisible();
  expect(await activeId(browserPage)).toBe("field");
  await browserPage.keyboard.press("Escape");
  await expect(popover(browserPage)).toBeHidden();
  await expectHeard(browserPage, [DISMISS]);
  expect(await activeId(browserPage)).toBe("anchor");
});

test("a click outside dismisses it", async ({ page: browserPage }) => {
  await withPopover(browserPage);
  await browserPage.mouse.click(700, 200);
  await expect(popover(browserPage)).toBeHidden();
  await expectHeard(browserPage, [DISMISS]);
  expect(await activeId(browserPage)).not.toBe("field");
});

test("clicking the anchor closes it and does not open it again", async ({ page: browserPage }) => {
  await withPopover(browserPage, { anchorStyle: "position: fixed; left: 300px; top: 100px" });
  await expect(popover(browserPage)).toBeVisible();
  await browserPage.locator("#anchor").click();
  await expect(popover(browserPage)).toBeHidden();
  await expectHeard(browserPage, [DISMISS]);
  // The click on the anchor was swallowed; the next one is an ordinary click.
  await browserPage.locator("#anchor").click();
  await expectHeard(browserPage, [DISMISS, ANCHOR_CLICK]);
});

test("a click inside the popover keeps it open", async ({ page: browserPage }) => {
  await withPopover(browserPage);
  await browserPage.locator("#inside").click();
  await expect(popover(browserPage)).toBeVisible();
  expect(await heard(browserPage)).toEqual([]);
});

test("hidePopover closes it without telling Swift", async ({ page: browserPage }) => {
  await withPopover(browserPage);
  await receive(browserPage, (b) => b.push({ op: "call", node: 4, method: b.sid("hidePopover"), args: [] }));
  await expect(popover(browserPage)).toBeHidden();
  // The toggle event of our own close is not a dismissal.
  await browserPage.waitForTimeout(100);
  expect(await heard(browserPage)).toEqual([]);
});

test("a menu inside the popover opens and chooses without closing it", async ({ page: browserPage }) => {
  await withPopover(browserPage, { withMenu: true });
  await browserPage.locator("#more").click();
  await expect(browserPage.getByRole("menu")).toBeVisible();
  await expect(popover(browserPage)).toBeVisible();
  await browserPage.getByRole("menuitem", { name: "Pick" }).click();
  await expect(browserPage.getByRole("menu")).toBeHidden();
  await expect(popover(browserPage)).toBeVisible();
  expect(await heard(browserPage)).toEqual([MENU_CHOICE]);
});

test("a popover inside a sheet shows above it", async ({ page: browserPage }) => {
  await open(browserPage);
  const errors = await receive(browserPage, (b) => {
    const attribute = (node: number, key: string, value: string) => b.prop(node, key, b.str(value));
    b.create(2, "dialog");
    attribute(2, "class", "spar-sheet");
    b.create(3, "button").text(103, "Anchor").insert(3, 103);
    attribute(3, "type", "button");
    attribute(3, "id", "anchor");
    b.create(4, "div");
    attribute(4, "class", "spar-popover");
    attribute(4, "popover", "auto");
    attribute(4, "id", "popover");
    b.create(5, "button").text(105, "Inside").insert(5, 105);
    attribute(5, "id", "inside");
    b.insert(4, 5).insert(2, 3).insert(2, 4).insert(1, 2);
    b.push({ op: "call", node: 2, method: b.sid("showModal"), args: [] });
    b.push({ op: "call", node: 4, method: b.sid("showPopover"), args: [] });
  });
  expect(errors).toEqual([]);
  await expect(popover(browserPage)).toBeVisible();
  const box = (await popover(browserPage).boundingBox())!;
  const top = await browserPage.evaluate(
    ({ x, y }) => document.elementFromPoint(x, y)?.closest("#popover") !== null,
    { x: box.x + box.width / 2, y: box.y + box.height / 2 },
  );
  expect(top).toBe(true);
  await browserPage.locator("#inside").click();
  await expect(popover(browserPage)).toBeVisible();
});

test("it follows the anchor when the page scrolls and when the window resizes", async ({ page: browserPage }) => {
  await browserPage.setViewportSize({ width: 600, height: 400 });
  await withPopover(browserPage, { openNow: false });
  // Move the anchor's wrapper into a scrolling box, which is a more realistic ancestor.
  await browserPage.evaluate(() => {
    const wrapper = document.querySelector(".spar-popover-anchor") as HTMLElement;
    const box = document.createElement("div");
    box.id = "scroller";
    box.style.cssText = "position: fixed; left: 0; top: 0; width: 400px; height: 300px; overflow: auto";
    const spacer = document.createElement("div");
    spacer.style.height = "1200px";
    wrapper.before(box);
    box.append(wrapper, spacer);
    (document.getElementById("anchor") as HTMLElement).style.cssText = "position: absolute; left: 100px; top: 100px";
  });
  await receive(browserPage, (b) => b.push({ op: "call", node: 4, method: b.sid("showPopover"), args: [] }));
  await expect(popover(browserPage)).toBeVisible();
  const before = (await popover(browserPage).boundingBox())!;
  await browserPage.locator("#scroller").evaluate((element) => element.scrollTo(0, 40));
  await expect
    .poll(async () => Math.round((await popover(browserPage).boundingBox())!.y))
    .toBe(Math.round(before.y - 40));
  await browserPage.setViewportSize({ width: 300, height: 400 });
  await expect
    .poll(async () => {
      const box = (await popover(browserPage).boundingBox())!;
      return box.x + box.width <= 300 + 0.5 && box.x >= 0;
    })
    .toBe(true);
});

test("a popover opened from an anchor on a hidden screen closes and tells Swift", async ({ page: browserPage }) => {
  await withPopover(browserPage, { openNow: false });
  await browserPage.evaluate(() => {
    (document.querySelector(".spar-popover-anchor") as HTMLElement).style.display = "none";
  });
  await receive(browserPage, (b) => b.push({ op: "call", node: 4, method: b.sid("showPopover"), args: [] }));
  await expect(popover(browserPage)).toBeHidden();
  await expectHeard(browserPage, [DISMISS]);
});

test("opening a second popover dismisses the first", async ({ page: browserPage }) => {
  await withPopover(browserPage);
  await receive(browserPage, (b) => {
    b.create(30, "div");
    b.prop(30, "popover", b.str("auto"));
    b.create(31, "button").text(131, "Second").insert(31, 131);
    b.insert(30, 31).insert(1, 30);
    b.push({ op: "call", node: 30, method: b.sid("showPopover"), args: [] });
  });
  await expect(popover(browserPage)).toBeHidden();
  await expectHeard(browserPage, [DISMISS]);
});

/**
 * The look of each edge, in both color schemes: the popover's border, shadow and arrow against
 * the page, and one held inside the window at the right edge with its arrow still on the button.
 */
for (const scheme of ["light", "dark"] as const) {
  test.describe(`popover, ${scheme}`, () => {
    test.use({ colorScheme: scheme, viewport: { width: 600, height: 300 } });

    for (const name of ["bottom", "top", "leading", "trailing", "clamped"]) {
      test(`${name}`, async ({ page }) => {
        await openRenderer(page);
        const errors = await page.evaluate((bytes) => {
          const root = document.getElementById("root") as HTMLElement;
          const Renderer = (window as unknown as {
            SparRenderer: new (options: object) => { receive(frame: Uint8Array): unknown[] };
          }).SparRenderer;
          return new Renderer({ root, send: () => {} }).receive(new Uint8Array(bytes));
        }, [...fixture(`VisualFixtures/popover-${name}.bin`)]);
        expect(errors).toEqual([]);
        await page.evaluate(() => document.fonts.ready);
        await expect(page.locator(".spar-popover")).toBeVisible();
        await page.mouse.move(590, 290);
        await expect(page).toHaveScreenshot(`popover-${name}-${scheme}.png`);
      });
    }
  });
}
