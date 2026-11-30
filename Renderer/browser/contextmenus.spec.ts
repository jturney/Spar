import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";
import { fixture, openRenderer } from "./harness.ts";

/**
 * Context menus in real engines: the renderer opens a view's menu at the pointer, or at the
 * focused element from the keyboard, and Swift hears only the choices.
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

function heard(browserPage: Page): Promise<number[]> {
  return browserPage.evaluate(() =>
    (window as unknown as { sent: { t: string; h?: number }[] }).sent
      .filter((message) => message.t === "event")
      .map((message) => message.h ?? 0),
  );
}

/**
 * A view with a context menu: an anchor holding a 200 by 60 area `Row` with a button inside it
 * and a text field, then a menu of Rename (handler 10), Archive (disabled), a separator and a
 * destructive Delete (handler 11); and a plain button outside the anchor.
 */
async function withContextMenu(browserPage: Page): Promise<void> {
  await open(browserPage);
  const b = new FrameBuilder();
  const attribute = (node: number, key: string, value: string) => b.prop(node, key, b.str(value));
  const item = (node: number, title: string, handler: number, classes = "spar-menu-item", disabled = false) => {
    b.create(node, "button").text(node + 100, title).insert(node, node + 100);
    attribute(node, "class", classes);
    attribute(node, "type", "button");
    attribute(node, "role", "menuitem");
    if (disabled) {
      attribute(node, "aria-disabled", "true");
    }
    b.listen(node, "click", handler);
  };
  b.create(2, "div");
  attribute(2, "class", "spar-contextmenu-anchor");
  attribute(2, "data-spar-contextmenu", "");
  b.create(3, "div");
  attribute(3, "id", "area");
  b.create(4, "button").text(104, "Row").insert(4, 104);
  attribute(4, "type", "button");
  attribute(4, "id", "row");
  b.create(5, "input");
  attribute(5, "type", "text");
  attribute(5, "id", "field");
  b.insert(3, 4).insert(3, 5);
  b.create(6, "div");
  attribute(6, "class", "spar-menu");
  attribute(6, "role", "menu");
  attribute(6, "popover", "auto");
  item(7, "Rename", 10);
  item(8, "Archive", 12, "spar-menu-item", true);
  b.create(9, "div");
  attribute(9, "class", "spar-menu-separator");
  attribute(9, "role", "separator");
  item(10, "Delete", 11, "spar-menu-item spar-menu-item-destructive");
  b.insert(6, 7).insert(6, 8).insert(6, 9).insert(6, 10);
  b.insert(2, 3).insert(2, 6).insert(1, 2);
  b.create(11, "button").text(111, "Plain").insert(11, 111);
  attribute(11, "type", "button");
  attribute(11, "id", "plain");
  b.insert(1, 11);
  const errors = await browserPage.evaluate(
    (bytes) =>
      (window as unknown as { app: { receive(frame: Uint8Array): unknown[] } }).app.receive(new Uint8Array(bytes)),
    [...b.frame()],
  );
  expect(errors).toEqual([]);
  await browserPage.addStyleTag({ content: "#area { width: 240px; height: 80px; background: var(--spar-color-surface); }" });
}

const menu = (browserPage: Page) => browserPage.locator("#root [role=menu]");
const focused = (browserPage: Page) =>
  browserPage.evaluate(() => document.activeElement?.id || document.activeElement?.textContent);

/** Counts `contextmenu` events whose default was prevented by the time they reached the window. */
async function watchDefaults(browserPage: Page): Promise<void> {
  await browserPage.evaluate(() => {
    const seen: boolean[] = [];
    (window as unknown as { prevented: boolean[] }).prevented = seen;
    window.addEventListener("contextmenu", (event) => seen.push(event.defaultPrevented));
  });
}

/**
 * A point of the area, relative to it, that is the area itself rather than its row or field. The
 * controls' widths follow the platform's fonts (on Linux the field wraps below the button), and a
 * right click on editable text rightly keeps the system's menu, so a fixed point isn't safe.
 */
async function emptySpot(browserPage: Page): Promise<{ x: number; y: number }> {
  return browserPage.evaluate(() => {
    const area = document.getElementById("area")!;
    const box = area.getBoundingClientRect();
    for (let y = Math.floor(box.height) - 4; y >= 4; y -= 4) {
      for (let x = Math.floor(box.width) - 4; x >= 4; x -= 4) {
        if (document.elementFromPoint(box.left + x, box.top + y) === area) {
          return { x, y };
        }
      }
    }
    throw new Error("the area has no empty spot");
  });
}

const prevented = (browserPage: Page) =>
  browserPage.evaluate(() => (window as unknown as { prevented: boolean[] }).prevented);

test("a right click opens the menu at the pointer, prevents the native one, and focuses the menu", async ({
  page: browserPage,
}) => {
  await withContextMenu(browserPage);
  await watchDefaults(browserPage);
  await expect(menu(browserPage)).toBeHidden();
  const spot = await emptySpot(browserPage);
  await browserPage.locator("#area").click({ button: "right", position: spot });
  await expect(menu(browserPage)).toBeVisible();
  const area = await browserPage.locator("#area").boundingBox();
  const box = await menu(browserPage).boundingBox();
  expect(Math.round(box?.x ?? 0)).toBe(Math.round((area?.x ?? 0) + spot.x));
  expect(Math.round(box?.y ?? 0)).toBe(Math.round((area?.y ?? 0) + spot.y));
  expect(await prevented(browserPage)).toEqual([true]);
  // The menu holds the focus, with no item highlighted, so Down chooses the first.
  expect(await browserPage.evaluate(() => document.activeElement?.getAttribute("role"))).toBe("menu");
  await browserPage.keyboard.press("ArrowDown");
  expect(await focused(browserPage)).toBe("Rename");
});

test("the plain content outside any anchor keeps the browser's menu", async ({ page: browserPage }) => {
  await withContextMenu(browserPage);
  await watchDefaults(browserPage);
  await browserPage.locator("#plain").click({ button: "right" });
  await expect(menu(browserPage)).toBeHidden();
  expect(await prevented(browserPage)).toEqual([false]);
});

test("a text field keeps the editing menu, even inside the anchor", async ({ page: browserPage }) => {
  await withContextMenu(browserPage);
  await watchDefaults(browserPage);
  await browserPage.locator("#field").click({ button: "right" });
  await expect(menu(browserPage)).toBeHidden();
  expect(await prevented(browserPage)).toEqual([false]);
});

test("near the right and bottom edges the menu flips and stays inside the window", async ({ page: browserPage }) => {
  await browserPage.setViewportSize({ width: 400, height: 300 });
  await withContextMenu(browserPage);
  await browserPage.evaluate(() => {
    const area = document.getElementById("area") as HTMLElement;
    area.style.position = "fixed";
    area.style.left = "0";
    area.style.top = "0";
    area.style.width = "400px";
    area.style.height = "300px";
  });
  await browserPage.mouse.click(390, 290, { button: "right" });
  await expect(menu(browserPage)).toBeVisible();
  const box = await menu(browserPage).boundingBox();
  expect(box).not.toBeNull();
  expect((box?.x ?? 0) + (box?.width ?? 0)).toBeLessThanOrEqual(400);
  expect((box?.y ?? 0) + (box?.height ?? 0)).toBeLessThanOrEqual(291);
  expect(box?.y ?? 0).toBeGreaterThanOrEqual(0);
  // It opened above the pointer: its bottom edge is at the pointer.
  expect(Math.round((box?.y ?? 0) + (box?.height ?? 0))).toBe(290);
});

test("a menu taller than the room scrolls under the shared maximum height", async ({ page: browserPage }) => {
  await browserPage.setViewportSize({ width: 400, height: 120 });
  await withContextMenu(browserPage);
  await browserPage.locator("#area").click({ button: "right", position: await emptySpot(browserPage) });
  await expect(menu(browserPage)).toBeVisible();
  const box = await menu(browserPage).boundingBox();
  expect((box?.y ?? 0) + (box?.height ?? 0)).toBeLessThanOrEqual(120);
  expect(await menu(browserPage).evaluate((element) => element.scrollHeight > element.clientHeight)).toBe(true);
});

for (const [name, press] of [
  ["Shift+F10", "Shift+F10"],
  ["the Menu key", "ContextMenu"],
] as const) {
  test(`${name} opens the focused element's menu below it with the first item focused, once`, async ({
    page: browserPage,
  }) => {
    await withContextMenu(browserPage);
    await browserPage.locator("#row").focus();
    await browserPage.keyboard.press(press);
    await expect(menu(browserPage)).toBeVisible();
    expect(await focused(browserPage)).toBe("Rename");
    const row = await browserPage.locator("#row").boundingBox();
    const box = await menu(browserPage).boundingBox();
    expect(Math.round(box?.x ?? 0)).toBe(Math.round(row?.x ?? 0));
    expect(Math.round(box?.y ?? 0)).toBe(Math.round((row?.y ?? 0) + (row?.height ?? 0)));
    // Still the one menu, and it stays open: the browser's own follow-up event did nothing.
    await browserPage.waitForTimeout(100);
    await expect(menu(browserPage)).toBeVisible();
    expect(await focused(browserPage)).toBe("Rename");
  });
}

test("Escape closes the menu and returns the focus to what had it", async ({ page: browserPage }) => {
  await withContextMenu(browserPage);
  await browserPage.locator("#row").focus();
  await browserPage.keyboard.press("Shift+F10");
  await expect(menu(browserPage)).toBeVisible();
  await browserPage.keyboard.press("Escape");
  await expect(menu(browserPage)).toBeHidden();
  expect(await focused(browserPage)).toBe("row");
  expect(await heard(browserPage)).toEqual([]);
});

test("choosing an item sends its click, closes the menu and returns the focus", async ({ page: browserPage }) => {
  await withContextMenu(browserPage);
  await browserPage.locator("#row").focus();
  await browserPage.locator("#area").click({ button: "right", position: await emptySpot(browserPage) });
  await expect(menu(browserPage)).toBeVisible();
  // A disabled item does nothing and the menu stays open.
  await browserPage.getByRole("menuitem", { name: "Archive" }).click({ force: true });
  await expect(menu(browserPage)).toBeVisible();
  await browserPage.getByRole("menuitem", { name: "Delete" }).click();
  await expect(menu(browserPage)).toBeHidden();
  expect(await heard(browserPage)).toEqual([11]);
  expect(await focused(browserPage)).toBe("row");
});

test("a right click on another anchor spot moves the menu, and a click outside closes it", async ({
  page: browserPage,
}) => {
  await withContextMenu(browserPage);
  await browserPage.locator("#area").click({ button: "right", position: { x: 20, y: 20 } });
  await expect(menu(browserPage)).toBeVisible();
  await browserPage.locator("#area").click({ button: "right", position: { x: 230, y: 5 } });
  const area = await browserPage.locator("#area").boundingBox();
  // The first menu is replaced, not left beside it: wait for the new one's place.
  await expect
    .poll(async () => Math.round((await menu(browserPage).boundingBox())?.x ?? 0))
    .toBe(Math.round((area?.x ?? 0) + 230));
  await expect(menu(browserPage)).toBeVisible();
  await browserPage.mouse.click(600, 400);
  await expect(menu(browserPage)).toBeHidden();
});

test("the menu shows above a modal dialog that holds its anchor", async ({ page: browserPage }) => {
  await withContextMenu(browserPage);
  const inDialog = (page: Page) => page.locator("#modal [role=menu]");
  await browserPage.evaluate(() => {
    const dialog = document.createElement("dialog");
    dialog.id = "modal";
    const root = document.getElementById("root") as HTMLElement;
    root.append(dialog);
    dialog.append(root.firstElementChild as Element);
    dialog.showModal();
  });
  await browserPage.locator("#area").click({ button: "right", position: { x: 20, y: 20 } });
  await expect(inDialog(browserPage)).toBeVisible();
  const top = await inDialog(browserPage).evaluate((element) => {
    const box = element.getBoundingClientRect();
    const hit = document.elementFromPoint(box.left + 10, box.top + 10);
    return element.contains(hit);
  });
  expect(top).toBe(true);
  await browserPage.keyboard.press("ArrowDown");
  await browserPage.keyboard.press("Enter");
  await expect(inDialog(browserPage)).toBeHidden();
  expect(await heard(browserPage)).toEqual([10]);
  expect(await browserPage.evaluate(() => (document.getElementById("modal") as HTMLDialogElement).open)).toBe(true);
});

/**
 * The menu over real Spar content, from `Tests/VisualFixtures/contextmenu.bin`: a card with a
 * context menu, plain text and a text field. The right click lands in the card's right half, so
 * the menu covers only blank space and the plain text and the field stay in view.
 */
for (const scheme of ["light", "dark"] as const) {
  test.describe(`context menu, ${scheme}`, () => {
    test.use({ colorScheme: scheme, viewport: { width: 420, height: 400 } });

    test.beforeEach(async ({ page }) => {
      await openRenderer(page);
      const errors = await page.evaluate((bytes) => {
        const root = document.getElementById("root") as HTMLElement;
        const Renderer = (window as unknown as {
          SparRenderer: new (options: object) => { receive(frame: Uint8Array): unknown[] };
        }).SparRenderer;
        return new Renderer({ root, send: () => {} }).receive(new Uint8Array(bytes));
      }, [...fixture("VisualFixtures/contextmenu.bin")]);
      expect(errors).toEqual([]);
      await page.evaluate(() => document.fonts.ready);
      await page.mouse.click(250, 58, { button: "right" });
      await expect(page.getByRole("menu")).toBeVisible();
      await page.mouse.move(410, 390);
    });

    // As a right click leaves it: the menu holds the focus and no item is highlighted.
    test("opened by a right click, nothing highlighted", async ({ page }) => {
      await expect(page).toHaveScreenshot(`contextmenu-${scheme}.png`);
    });

    // After End, to show the destructive item as the focused one: its own fill, not the accent.
    test("the destructive item highlighted from the keyboard", async ({ page }) => {
      await page.keyboard.press("End");
      await expect(page.getByRole("menuitem", { name: "Delete" })).toBeFocused();
      await expect(page).toHaveScreenshot(`contextmenu-destructive-${scheme}.png`);
    });
  });
}
