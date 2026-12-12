import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Locator, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";

/**
 * Tooltips in real engines: the shared element that shows `data-spar-help`, on hover and on
 * keyboard focus, placed by the shared placement code, above a sheet, and gone on Escape.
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

interface Button {
  node: number;
  title: string;
  help: string;
  style?: string;
  disabled?: boolean;
}

/** Buttons with `.help`, each absolutely placed by its `style`, and optionally a sheet. */
async function mount(browserPage: Page, buttons: Button[], sheet?: Button): Promise<void> {
  await open(browserPage);
  const b = new FrameBuilder();
  const attribute = (node: number, key: string, value: string) => b.prop(node, key, b.str(value));
  const add = (button: Button, parent: number) => {
    b.create(button.node, "button").text(button.node + 100, button.title).insert(button.node, button.node + 100);
    attribute(button.node, "type", "button");
    attribute(button.node, "data-spar-help", button.help);
    attribute(button.node, "aria-description", button.help);
    if (button.style !== undefined) {
      for (const declaration of button.style.split(";")) {
        const [name, value] = declaration.split(":");
        b.push({ op: "setStyle", node: button.node, key: b.sid(name!), value: b.str(value!) });
      }
    }
    if (button.disabled === true) {
      b.prop(button.node, "disabled", { type: "bool", value: true });
    }
    b.insert(parent, button.node);
  };
  for (const button of buttons) {
    add(button, 1);
  }
  if (sheet !== undefined) {
    b.create(50, "dialog");
    attribute(50, "class", "spar-sheet");
    add(sheet, 50);
    b.insert(1, 50);
    b.push({ op: "call", node: 50, method: b.sid("showModal"), args: [] });
  }
  await receive(browserPage, b.frame());
}

const tooltip = (browserPage: Page): Locator => browserPage.locator(".spar-tooltip");

/** The tooltip's rectangle and the rectangle of a button. */
async function boxes(browserPage: Page, name: string) {
  const tip = await tooltip(browserPage).boundingBox();
  const target = await browserPage.getByRole("button", { name }).boundingBox();
  expect(tip).not.toBeNull();
  expect(target).not.toBeNull();
  return { tip: tip!, target: target! };
}

/** Focuses a button as the keyboard does: WebKit's Tab skips buttons unless the OS asks for it. */
async function focusByKeyboard(browserPage: Page, name: string): Promise<void> {
  await browserPage.keyboard.press("Shift");
  await browserPage.getByRole("button", { name }).focus();
}

const first: Button = { node: 2, title: "Add", help: "Add a row to the table", style: "position:fixed;left:40px;top:40px" };

test("a tooltip shows after the delay over the element, below it, and hides when the pointer leaves", async ({
  page: browserPage,
}) => {
  await mount(browserPage, [first]);
  await browserPage.getByRole("button", { name: "Add" }).hover();
  await expect(tooltip(browserPage)).toBeHidden();
  await expect(tooltip(browserPage)).toBeVisible();
  await expect(tooltip(browserPage)).toHaveText("Add a row to the table");
  await expect(tooltip(browserPage)).toHaveAttribute("role", "tooltip");
  await expect(tooltip(browserPage)).toHaveAttribute("aria-hidden", "true");
  const { tip, target } = await boxes(browserPage, "Add");
  expect(tip.y).toBeGreaterThanOrEqual(target.y + target.height);
  expect(Math.abs(tip.x - target.x)).toBeLessThan(1);
  await browserPage.mouse.move(600, 500);
  await expect(tooltip(browserPage)).toBeHidden();
});

test("the pointer may move onto the tooltip without it hiding", async ({ page: browserPage }) => {
  await mount(browserPage, [first]);
  await browserPage.getByRole("button", { name: "Add" }).hover();
  await expect(tooltip(browserPage)).toBeVisible();
  const tip = (await tooltip(browserPage).boundingBox())!;
  await browserPage.mouse.move(tip.x + tip.width / 2, tip.y + tip.height / 2, { steps: 8 });
  await browserPage.waitForTimeout(400);
  await expect(tooltip(browserPage)).toBeVisible();
  await browserPage.mouse.move(600, 500);
  await expect(tooltip(browserPage)).toBeHidden();
});

test("keyboard focus shows it, and Escape hides it without moving the focus", async ({
  page: browserPage,
}) => {
  await mount(browserPage, [first]);
  await focusByKeyboard(browserPage, "Add");
  await expect(browserPage.getByRole("button", { name: "Add" })).toBeFocused();
  await expect(tooltip(browserPage)).toBeVisible();
  await browserPage.keyboard.press("Escape");
  await expect(tooltip(browserPage)).toBeHidden();
  await expect(browserPage.getByRole("button", { name: "Add" })).toBeFocused();
});

test("a press hides the tooltip", async ({ page: browserPage }) => {
  await mount(browserPage, [first]);
  const button = browserPage.getByRole("button", { name: "Add" });
  await button.hover();
  await expect(tooltip(browserPage)).toBeVisible();
  await browserPage.mouse.down();
  await expect(tooltip(browserPage)).toBeHidden();
  await browserPage.mouse.up();
});

test("a disabled button still shows its tooltip", async ({ page: browserPage }) => {
  await mount(browserPage, [{ ...first, disabled: true }]);
  await browserPage.getByRole("button", { name: "Add" }).hover({ force: true });
  await expect(tooltip(browserPage)).toBeVisible();
});

test("a tooltip flips above an element at the bottom of the window and stays inside the right edge", async ({
  page: browserPage,
}) => {
  const viewport = browserPage.viewportSize()!;
  await mount(browserPage, [
    {
      node: 2,
      title: "Edge",
      help: "A tooltip for the corner of the window",
      style: `position:fixed;right:4px;bottom:4px`,
    },
  ]);
  await browserPage.getByRole("button", { name: "Edge" }).hover();
  await expect(tooltip(browserPage)).toBeVisible();
  const { tip, target } = await boxes(browserPage, "Edge");
  expect(tip.y + tip.height).toBeLessThanOrEqual(target.y);
  expect(tip.x + tip.width).toBeLessThanOrEqual(viewport.width);
  expect(tip.x).toBeGreaterThanOrEqual(0);
});

test("a tooltip shows above a sheet", async ({ page: browserPage }) => {
  await mount(
    browserPage,
    [],
    { node: 2, title: "Inside", help: "Inside the sheet", style: "position:relative" },
  );
  await browserPage.getByRole("button", { name: "Inside" }).hover();
  await expect(tooltip(browserPage)).toBeVisible();
  const tip = (await tooltip(browserPage).boundingBox())!;
  const topmost = await browserPage.evaluate(
    ([x, y]) => document.elementFromPoint(x!, y!)?.className,
    [tip.x + tip.width / 2, tip.y + tip.height / 2],
  );
  expect(topmost).toContain("spar-tooltip");
});

test("Escape hides the tooltip and leaves a dialog open", async ({ page: browserPage }) => {
  await mount(
    browserPage,
    [],
    { node: 2, title: "Inside", help: "Inside the sheet", style: "position:relative" },
  );
  await browserPage.evaluate(() => (document.activeElement as HTMLElement | null)?.blur());
  await focusByKeyboard(browserPage, "Inside");
  await expect(tooltip(browserPage)).toBeVisible();
  await browserPage.keyboard.press("Escape");
  await expect(tooltip(browserPage)).toBeHidden();
  await expect(browserPage.locator("dialog")).toHaveJSProperty("open", true);
});

for (const scheme of ["light", "dark"] as const) {
  test(`a tooltip in ${scheme} mode`, async ({ page: browserPage }) => {
    await browserPage.emulateMedia({ colorScheme: scheme });
    await mount(browserPage, [first]);
    await browserPage.getByRole("button", { name: "Add" }).hover();
    await expect(tooltip(browserPage)).toBeVisible();
    await expect(browserPage).toHaveScreenshot(`tooltip-${scheme}.png`, {
      clip: { x: 0, y: 0, width: 320, height: 140 },
    });
  });
}

/** Items with `.help` inside a horizontal scroll view, itself placed by `style`, optionally inside a sheet. */
async function mountScroll(browserPage: Page, options: { inSheet?: boolean; pageStyle?: string } = {}): Promise<void> {
  await open(browserPage);
  const b = new FrameBuilder();
  const attribute = (node: number, key: string, value: string) => b.prop(node, key, b.str(value));
  const parent = options.inSheet === true ? 50 : 1;
  if (options.inSheet === true) {
    b.create(50, "dialog");
    attribute(50, "class", "spar-sheet");
  }
  b.create(10, "div");
  attribute(10, "class", "spar-scroll spar-scroll-x");
  b.push({ op: "setStyle", node: 10, key: b.sid("width"), value: b.str("240px") });
  b.create(11, "div");
  attribute(11, "class", "spar-scroll-content spar-hstack");
  b.insert(10, 11);
  for (let index = 0; index < 8; index++) {
    const node = 20 + index;
    b.create(node, "button").text(node + 100, `Item ${index}`).insert(node, node + 100);
    attribute(node, "type", "button");
    attribute(node, "data-spar-help", `Help ${index}`);
    attribute(node, "aria-description", `Help ${index}`);
    b.insert(11, node);
  }
  b.insert(parent, 10);
  if (options.inSheet === true) {
    b.insert(1, 50);
    b.push({ op: "call", node: 50, method: b.sid("showModal"), args: [] });
  }
  await receive(browserPage, b.frame());
}

for (const variant of [
  { name: "page", inSheet: false },
  { name: "sheet", inSheet: true },
]) {
  test(`a tooltip for an item of a scrolled horizontal scroll view sits beside the item (${variant.name})`, async ({
    page: browserPage,
  }) => {
    await mountScroll(browserPage, { inSheet: variant.inSheet });
    const scroll = browserPage.locator(".spar-scroll");
    // Scrolled before the first hover, then again after a tooltip has shown.
    for (const left of [150, 300]) {
      await scroll.evaluate((element, value) => {
        element.scrollLeft = value;
      }, left);
      await browserPage.waitForTimeout(100);
      const item = browserPage.getByRole("button", { name: "Item 4" });
      await item.scrollIntoViewIfNeeded();
      await item.hover();
      await expect(tooltip(browserPage)).toBeVisible();
      const { tip, target } = await boxes(browserPage, "Item 4");
      expect(tip.y).toBeGreaterThanOrEqual(target.y + target.height);
      expect(Math.abs(tip.x - target.x)).toBeLessThan(1);
      await browserPage.mouse.move(600, 500);
      await expect(tooltip(browserPage)).toBeHidden();
    }
  });
}

for (const variant of [
  { name: "page", inSheet: false },
  { name: "sheet", inSheet: true },
]) {
  test(`a tooltip for a menu, whose anchor element has no box of its own, sits beside its button in a scrolled scroll view (${variant.name})`, async ({
    page: browserPage,
  }) => {
    await open(browserPage);
    const b = new FrameBuilder();
    const attribute = (node: number, key: string, value: string) => b.prop(node, key, b.str(value));
    if (variant.inSheet) {
      b.create(50, "dialog");
      attribute(50, "class", "spar-sheet");
    }
    b.create(10, "div");
    attribute(10, "class", "spar-scroll spar-scroll-x");
    b.push({ op: "setStyle", node: 10, key: b.sid("width"), value: b.str("240px") });
    b.create(11, "div");
    attribute(11, "class", "spar-scroll-content spar-hstack");
    b.insert(10, 11);
    for (let index = 0; index < 8; index++) {
      // Swift puts `.help` of a menu on its `display: contents` anchor, around the button and the menu.
      const anchor = 200 + index * 10;
      b.create(anchor, "div");
      attribute(anchor, "class", "spar-menu-anchor");
      attribute(anchor, "data-spar-help", `Help ${index}`);
      b.create(anchor + 1, "button").text(anchor + 2, `Menu ${index}`).insert(anchor + 1, anchor + 2);
      attribute(anchor + 1, "type", "button");
      attribute(anchor + 1, "class", "spar-button spar-menu-button");
      b.create(anchor + 3, "div");
      attribute(anchor + 3, "class", "spar-menu");
      attribute(anchor + 3, "popover", "auto");
      b.insert(anchor, anchor + 1);
      b.insert(anchor, anchor + 3);
      b.insert(11, anchor);
    }
    b.insert(variant.inSheet ? 50 : 1, 10);
    if (variant.inSheet) {
      b.insert(1, 50);
      b.push({ op: "call", node: 50, method: b.sid("showModal"), args: [] });
    }
    await receive(browserPage, b.frame());
    await browserPage.locator(".spar-scroll").evaluate((element) => {
      element.scrollLeft = 200;
    });
    await browserPage.waitForTimeout(100);
    const button = browserPage.getByRole("button", { name: "Menu 4" });
    await button.scrollIntoViewIfNeeded();
    await button.hover();
    await expect(tooltip(browserPage)).toBeVisible();
    await expect(tooltip(browserPage)).toHaveText("Help 4");
    const { tip, target } = await boxes(browserPage, "Menu 4");
    expect(tip.y).toBeGreaterThanOrEqual(target.y + target.height);
    expect(Math.abs(tip.x - target.x)).toBeLessThan(1);
  });
}
