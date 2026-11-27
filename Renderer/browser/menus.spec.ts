import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";

/**
 * Menus in real engines: the renderer opens them, moves through them and closes them itself,
 * from the structure Swift sends, and Swift hears only the choices.
 */

const dist = new URL("../dist/", import.meta.url);

const page = `<!doctype html>
<html><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css"></head>
<body>
  <input id="outside" aria-label="Outside">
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
    const file = { "/": null, "/spar-renderer.js": "spar-renderer.js", "/spar.css": "spar.css" }[path];
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
    } else if (file !== undefined && file !== null && existsSync(fileURLToPath(new URL(file, dist)))) {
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

/** The events Swift heard, by handler. */
function heard(browserPage: Page): Promise<number[]> {
  return browserPage.evaluate(() =>
    (window as unknown as { sent: { t: string; h?: number }[] }).sent
      .filter((message) => message.t === "event")
      .map((message) => message.h ?? 0),
  );
}

/**
 * A menu bar with File (New; Save, disabled; a separator; Autosave, checked) and Edit (Copy),
 * which F10 and Alt move into, and whose File opens with Alt+F; and a field in the page.
 */
async function withMenuBar(browserPage: Page): Promise<void> {
  await open(browserPage);
  const b = new FrameBuilder();
  const attribute = (node: number, key: string, value: string) => b.prop(node, key, b.str(value));
  const menuButton = (node: number, title: string, keys: string) => {
    b.create(node, "button").text(node + 100, title).insert(node, node + 100);
    attribute(node, "class", "spar-menubar-item");
    attribute(node, "type", "button");
    attribute(node, "aria-haspopup", "menu");
    attribute(node, "aria-expanded", "false");
    attribute(node, "aria-keyshortcuts", keys);
  };
  const menu = (node: number) => {
    b.create(node, "div");
    attribute(node, "class", "spar-menu");
    attribute(node, "role", "menu");
    attribute(node, "popover", "auto");
  };
  const item = (node: number, title: string, handler: number, options: { disabled?: boolean; checked?: boolean } = {}) => {
    b.create(node, "button").text(node + 100, title).insert(node, node + 100);
    attribute(node, "class", "spar-menu-item");
    attribute(node, "type", "button");
    attribute(node, "role", options.checked === undefined ? "menuitem" : "menuitemcheckbox");
    if (options.checked !== undefined) {
      attribute(node, "aria-checked", String(options.checked));
    }
    if (options.disabled === true) {
      attribute(node, "aria-disabled", "true");
    }
    b.listen(node, "click", handler);
  };

  b.create(2, "div");
  attribute(2, "class", "spar-menubar");
  attribute(2, "role", "menubar");
  attribute(2, "aria-keyshortcuts", "F10 Alt");
  menuButton(3, "File", "Alt+F");
  menu(4);
  item(5, "New", 10);
  item(6, "Save", 11, { disabled: true });
  b.create(7, "div");
  attribute(7, "class", "spar-menu-separator");
  attribute(7, "role", "separator");
  item(8, "Autosave", 12, { checked: true });
  b.insert(4, 5).insert(4, 6).insert(4, 7).insert(4, 8);
  menuButton(9, "Edit", "Alt+E");
  menu(10);
  item(11, "Copy", 13);
  b.insert(10, 11);
  b.insert(2, 3).insert(2, 4).insert(2, 9).insert(2, 10).insert(1, 2);
  const errors = await browserPage.evaluate(
    (bytes) =>
      (window as unknown as { app: { receive(frame: Uint8Array): unknown[] } }).app.receive(new Uint8Array(bytes)),
    [...b.frame()],
  );
  expect(errors).toEqual([]);
}

const file = (browserPage: Page) => browserPage.getByRole("button", { name: "File" });
const fileMenu = (browserPage: Page) => browserPage.locator("#root [role=menu]").first();
const editMenu = (browserPage: Page) => browserPage.locator("#root [role=menu]").last();
const focused = (browserPage: Page) =>
  browserPage.evaluate(() => document.activeElement?.id || document.activeElement?.textContent);

test("a click opens a menu below its button, and choosing an item sends it and closes the menu", async ({
  page: browserPage,
}) => {
  await withMenuBar(browserPage);
  await expect(fileMenu(browserPage)).toBeHidden();
  await file(browserPage).click();
  await expect(fileMenu(browserPage)).toBeVisible();
  await expect(file(browserPage)).toHaveAttribute("aria-expanded", "true");
  const button = await file(browserPage).boundingBox();
  const menu = await fileMenu(browserPage).boundingBox();
  expect(Math.round(menu?.y ?? 0)).toBe(Math.round((button?.y ?? 0) + (button?.height ?? 0)));
  expect(Math.round(menu?.x ?? 0)).toBe(Math.round(button?.x ?? 0));

  // A disabled item does nothing, and the menu stays open.
  // Playwright waits for a disabled control to become enabled; a user can click it anyway.
  await browserPage.getByRole("menuitem", { name: "Save" }).click({ force: true });
  await expect(fileMenu(browserPage)).toBeVisible();
  expect(await heard(browserPage)).toEqual([]);

  await browserPage.getByRole("menuitem", { name: "New" }).click();
  await expect(fileMenu(browserPage)).toBeHidden();
  await expect(file(browserPage)).toHaveAttribute("aria-expanded", "false");
  expect(await heard(browserPage)).toEqual([10]);
});

test("a click outside closes the open menu", async ({ page: browserPage }) => {
  await withMenuBar(browserPage);
  await file(browserPage).click();
  await expect(fileMenu(browserPage)).toBeVisible();
  await browserPage.mouse.click(400, 400);
  await expect(fileMenu(browserPage)).toBeHidden();
  await expect(file(browserPage)).toHaveAttribute("aria-expanded", "false");
  expect(await heard(browserPage)).toEqual([]);
});

test("the keyboard moves into the bar, through menus and items, and back out", async ({ page: browserPage }) => {
  await withMenuBar(browserPage);
  await browserPage.locator("#outside").focus();

  // F10 moves into the bar; the arrows move along it and open a menu.
  await browserPage.keyboard.press("F10");
  expect(await focused(browserPage)).toBe("File");
  await browserPage.keyboard.press("ArrowRight");
  expect(await focused(browserPage)).toBe("Edit");
  await browserPage.keyboard.press("ArrowLeft");
  await browserPage.keyboard.press("ArrowDown");
  await expect(fileMenu(browserPage)).toBeVisible();
  expect(await focused(browserPage)).toBe("New");

  // Down skips the disabled item and the separator; Up, Home and End move as expected.
  await browserPage.keyboard.press("ArrowDown");
  expect(await focused(browserPage)).toBe("Autosave");
  await browserPage.keyboard.press("ArrowDown");
  expect(await focused(browserPage)).toBe("New");
  await browserPage.keyboard.press("End");
  expect(await focused(browserPage)).toBe("Autosave");
  await browserPage.keyboard.press("Home");
  expect(await focused(browserPage)).toBe("New");

  // Type-ahead finds an item by its first letter.
  await browserPage.keyboard.press("a");
  expect(await focused(browserPage)).toBe("Autosave");

  // Escape closes the menu onto its button; another leaves the bar for where the focus was.
  await browserPage.keyboard.press("Escape");
  await expect(fileMenu(browserPage)).toBeHidden();
  expect(await focused(browserPage)).toBe("File");
  await browserPage.keyboard.press("Escape");
  expect(await focused(browserPage)).toBe("outside");
  expect(await heard(browserPage)).toEqual([]);
});

test("choosing from the bar gives the focus back to where it was before the bar", async ({ page: browserPage }) => {
  await withMenuBar(browserPage);
  await browserPage.locator("#outside").focus();
  await browserPage.keyboard.press("F10");
  await browserPage.keyboard.press("Enter");
  await expect(fileMenu(browserPage)).toBeVisible();
  // Right moves to the next menu, open.
  await browserPage.keyboard.press("ArrowRight");
  await expect(fileMenu(browserPage)).toBeHidden();
  await expect(editMenu(browserPage)).toBeVisible();
  expect(await focused(browserPage)).toBe("Copy");
  await browserPage.keyboard.press("Enter");
  await expect(editMenu(browserPage)).toBeHidden();
  expect(await heard(browserPage)).toEqual([13]);
  // Copy acts on the field the user was in, not on the menu.
  expect(await focused(browserPage)).toBe("outside");
});

test("Alt and a menu's letter opens it; Alt alone moves into the bar", async ({ page: browserPage }) => {
  await withMenuBar(browserPage);
  await browserPage.locator("#outside").focus();
  await browserPage.keyboard.press("Alt+f");
  await expect(fileMenu(browserPage)).toBeVisible();
  expect(await focused(browserPage)).toBe("New");
  await browserPage.keyboard.press("Escape");
  await browserPage.keyboard.press("Escape");
  expect(await focused(browserPage)).toBe("outside");
  await browserPage.keyboard.press("Alt");
  expect(await focused(browserPage)).toBe("File");
});

test("hovering another of the bar's buttons, with a menu open, opens that menu", async ({ page: browserPage }) => {
  await withMenuBar(browserPage);
  await file(browserPage).click();
  await browserPage.getByRole("button", { name: "Edit" }).hover();
  await expect(editMenu(browserPage)).toBeVisible();
  await expect(fileMenu(browserPage)).toBeHidden();
});
