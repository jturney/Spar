import { expect, type Locator, type Page, test } from "@playwright/test";
import { emulatePlatform, openExample } from "./harness.ts";

/**
 * Runs the Wasm examples, built by `npm run example -- <Product>` into
 * `.build/examples/<Product>/web/`, and drives them like a user.
 */

const open = openExample;

// The examples' shortcuts are tested as on a Mac, whatever the runner; the test after Command-Return
// checks Ctrl elsewhere.
test.beforeEach(async ({ page }) => {
  await emulatePlatform(page, "MacIntel");
});

test("Counter: each click increments the count", async ({ page }) => {
  const problems = await open(page, "Counter", "Count: 0");
  const button = page.getByRole("button", { name: "Increment" });
  for (let count = 1; count <= 5; count++) {
    await button.click();
    await expect(page.getByText(`Count: ${count}`)).toBeVisible();
  }
  expect(problems).toEqual([]);
});

test("Counter: its images load from the assets folder beside the page, at the size in their headers", async ({ page }) => {
  const problems = await open(page, "Counter", "Count: 0");
  const mark = page.getByRole("img", { name: "Concentric teal rings" });
  await expect(mark).toHaveAttribute("src", "assets/counter-mark.png");
  // A 96 pixel picture at 2x: 48 CSS pixels, known from the header before it decodes.
  await expect(mark).toHaveAttribute("width", "48");
  await expect(mark).toHaveAttribute("height", "48");
  const divider = page.locator("img[role=presentation]");
  await expect(divider).toHaveAttribute("src", "assets/counter-divider.svg");
  await expect(divider).toHaveAttribute("width", "120");
  await expect(divider).toHaveAttribute("height", "8");
  const loaded = await page.evaluate(() =>
    Promise.all(
      [...document.images].map(async (image) => {
        await image.decode();
        return [image.naturalWidth, image.naturalHeight, image.currentSrc.endsWith(image.getAttribute("src") ?? "?")];
      }),
    ),
  );
  expect(loaded).toEqual([[96, 96, true], [120, 8, true]]);
  await page.getByRole("button", { name: "Increment" }).click();
  await expect(page.getByText("Count: 1")).toBeVisible();
  expect(problems).toEqual([]);
});

test("Counter: the graph inspector opens with its shortcut and counts each view's re-renders", async ({ page }) => {
  const problems = await open(page, "Counter", "Count: 0");
  await page.keyboard.press("Control+Alt+Meta+KeyI");
  const panel = page.getByRole("complementary", { name: "Graph inspector" });
  await expect(panel).toBeVisible();
  const increment = page.getByRole("button", { name: "Increment" });
  for (let count = 0; count < 3; count++) {
    await increment.click();
  }
  await expect(page.getByText("Count: 3")).toBeVisible();
  const first = panel.locator(".spar-devtools-count").first();
  await expect(first.locator(".spar-devtools-name")).toHaveText("Counter");
  await expect(first.locator(".spar-devtools-number")).toHaveText("3");
  await panel.getByRole("treeitem", { name: /^▾?Counter/ }).click();
  const details = panel.locator(".spar-devtools-details");
  await expect(details).toContainText("@State count changed");
  await expect(details).toContainText("@State Counter.count");
  await expect(panel.locator(".spar-devtools-log li").first()).toContainText("Counter: @State count changed");

  await panel.getByRole("button", { name: "Reset counts" }).click();
  await expect(panel.locator(".spar-devtools-count")).toHaveCount(0);
  await panel.getByRole("button", { name: "Close the graph inspector" }).click();
  await expect(panel).toHaveCount(0);
  expect(problems).toEqual([]);
});

test("FormDemo: a PDF viewer shows the bytes Swift sent in a frame, moves to a page without sending them again, and lets them go", async ({
  page,
  browserName,
}) => {
  // Records the URLs the page makes and revokes, to say what it did, whichever engine it's in.
  await page.addInitScript(() => {
    const made: string[] = [];
    const revoked: string[] = [];
    const create = URL.createObjectURL.bind(URL);
    const revoke = URL.revokeObjectURL.bind(URL);
    URL.createObjectURL = (blob) => {
      const url = create(blob);
      made.push(url);
      return url;
    };
    URL.revokeObjectURL = (url) => {
      revoked.push(url);
      revoke(url);
    };
    Object.assign(window, { madeURLs: made, revokedURLs: revoked });
  });
  const problems = await open(page, "FormDemo", "Profile");
  const viewer = page.locator(".spar-pdf");
  await expect(viewer).toHaveCount(0);
  await page.getByRole("button", { name: "Show the document" }).click();
  const frame = viewer.locator("iframe");
  await expect(frame).toHaveCount(1);
  await expect(frame).toHaveAttribute("src", /^blob:https:\/\/spar\.test\/[0-9a-f-]+#page=1$/);
  const url = ((await frame.getAttribute("src")) ?? "").replace(/#.*$/, "");

  // The page can read what it made the URL from: the document Swift sent, typed as a PDF.
  const read = (address: string) =>
    page.evaluate(async (blobURL) => {
      const blob = await (await fetch(blobURL)).blob();
      return { type: blob.type, size: blob.size, text: await blob.text() };
    }, address);
  const document = await read(url);
  expect(document.type).toBe("application/pdf");
  expect(document.text.startsWith("%PDF-1.4\n")).toBe(true);
  expect(document.text.endsWith("%%EOF\n")).toBe(true);
  expect(document.text).toContain("/Count 2");

  // The frame fills the element, which fills the space it was offered.
  const box = await viewer.boundingBox();
  const inner = await frame.boundingBox();
  expect(box?.height).toBe(240);
  expect(inner).toEqual(box);

  // A page change moves the frame to another page of the same blob.
  await page.getByRole("button", { name: "Next page" }).click();
  await expect(page.getByText("Page 2", { exact: true })).toBeVisible();
  await expect(viewer.locator("iframe")).toHaveAttribute("src", `${url}#page=2`);
  await expect(viewer.locator("iframe")).toHaveCount(1);
  expect((await read(url)).size).toBe(document.size);
  expect(await page.evaluate(() => (window as unknown as { madeURLs: string[] }).madeURLs)).toEqual([url]);

  // Hiding the viewer removes the element, and the page lets the URL go.
  await page.getByRole("button", { name: "Hide the document" }).click();
  await expect(viewer).toHaveCount(0);
  expect(problems).toEqual([]);
  expect(await page.evaluate(() => (window as unknown as { revokedURLs: string[] }).revokedURLs)).toEqual([url]);
  if (browserName === "chromium") {
    // WebKit keeps answering for a URL a frame has shown after it is revoked, so only Chromium is
    // asked; its own failed fetch is logged, so it comes after the check of the problems above.
    await expect(page.evaluate(async (blobURL) => fetch(blobURL).then(() => "read", () => "revoked"), url)).resolves.toBe("revoked");
  }
});

test("FormDemo: the toggle shows and hides its content", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const toggle = page.getByRole("switch", { name: "Subscribe to updates" });
  const detail = page.getByText("You'll get a summary every month.");
  await expect(toggle).toHaveAttribute("aria-checked", "false");
  await expect(detail).toHaveCount(0);
  await toggle.click();
  await expect(toggle).toHaveAttribute("aria-checked", "true");
  await expect(detail).toBeVisible();
  await toggle.click();
  await expect(detail).toHaveCount(0);
  expect(problems).toEqual([]);
});

test("FormDemo: items are added and removed in order", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const add = page.getByRole("button", { name: "Add item" });
  await add.click();
  await add.click();
  await add.click();
  await expect(page.getByText(/^Item \d$/)).toHaveText(["Item 1", "Item 2", "Item 3"]);
  await page.getByRole("button", { name: "Remove first" }).click();
  await expect(page.getByText(/^Item \d$/)).toHaveText(["Item 2", "Item 3"]);
  expect(problems).toEqual([]);
});

test("FormDemo: list changes animate, and a removed item stays until its exit ends", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const add = page.getByRole("button", { name: "Add item" });
  for (let count = 0; count < 3; count++) {
    await add.click();
  }
  const items = page.getByText(/^Item \d$/);
  await expect(items).toHaveText(["Item 1", "Item 2", "Item 3"]);

  await page.getByRole("button", { name: "Move last to top" }).click();
  await expect(items).toHaveText(["Item 3", "Item 1", "Item 2"]);
  // The rows that moved slide there: the page has animations running or just run.
  const animated = await page.evaluate(() => document.getAnimations().length);
  expect(animated).toBeGreaterThan(0);

  await page.getByRole("button", { name: "Remove first" }).click();
  const leaving = page.getByText("Item 3", { exact: true });
  await expect(leaving).toHaveAttribute("aria-hidden", "true");
  await expect(leaving).toHaveCount(0);
  await expect(items).toHaveText(["Item 1", "Item 2"]);
  expect(problems).toEqual([]);
});

test("FormDemo: with reduced motion, list changes are immediate", async ({ page }) => {
  await page.emulateMedia({ reducedMotion: "reduce" });
  const problems = await open(page, "FormDemo", "Profile");
  const add = page.getByRole("button", { name: "Add item" });
  await add.click();
  await add.click();
  await page.getByRole("button", { name: "Move last to top" }).click();
  await expect(page.getByText(/^Item \d$/)).toHaveText(["Item 2", "Item 1"]);
  await page.getByRole("button", { name: "Remove first" }).click();
  await expect(page.getByText(/^Item \d$/)).toHaveText(["Item 1"]);
  const running = await page.evaluate(() =>
    document.getAnimations().filter((animation) => !(animation instanceof CSSTransition)).length);
  expect(running).toBe(0);
  expect(problems).toEqual([]);
});

test("FormDemo: fast typing keeps every character and the cursor", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const field = page.getByRole("textbox", { name: "Name" });
  const text = "Ada Lovelace, 1815-1852: the first program!";
  // No delay between keys, so edits arrive faster than Swift answers them.
  await field.pressSequentially(text, { delay: 0 });
  await expect(page.getByText(`Hello, ${text}!`)).toBeVisible();
  await expect(field).toHaveValue(text);
  const selection = await field.evaluate((input: HTMLInputElement) => [
    input.selectionStart,
    input.selectionEnd,
  ]);
  expect(selection).toEqual([text.length, text.length]);

  // Editing in the middle keeps the cursor where the edit was.
  await field.evaluate((input: HTMLInputElement) => input.setSelectionRange(3, 3));
  await field.pressSequentially(" King", { delay: 0 });
  const edited = `Ada King${text.slice(3)}`;
  await expect(page.getByText(`Hello, ${edited}!`)).toBeVisible();
  await expect(field).toHaveValue(edited);
  expect(await field.evaluate((input: HTMLInputElement) => input.selectionStart)).toBe(8);
  expect(problems).toEqual([]);
});

test("FormDemo: focus starts in the name field, and the keyboard reaches and works every control", async ({
  page,
  browserName,
}) => {
  const problems = await open(page, "FormDemo", "Profile");
  await expect(page.getByRole("textbox", { name: "Name" })).toBeFocused();

  // Safari's setting, which WebKit follows on macOS, skips buttons on Tab unless Option is held.
  const tab = browserName === "webkit" && process.platform === "darwin" ? "Alt+Tab" : "Tab";
  const focusedLabel = () =>
    page.evaluate(() => {
      const element = document.activeElement as HTMLElement | null;
      return element?.getAttribute("aria-label") ?? element?.innerText ?? "";
    });
  const order = [await focusedLabel()];
  for (let step = 0; step < 4; step++) {
    await page.keyboard.press(tab);
    order.push(await focusedLabel());
  }
  expect(order).toEqual(["Name", "Monthly budget", "Subscribe to updates", "Add item", "Remove first"]);

  await page.keyboard.press(`Shift+${tab}`);
  await page.keyboard.press(`Shift+${tab}`);
  await page.keyboard.press("Space");
  await expect(page.getByRole("switch")).toHaveAttribute("aria-checked", "true");
  await page.keyboard.press(tab);
  await page.keyboard.press("Enter");
  await expect(page.getByText("Item 1", { exact: true })).toBeVisible();
  expect(problems).toEqual([]);
});

test("FormDemo: Command-Return adds an item, even from a field, which keeps plain Return", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const name = page.getByRole("textbox", { name: "Name" });
  await expect(name).toBeFocused();
  await page.keyboard.press("Enter");
  await expect(page.getByText(/^Item \d$/)).toHaveCount(0);
  await page.keyboard.press("Meta+Enter");
  await expect(page.getByText("Item 1", { exact: true })).toBeVisible();
  await name.blur();
  await page.keyboard.press("Meta+Enter");
  await expect(page.getByText("Item 2", { exact: true })).toBeVisible();
  expect(problems).toEqual([]);
});

test("FormDemo: off Apple's platforms, the same shortcut is Ctrl-Return", async ({ page }) => {
  await emulatePlatform(page, "Linux x86_64");
  const problems = await open(page, "FormDemo", "Profile");
  await page.getByRole("textbox", { name: "Name" }).blur();
  await page.keyboard.press("Meta+Enter");
  await expect(page.getByText(/^Item \d$/)).toHaveCount(0);
  await page.keyboard.press("Control+Enter");
  await expect(page.getByText("Item 1", { exact: true })).toBeVisible();
  expect(problems).toEqual([]);
});

/** Where the focus is: inside the open dialog, on the page behind it, or nowhere. */
function focusPlace(page: Page): Promise<string> {
  return page.evaluate(() => {
    const active = document.activeElement;
    if (active === null || active === document.body) {
      return "nowhere";
    }
    const label = active.getAttribute("aria-label") ?? (active as HTMLElement).innerText;
    return active.closest("dialog[open]") ? `dialog: ${label}` : `page: ${label}`;
  });
}

test("FormDemo: a sheet takes the focus, keeps everything behind it out of reach, and gives the focus back", async ({
  page,
  browserName,
}) => {
  const problems = await open(page, "FormDemo", "Profile");
  const opener = page.getByRole("button", { name: "Edit name…" });
  await opener.click();
  const sheet = page.getByRole("dialog");
  await expect(sheet).toBeVisible();
  expect(await focusPlace(page)).toBe("dialog: Name");

  // Tab never reaches the page behind the sheet.
  const tab = browserName === "webkit" && process.platform === "darwin" ? "Alt+Tab" : "Tab";
  for (let step = 0; step < 6; step++) {
    await page.keyboard.press(tab);
    expect(await focusPlace(page)).not.toMatch(/^page/);
  }

  // The page behind is inert: to the mouse, to assistive technology, and to its shortcuts.
  const add = page.getByRole("button", { name: "Add item", includeHidden: true });
  const box = await add.boundingBox();
  expect(box).not.toBeNull();
  await page.mouse.click((box?.x ?? 0) + 4, (box?.y ?? 0) + 4);
  await page.keyboard.press("Meta+Enter");
  await expect(page.getByText(/^Item \d$/)).toHaveCount(0);
  // Inert elements can't take the focus, in either engine.
  expect(await add.evaluate((button: HTMLElement) => (button.focus(), document.activeElement === button))).toBe(false);
  if (browserName === "chromium") {
    // Playwright's own accessibility model ignores a modal dialog's inertness, so ask Chromium.
    const cdp = await page.context().newCDPSession(page);
    const { nodes } = await cdp.send("Accessibility.getFullAXTree");
    const named = (name: string) =>
      nodes.filter((node) => !node.ignored && node.name?.value === name).length;
    expect(named("Save")).toBeGreaterThan(0);
    expect(named("Add item")).toBe(0);
  }

  await page.keyboard.press("Escape");
  await expect(sheet).toHaveCount(0);
  await expect(opener).toBeFocused();
  expect(problems).toEqual([]);
});

test("FormDemo: unsaved changes hold the sheet open against Escape", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  await page.getByRole("button", { name: "Edit name…" }).click();
  const sheet = page.getByRole("dialog");
  await sheet.getByRole("textbox", { name: "Name" }).fill("Grace");
  // Chromium closes a dialog on a second Escape unless the renderer stops the key itself.
  for (let press = 0; press < 3; press++) {
    await page.keyboard.press("Escape");
  }
  await expect(sheet).toBeVisible();
  await sheet.getByRole("button", { name: "Save" }).click();
  await expect(sheet).toHaveCount(0);
  await expect(page.getByText("Hello, Grace!")).toBeVisible();

  await page.getByRole("button", { name: "Edit name…" }).click();
  await expect(sheet.getByRole("textbox", { name: "Name" })).toHaveValue("Grace");
  await sheet.getByRole("textbox", { name: "Name" }).fill("Ada");
  await sheet.getByRole("button", { name: "Cancel" }).click();
  await expect(sheet).toHaveCount(0);
  await expect(page.getByText("Hello, Grace!")).toBeVisible();
  expect(problems).toEqual([]);
});

test("FormDemo: a confirmation dialog defaults to Cancel, and Escape cancels it", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const add = page.getByRole("button", { name: "Add item" });
  await add.click();
  await add.click();
  const opener = page.getByRole("button", { name: "Clear items…" });
  await opener.click();
  const dialog = page.getByRole("alertdialog", { name: "Remove all items?" });
  await expect(dialog).toBeVisible();
  await expect(dialog.getByText("The list starts over from empty.")).toBeVisible();
  expect(await focusPlace(page)).toBe("dialog: Cancel");

  await page.keyboard.press("Escape");
  await expect(dialog).toHaveCount(0);
  await expect(opener).toBeFocused();
  await expect(page.getByText(/^Item \d$/)).toHaveCount(2);

  await opener.click();
  await dialog.getByRole("button", { name: "Remove All" }).click();
  await expect(dialog).toHaveCount(0);
  await expect(page.getByText(/^Item \d$/)).toHaveCount(0);
  expect(problems).toEqual([]);
});

test("Atlas: links push screens, and the browser's buttons move back and forward through them", async ({ page }) => {
  const problems = await open(page, "Atlas", "Choose a city");
  await expect(page).toHaveTitle("Atlas");
  await page.getByRole("button", { name: "Kyoto" }).click();
  await expect(page.getByText("Visited 0 times")).toBeVisible();
  await expect(page).toHaveTitle("Kyoto");
  expect(new URL(page.url()).hash).toContain("Kyoto");

  await page.getByRole("button", { name: "Visit" }).click();
  await page.getByRole("button", { name: "Visit" }).click();
  await page.getByRole("button", { name: "Notes" }).click();
  await expect(page.getByText("Notes on Kyoto")).toBeVisible();
  await expect(page).toHaveTitle("Notes on Kyoto");

  await page.goBack();
  await expect(page.getByText("Visited 2 times"), "still on the path, so kept").toBeVisible();
  await page.goBack();
  await expect(page.getByText("Choose a city", { exact: true })).toBeVisible();
  await expect(page).toHaveTitle("Atlas");
  await page.goForward();
  await expect(page.getByText("Visited 0 times"), "it left the path, so it starts again").toBeVisible();
  expect(problems).toEqual([]);
});

test("Atlas: a deep link opens its screen, and reloading keeps it", async ({ page, context }) => {
  const problems = await open(page, "Atlas", "Choose a city");
  await page.getByRole("button", { name: "Quito" }).click();
  await page.getByRole("button", { name: "Notes" }).click();
  await expect(page.getByText("Notes on Quito")).toBeVisible();
  const link = new URL(page.url()).hash;

  const fresh = await context.newPage();
  const freshProblems = await open(fresh, "Atlas", "Notes on Quito", link);
  await expect(fresh).toHaveTitle("Notes on Quito");
  await fresh.reload();
  await expect(fresh.getByText("Notes on Quito")).toBeVisible();
  expect(problems).toEqual([]);
  expect(freshProblems).toEqual([]);
});

test("Atlas: the split view has a sidebar on the surface color beside an opaque detail", async ({ page }) => {
  const problems = await open(page, "Atlas", "Choose a city");
  const columns = await page.evaluate(() => {
    const read = (selector: string) => {
      const element = document.querySelector(selector) as HTMLElement;
      const rect = element.getBoundingClientRect();
      return { width: Math.round(rect.width), height: Math.round(rect.height), color: getComputedStyle(element).backgroundColor };
    };
    const tokens = getComputedStyle(document.documentElement);
    const probe = document.createElement("div");
    document.body.append(probe);
    const resolve = (token: string) => {
      probe.style.backgroundColor = tokens.getPropertyValue(token);
      return getComputedStyle(probe).backgroundColor;
    };
    return {
      sidebar: read(".spar-split-sidebar"),
      detail: read(".spar-split-detail"),
      surface: resolve("--spar-color-surface"),
      background: resolve("--spar-color-bg"),
      viewport: { width: innerWidth, height: innerHeight },
    };
  });
  expect(columns.sidebar.width).toBe(240);
  expect(columns.sidebar.color).toBe(columns.surface);
  expect(columns.detail.color).toBe(columns.background);
  expect(columns.detail.width).toBe(columns.viewport.width - 240);
  expect(columns.sidebar.height).toBe(columns.viewport.height);
  expect(problems).toEqual([]);
});

test("Atlas: a SizeReader's content follows the space it's given as the window resizes", async ({ page }) => {
  await page.setViewportSize({ width: 900, height: 600 });
  const problems = await open(page, "Atlas", "Choose a city");
  await page.getByRole("button", { name: "Lisbon" }).click();
  const width = () =>
    page.evaluate(() => {
      const reader = document.querySelector(".spar-measured") as HTMLElement;
      const style = getComputedStyle(reader);
      return Math.trunc(reader.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight));
    });
  await expect(page.getByText(`${await width()} points wide`)).toBeVisible();
  const before = await width();
  expect(before).toBeGreaterThanOrEqual(520);
  await expect(page.getByText("Wide: one row")).toBeVisible();

  await page.setViewportSize({ width: 700, height: 600 });
  await expect(page.getByText(`${before - 200} points wide`)).toBeVisible();
  expect(await width()).toBe(before - 200);
  await expect(page.getByText("Narrow: one column")).toBeVisible();
  expect(problems).toEqual([]);
});

test("Atlas: the layout overlay toggles with its shortcut, labels what's under the pointer, and never gets in the way", async ({
  page,
}) => {
  const problems = await open(page, "Atlas", "Choose a city");
  await page.getByRole("button", { name: "Kyoto" }).click();
  const overlay = page.locator(".spar-layout-overlay");
  await expect(overlay).toHaveCount(0);

  await page.keyboard.press("Control+Alt+Meta+KeyL");
  await expect(overlay).toHaveCount(1);
  await expect(overlay).toHaveAttribute("aria-hidden", "true");
  expect(await overlay.evaluate((element) => getComputedStyle(element).pointerEvents)).toBe("none");

  const visit = page.getByRole("button", { name: "Visit" });
  const box = await visit.boundingBox();
  await page.mouse.move((box?.x ?? 0) + 4, (box?.y ?? 0) + 4);
  const label = page.locator(".spar-layout-overlay-label");
  const offered = await visit.evaluate((button) => {
    const parent = button.parentElement as HTMLElement;
    const style = getComputedStyle(parent);
    const width = parent.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
    const height = parent.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
    return `${Math.round(width)}×${Math.round(height)}`;
  });
  await expect(label).toHaveText(
    `Button ${Math.round(box?.width ?? 0)}×${Math.round(box?.height ?? 0)} · offered ${offered} · fills —`,
  );

  // Clicks go through to the page.
  await visit.click();
  const visited = page.getByText("Visited once");
  await expect(visited).toBeVisible();

  // Text gives up width in a row that's too narrow, and the label says so.
  const textBox = await visited.boundingBox();
  await page.mouse.move((textBox?.x ?? 0) + 2, (textBox?.y ?? 0) + 2);
  await expect(label).toContainText("Text ");
  await expect(label).toHaveText(/ · compresses width$/);

  await page.keyboard.press("Control+Alt+Meta+KeyL");
  await expect(overlay).toHaveCount(0);
  expect(problems).toEqual([]);
});

test("Atlas: a city's screen shows a card from the Stamps extension, whose stamps reach the app", async ({ page }) => {
  const problems = await open(page, "Atlas", "Choose a city");
  await page.getByRole("button", { name: "Kyoto" }).click();
  const card = page.locator(".spar-extension");
  await expect(card).toContainText("Passport: Kyoto");
  await expect(page.getByText("Not stamped yet")).toBeVisible();
  // The slot is the 120 points its frame gives it, whatever the card shows.
  expect((await card.boundingBox())?.height).toBe(120);

  await card.getByRole("button", { name: "Stamp" }).click();
  await expect(card).toContainText("Stamped once");
  await expect(page.getByText("Stamped for Kyoto")).toBeVisible();
  expect(problems).toEqual([]);
});

/** A field's text, with its cursor marked `|`. */
async function withCaret(field: Locator): Promise<string> {
  return field.evaluate((input: HTMLInputElement) => {
    const caret = input.selectionStart ?? input.value.length;
    return `${input.value.slice(0, caret)}|${input.value.slice(caret)}`;
  });
}

async function placeCaret(field: Locator, index: number): Promise<void> {
  await field.evaluate((input: HTMLInputElement, at: number) => input.setSelectionRange(at, at), index);
}

test("FormDemo: a currency field formats as you type, and the cursor stays where you're typing", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Hello!");
  const field = page.getByLabel("Monthly savings");
  await field.click();
  await page.keyboard.type("12500");
  expect(await withCaret(field)).toBe("$12,500|");

  // Typing in the middle: a 9 after the 5.
  await placeCaret(field, 5);
  await page.keyboard.type("9");
  expect(await withCaret(field)).toBe("$125,9|00");

  // Deleting in the middle: the 9 again.
  await page.keyboard.press("Backspace");
  expect(await withCaret(field)).toBe("$12,5|00");

  // Backspace just after a grouping comma deletes the digit before it.
  await placeCaret(field, 4);
  await page.keyboard.press("Backspace");
  expect(await withCaret(field)).toBe("$1|,500");

  // Delete just before a comma deletes the digit after it.
  await placeCaret(field, 2);
  await page.keyboard.press("Delete");
  expect(await withCaret(field)).toBe("$1|00");

  // Decimals, at most two, and fast typing at the end.
  await placeCaret(field, 4);
  await page.keyboard.type(".2567890");
  expect(await withCaret(field)).toBe("$100.25|");
  await field.selectText();
  await page.keyboard.type("1234567.8", { delay: 0 });
  expect(await withCaret(field)).toBe("$1,234,567.8|");

  // Leaving the field shows the amount finished, with both cents.
  await page.keyboard.press("Tab");
  await expect(field).toHaveValue("$1,234,567.80");
  expect(problems).toEqual([]);
});

test("FormDemo: a file opens through the browser's chooser and is read a chunk at a time", async ({ page }) => {
  const problems = await openExample(page, "FormDemo", "Files");
  const notes = "Station log\nAlder Point, 12 degrees\nBasalt Gap, 9 degrees\n";
  const chooser = page.waitForEvent("filechooser");
  await page.getByRole("button", { name: "Open a text file…" }).click();
  const fileChooser = await chooser;
  expect(fileChooser.isMultiple()).toBe(false);
  await fileChooser.setFiles({ name: "log.txt", mimeType: "text/plain", buffer: Buffer.from(notes) });
  // 61 bytes, 16 at a time.
  await expect(page.getByText(`log.txt: ${notes.length} bytes in 4 chunks, starting "Station log"`)).toBeVisible();

  // Cancelling the chooser opens nothing.
  const again = page.waitForEvent("filechooser");
  await page.getByRole("button", { name: "Open a text file…" }).click();
  await (await again).setFiles([]);
  await expect(page.getByText("Nothing opened")).toBeVisible();
  expect(problems).toEqual([]);
});

test("FormDemo: a save is written a chunk at a time to the file the user picks", async ({ page }) => {
  // The browser's save picker, which a test can't answer, stands in for by one that records
  // each write.
  await page.addInitScript(() => {
    const record: { name?: string; writes: string[]; closed: boolean } = { writes: [], closed: false };
    (globalThis as { saved?: typeof record }).saved = record;
    (globalThis as { showSaveFilePicker?: unknown }).showSaveFilePicker = async (options: { suggestedName: string }) => {
      record.name = options.suggestedName;
      return {
        name: "Field notes.txt",
        createWritable: async () => ({
          write: async (data: Uint8Array) => {
            record.writes.push(new TextDecoder().decode(data));
          },
          close: async () => {
            record.closed = true;
          },
          abort: async () => {},
        }),
      };
    };
  });
  const problems = await openExample(page, "FormDemo", "Files");
  await page.getByRole("button", { name: "Save notes…" }).click();
  await expect(page.getByText("Saved Field notes.txt")).toBeVisible();
  const saved = await page.evaluate(() => (globalThis as unknown as { saved: unknown }).saved);
  expect(saved).toEqual({ name: "Notes.txt", writes: ["Notes\n", "One\n", "Two\n"], closed: true });
  expect(problems).toEqual([]);
});

test("FormDemo: without a save picker, a save is a download", async ({ page }) => {
  // As in Safari and Firefox, which have no save picker.
  await page.addInitScript(() => {
    delete (globalThis as { showSaveFilePicker?: unknown }).showSaveFilePicker;
  });
  const problems = await openExample(page, "FormDemo", "Files");
  const download = page.waitForEvent("download");
  await page.getByRole("button", { name: "Save notes…" }).click();
  const file = await download;
  expect(file.suggestedFilename()).toBe("Notes.txt");
  const stream = await file.createReadStream();
  const chunks: Buffer[] = [];
  for await (const chunk of stream) {
    chunks.push(chunk as Buffer);
  }
  expect(Buffer.concat(chunks).toString()).toBe("Notes\nOne\nTwo\n");
  await expect(page.getByText("Saved Notes.txt")).toBeVisible();
  expect(problems).toEqual([]);
});

test("FormDemo: a paste keeps only the amount", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Hello!");
  const field = page.getByLabel("Monthly savings");
  await field.click();
  await page.keyboard.insertText("USD 4 321.5");
  expect(await withCaret(field)).toBe("$4,321.5|");
  expect(problems).toEqual([]);
});

test("FormDemo: messages appear once a field is left, or all of them on Save, and describe their fields", async ({
  page,
}) => {
  const problems = await open(page, "FormDemo", "Hello!");
  const amount = page.getByLabel("Monthly savings");
  const rate = page.getByLabel("Savings rate");
  const start = page.getByLabel("Start date");
  await expect(page.getByText("Enter an amount")).toHaveCount(0);

  // A percent is typed as a percent; 150% is a fraction of 1.5, over the limit.
  await rate.click();
  await page.keyboard.type("150");
  await expect(rate).toHaveValue("150%");
  await page.keyboard.press("Tab");
  await expect(rate).toHaveAccessibleDescription("At most 100%");
  await expect(rate).toHaveAttribute("aria-invalid", "true");
  await expect(page.getByText("Enter an amount")).toHaveCount(0);

  // Pressing Save takes the focus from the date field, so its message appears as the button is
  // pressed; the message has its line already, so nothing moves and the click lands.
  const save = page.getByRole("button", { name: "Save plan" });
  // The plan is long enough that the button starts below the fold; scroll first so the click doesn't.
  await save.scrollIntoViewIfNeeded();
  const where = await save.boundingBox();
  await save.click();
  expect(await save.boundingBox()).toEqual(where);
  await expect(amount).toHaveAccessibleDescription("Enter an amount");
  await expect(start).toHaveAccessibleDescription("Pick a start date");
  await expect(page.getByText(/Plan saved/)).toHaveCount(0);

  await amount.fill("500");
  await rate.fill("5.25");
  await expect(rate).toHaveValue("5.25%");
  await start.fill("2026-01-01");
  await expect(rate).not.toHaveAttribute("aria-invalid");
  await expect(amount).not.toHaveAttribute("aria-describedby");
  await page.getByRole("button", { name: "Save plan" }).click();
  await expect(page.getByText("Plan saved, starting 2026-01-01")).toBeVisible();
  expect(problems).toEqual([]);
});

test("FormDemo: a number field keeps the bounds for when you leave, and steps with the arrows", async ({
  page,
}) => {
  const problems = await open(page, "FormDemo", "Hello!");
  const years = page.getByLabel("Copies");
  await expect(years).toHaveAttribute("inputmode", "numeric");
  await years.click();
  await page.keyboard.type("60");
  await expect(years).toHaveValue("60");
  await page.keyboard.press("Tab");
  // Swift brings 60 to the range's top once the field is left.
  await expect(years).toHaveValue("50");
  await expect(years).toHaveAccessibleDescription("Over 40 copies needs a second printer");

  // Whole numbers take no decimal separator, and Up and Down step by one.
  await years.fill("");
  await years.click();
  await page.keyboard.type("1.2");
  await expect(years).toHaveValue("12");
  await page.keyboard.press("ArrowUp");
  await expect(years).toHaveValue("13");
  await page.keyboard.press("ArrowDown");
  await page.keyboard.press("ArrowDown");
  await expect(years).toHaveValue("11");
  await expect(years).not.toHaveAttribute("aria-invalid");

  // The range starts above zero, so there is no minus key.
  await years.fill("");
  await years.click();
  await page.keyboard.type("-5");
  await expect(years).toHaveValue("5");
  expect(problems).toEqual([]);
});

test("FormDemo: a decimal number field shows its fewest digits when finished, and steps exactly", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Hello!");
  const growth = page.getByLabel("Scale");
  await expect(growth).toHaveAttribute("inputmode", "decimal");
  await growth.click();
  await page.keyboard.type("1.2345");
  expect(await withCaret(growth)).toBe("1.234|");
  await page.keyboard.press("Tab");
  await expect(growth).toHaveValue("1.234");

  await growth.fill("2");
  await page.keyboard.press("Tab");
  await expect(growth).toHaveValue("2.0");

  // The step is a quarter, added exactly.
  await growth.click();
  await page.keyboard.press("ArrowUp");
  await expect(growth).toHaveValue("2.25");
  await page.keyboard.press("ArrowUp");
  await expect(growth).toHaveValue("2.5");

  // 11 is over the range's top, so leaving brings it to 10.
  await growth.fill("11");
  await page.keyboard.press("Tab");
  await expect(growth).toHaveValue("10.0");

  // The range starts at zero: the minus key is left out, and a step down stops there.
  await growth.fill("0.1");
  await growth.click();
  await page.keyboard.press("ArrowDown");
  await expect(growth).toHaveValue("0.0");
  await page.keyboard.press("ArrowDown");
  await expect(growth).toHaveValue("0.0");
  expect(problems).toEqual([]);
});

test("FormDemo: a number field's message sits in its line", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Hello!");
  const years = page.getByLabel("Copies");
  await years.fill("45");
  await page.keyboard.press("Tab");
  await expect(years).toHaveAttribute("aria-invalid", "true");
  const field = page.locator("spar-forms-number").filter({ has: years });
  await field.scrollIntoViewIfNeeded();
  await expect(field).toHaveScreenshot("number-field-message.png");
  expect(problems).toEqual([]);
});

test.describe("in German", () => {
  test.use({ locale: "de-DE" });

  test("FormDemo: a field formats for the user's locale", async ({ page }) => {
    const problems = await open(page, "FormDemo", "Hello!");
    const field = page.getByLabel("Monthly savings");
    await field.click();
    await page.keyboard.type("12500,5");
    expect(await withCaret(field)).toBe("12.500,5| $");
    await page.keyboard.press("Tab");
    await expect(field).toHaveValue("12.500,50 $");
    expect(problems).toEqual([]);
  });
});

/** The Ledger's grid, and its rendered rows' 1-based indices among all rows. */
async function ledger(page: Page) {
  const grid = page.getByRole("grid");
  const rendered = () =>
    page.locator("spar-datagrid-body > spar-datagrid-row").evaluateAll((rows) =>
      rows.map((row) => Number(row.getAttribute("aria-rowindex")))
    );
  /** The data rows in view, by 1-based row index, from the scroll position. */
  const inView = () =>
    grid.evaluate((element) => {
      const height = parseFloat(getComputedStyle(element).getPropertyValue("--datagrid-row-height"));
      const header = (element.querySelector("spar-datagrid-row[header]") as HTMLElement).offsetHeight;
      const first = Math.floor(element.scrollTop / height);
      const end = Math.ceil((element.scrollTop + element.clientHeight - header) / height);
      return { first: first + 2, last: end + 1, count: end - first };
    });
  return { grid, rendered, inView };
}

/**
 * Every row in view is rendered, and no more than the grid allows around it: a margin of a
 * screen of rows, at least 10, on each side, and up to one margin more before it asks for a
 * range again, so it doesn't ask on every step of a scroll (Renderer/src/plugins/datagrid.ts).
 * When it isn't, the failure says what was rendered, what was in view, and the range the grid's
 * body holds.
 */
async function expectOnlyViewRendered(page: Page): Promise<void> {
  const { grid, rendered, inView } = await ledger(page);
  await expect
    .poll(async () => {
      const rows = await rendered();
      const view = await inView();
      const covers = rows.includes(view.first) && rows.includes(Math.min(view.last, 10_001));
      // Two more for the row the grid and this test may count differently at each edge.
      const margin = Math.max(10, view.count);
      if (covers && rows.length <= view.count + 3 * margin + 2) {
        return "only the view and its margin";
      }
      const body = await grid.evaluate((element) => {
        const body = element.querySelector("spar-datagrid-body");
        return {
          first: body?.getAttribute("first"),
          end: body?.getAttribute("end"),
          count: body?.getAttribute("count"),
          scrollTop: element.scrollTop,
          clientHeight: element.clientHeight,
        };
      });
      const shown = rows.length === 0 ? "none" : `${Math.min(...rows)}-${Math.max(...rows)} (${rows.length})`;
      return `rendered ${shown}; in view ${JSON.stringify(view)}; body ${JSON.stringify(body)}`;
    })
    .toBe("only the view and its margin");
}

test("Ledger: with 10,000 rows, only the rows in view and a margin are in the page, wherever it scrolls", async ({
  page,
}) => {
  const problems = await open(page, "Ledger", "10,000 transactions");
  const { grid, rendered } = await ledger(page);
  await expect(grid).toHaveAttribute("aria-rowcount", "10001");
  await expectOnlyViewRendered(page);
  for (const top of [32 * 5_000, 32 * 4_990 + 7, 32 * 10_000]) {
    await grid.evaluate((element, value) => (element.scrollTop = value), top);
    await expectOnlyViewRendered(page);
  }
  // Scrolling by the wheel, a little at a time, keeps it true too.
  await grid.evaluate((element) => (element.scrollTop = 0));
  await grid.hover();
  for (let step = 0; step < 20; step++) {
    await page.mouse.wheel(0, 400);
  }
  await expectOnlyViewRendered(page);
  expect((await rendered()).length).toBeLessThan(100);
  expect(problems).toEqual([]);
});

test("Ledger: text too long for its column ends in an ellipsis, and hovering shows all of it", async ({ page }) => {
  // A narrow window, whose payee column is narrower than the name.
  await page.setViewportSize({ width: 520, height: 700 });
  const problems = await open(page, "Ledger", "10,000 transactions");
  const cell = page.locator("spar-datagrid-body spar-datagrid-row").first().locator("spar-datagrid-cell").nth(1);
  const text = cell.locator(".spar-text");
  // A name longer than the payee column, as an app's data can have.
  const long = "Northern Lights Community Garden Collective";
  await text.evaluate((element, value) => (element.textContent = value), long);
  const shown = await text.evaluate((element) => ({
    clipped: element.scrollWidth > element.clientWidth,
    ellipsis: getComputedStyle(element).textOverflow,
  }));
  expect(shown).toEqual({ clipped: true, ellipsis: "ellipsis" });
  await cell.hover();
  await expect(cell).toHaveAttribute("title", long);

  // Text that fits has no title, and loses the one the grid gave it.
  await text.evaluate((element) => (element.textContent = "Grocer"));
  await page.getByText("10,000 transactions").hover();
  await cell.hover();
  await expect(cell).not.toHaveAttribute("title");
  // A header's text gets the ellipsis too.
  expect(
    await page.locator("spar-datagrid-header .spar-text").first().evaluate((element) => getComputedStyle(element).textOverflow),
  ).toBe("ellipsis");
  expect(problems).toEqual([]);
});

test("Ledger: a subtitle is secondary, and the month's change is colored by its sign as well as its arrow", async ({
  page,
}) => {
  // The tokens' colors in each scheme.
  const colors = {
    light: { secondary: "rgb(75, 85, 99)", positive: "rgb(4, 114, 81)", negative: "rgb(185, 28, 28)" },
    dark: { secondary: "rgb(167, 173, 185)", positive: "rgb(52, 211, 153)", negative: "rgb(249, 124, 124)" },
  };
  for (const scheme of ["light", "dark"] as const) {
    await page.emulateMedia({ colorScheme: scheme });
    const problems = await open(page, "Ledger", "10,000 transactions");
    const color = (text: string | RegExp) =>
      page.getByText(text, { exact: true }).evaluate((element) => getComputedStyle(element).color);
    expect(await color("Every transaction in 2026")).toBe(colors[scheme].secondary);
    const change = page.getByText(/ in December$/);
    const text = (await change.textContent()) ?? "";
    expect(text).toMatch(/^[↑↓] \$[\d,]+\.\d\d in December$/);
    const expected = text.startsWith("↑") ? colors[scheme].positive : colors[scheme].negative;
    expect(await change.evaluate((element) => getComputedStyle(element).color)).toBe(expected);
    expect(problems).toEqual([]);
  }
});

test("Ledger: each quarter's card is drawn on the surface from the tokens, with its label in the headline weight", async ({
  page,
}) => {
  const surfaces = { light: "rgb(246, 247, 249)", dark: "rgb(22, 26, 33)" };
  for (const scheme of ["light", "dark"] as const) {
    await page.emulateMedia({ colorScheme: scheme });
    const problems = await open(page, "Ledger", "10,000 transactions");
    const cards = page.locator(".spar-groupbox");
    await expect(cards).toHaveCount(4);
    const looks = await cards.evaluateAll((all) =>
      all.map((card) => {
        const style = getComputedStyle(card);
        const box = card.getBoundingClientRect();
        const label = card.firstElementChild?.querySelector(".spar-text") as HTMLElement;
        return {
          background: style.backgroundColor,
          radius: style.borderRadius,
          padding: style.padding,
          border: style.borderTopWidth,
          top: Math.round(box.top),
          height: Math.round(box.height),
          label: [label.textContent, getComputedStyle(label).fontWeight],
        };
      }),
    );
    for (const [index, look] of looks.entries()) {
      expect(look).toMatchObject({ background: surfaces[scheme], radius: "10px", padding: "16px", border: "1px" });
      expect(look.label).toEqual([`Q${index + 1}`, "600"]);
    }
    // Side by side, alike.
    expect(new Set(looks.map((look) => look.top)).size).toBe(1);
    expect(new Set(looks.map((look) => look.height)).size).toBe(1);
    expect(problems).toEqual([]);
  }
});

test("Ledger: a card's spending opens with a click or the keyboard to show where it went", async ({ page }) => {
  const problems = await open(page, "Ledger", "10,000 transactions");
  const card = page.locator(".spar-groupbox").first();
  const spent = card.getByRole("button", { name: /^Spent/ });
  await expect(spent).toHaveAttribute("aria-expanded", "false");
  await expect(card.getByText("Grocer", { exact: true })).toHaveCount(0);

  await spent.click();
  await expect(spent).toHaveAttribute("aria-expanded", "true");
  await expect(card.getByText("Grocer", { exact: true })).toHaveCount(1);
  // Its total lines up with the card's other amounts.
  const ends = await card.evaluate((card) =>
      [...card.querySelectorAll(".spar-hstack")].map((row) => Math.round((row.lastElementChild as HTMLElement).getBoundingClientRect().right)),
    );
  expect(new Set(ends).size).toBe(1);

  // Space and Return close and open it again, from the keyboard.
  await spent.focus();
  await page.keyboard.press("Space");
  await expect(spent).toHaveAttribute("aria-expanded", "false");
  await expect(card.getByText("Grocer", { exact: true })).toHaveCount(0);
  await page.keyboard.press("Enter");
  await expect(spent).toHaveAttribute("aria-expanded", "true");
  expect(problems).toEqual([]);
});

test("Ledger: each card's balance is a sparkline: only its line, which still shows values and has its table", async ({
  page,
}) => {
  const problems = await open(page, "Ledger", "10,000 transactions");
  const spark = page.getByRole("figure", { name: "Q1 balance" });
  const drawn = await spark.evaluate((chart) => {
    const box = chart.getBoundingClientRect();
    const line = chart.querySelector(".spar-chart-line")?.getBoundingClientRect();
    const shown = (selector: string) =>
      [...chart.querySelectorAll(selector)].filter((element) => (element as HTMLElement).offsetParent !== null || element instanceof SVGElement).length;
    return {
      size: [Math.round(box.width), Math.round(box.height)],
      ticks: shown(".spar-chart-tick"),
      gridlines: shown(".spar-chart-grid line"),
      axis: shown(".spar-chart-axis"),
      points: shown(".spar-chart-point"),
      toggle: (chart.querySelector(".spar-chart-toggle") as HTMLElement).offsetParent !== null,
      // The line spans the height, less room for its stroke at the edges.
      lineHeight: Math.round((line?.height ?? 0) / box.height * 10) / 10,
      rows: chart.querySelectorAll(".spar-chart-table tbody tr").length,
    };
  });
  expect(drawn).toMatchObject({ size: [90, 24], ticks: 0, gridlines: 0, axis: 0, points: 0, toggle: false });
  expect(drawn.lineHeight).toBeGreaterThanOrEqual(0.6);
  expect(drawn.rows).toBeGreaterThan(30);
  // Its values still show under the pointer.
  await spark.locator(".spar-chart-plot").hover({ position: { x: 45, y: 12 } });
  await expect(spark.locator(".spar-chart-tooltip")).toBeVisible();
  await expect(spark.locator(".spar-chart-tooltip")).toContainText("Balance: $");
  expect(problems).toEqual([]);
});

test("Ledger: in a grid narrower than its columns, the header's shading and the rows' dividers span every column", async ({
  page,
}) => {
  // Narrower than the columns' smallest widths, so the grid scrolls sideways.
  await page.setViewportSize({ width: 300, height: 700 });
  const problems = await open(page, "Ledger", "10,000 transactions");
  const spans = await page.getByRole("grid").evaluate((element) => {
    element.scrollLeft = element.scrollWidth;
    const rows = [...element.querySelectorAll("spar-datagrid-row")] as HTMLElement[];
    const end = (row: HTMLElement) => (row.lastElementChild as HTMLElement).getBoundingClientRect().right;
    return {
      scrolls: element.scrollWidth > element.clientWidth,
      short: rows.filter((row) => row.getBoundingClientRect().right < end(row) - 0.5).length,
    };
  });
  expect(spans).toEqual({ scrolls: true, short: 0 });
  expect(problems).toEqual([]);
});

test("Ledger: sorting is stable, and the selection stays with its row through a sort", async ({ page }) => {
  const problems = await open(page, "Ledger", "10,000 transactions");
  const rows = page.locator("spar-datagrid-body > spar-datagrid-row");
  const texts = () => rows.evaluateAll((all) => all.map((row) => row.textContent ?? ""));
  // The data's own order: the first rows paid to Books, in that order.
  const books = (await texts()).filter((text) => text.includes("Books"));
  expect(books.length).toBeGreaterThan(2);

  await page.getByRole("columnheader", { name: "Payee" }).click();
  await expect(page.getByRole("columnheader", { name: "Payee" })).toHaveAttribute("aria-sort", "ascending");
  // Books sorts first, and equal payees keep their order in the data.
  const sorted = await texts();
  expect(sorted.slice(0, books.length)).toEqual(books);

  // Select the smallest amount, sort by payee and back: it's still selected, and first.
  const amount = page.getByRole("columnheader", { name: "Amount" });
  await amount.click();
  await amount.click();
  await expect(amount).toHaveAttribute("aria-sort", "descending");
  await amount.click();
  await expect(amount).toHaveAttribute("aria-sort", "ascending");
  const first = rows.first();
  const chosen = await first.textContent();
  await first.click();
  await expect(first).toHaveAttribute("aria-selected", "true");
  await expect(page.getByText(/^1 selected, totaling /)).toBeVisible();
  // Shift-click extends the selection without selecting the text between the clicks.
  await rows.nth(2).click({ modifiers: ["Shift"] });
  await expect(page.getByText(/^3 selected, totaling /)).toBeVisible();
  expect(await page.evaluate(() => window.getSelection()?.toString())).toBe("");
  await rows.first().click();
  await expect(page.getByText(/^1 selected, totaling /)).toBeVisible();
  await page.getByRole("columnheader", { name: "Payee" }).click();
  await amount.click();
  await expect(rows.first()).toHaveText(chosen ?? "");
  await expect(rows.first()).toHaveAttribute("aria-selected", "true");
  await expect(page.getByText(/^1 selected, totaling /)).toBeVisible();
  expect(problems).toEqual([]);
});

test("Ledger: amounts are right-aligned with tabular figures", async ({ page }) => {
  const problems = await open(page, "Ledger", "10,000 transactions");
  const header = page.getByRole("columnheader", { name: "Amount" });
  const cell = page.locator('spar-datagrid-cell[aria-colindex="3"]').first();
  // Right-aligned as drawn: the text's right edge is the cell's, less its padding. (Engines name
  // the alignment differently: Chromium reports `flex-end` as `flow-end`.)
  for (const element of [header, cell]) {
    expect(await element.evaluate((node) => getComputedStyle(node).fontVariantNumeric)).toBe("tabular-nums");
    const padding = await element.evaluate((node) => parseFloat(getComputedStyle(node).paddingRight));
    const [box, text] = [await element.boundingBox(), await element.locator("span").boundingBox()];
    expect(Math.abs(box!.x + box!.width - padding - (text!.x + text!.width))).toBeLessThan(1);
  }
  expect(problems).toEqual([]);
});

test("Ledger: the keyboard moves between cells, to rows not yet rendered, and selects", async ({ page }) => {
  const problems = await open(page, "Ledger", "10,000 transactions");
  const focused = () =>
    page.evaluate(() => {
      const cell = document.activeElement;
      return [
        Number(cell?.closest('[role="row"]')?.getAttribute("aria-rowindex")),
        Number(cell?.getAttribute("aria-colindex")),
        cell?.getAttribute("role"),
      ];
    });
  // The grid is one Tab stop: its first cell.
  await page.locator('spar-datagrid-cell[aria-colindex="1"]').first().click();
  expect(await focused()).toEqual([2, 1, "gridcell"]);
  await page.keyboard.press("ArrowDown");
  await page.keyboard.press("ArrowRight");
  expect(await focused()).toEqual([3, 2, "gridcell"]);
  await page.keyboard.press("End");
  expect(await focused()).toEqual([3, 3, "gridcell"]);
  await page.keyboard.press("ArrowUp");
  await page.keyboard.press("ArrowUp");
  expect(await focused()).toEqual([1, 3, "columnheader"]);

  // Control-End goes to the last row, which isn't rendered until the grid scrolls there.
  await page.keyboard.press("Control+End");
  await expect.poll(focused).toEqual([10_001, 3, "gridcell"]);
  await page.keyboard.press("PageUp");
  await expect.poll(async () => (await focused())[0]).toBeLessThan(10_001);
  await page.keyboard.press("Control+Home");
  await expect.poll(focused).toEqual([1, 1, "columnheader"]);

  // The first click selected row 2. Space adds row 3, and Shift-Down twice selects rows 3 to 5,
  // extending from row 3. The top rows render again after the jump back, so the focus lands
  // once they have.
  await expect(page.getByText(/^1 selected/)).toBeVisible();
  await page.keyboard.press("ArrowDown");
  await page.keyboard.press("ArrowDown");
  await expect.poll(focused).toEqual([3, 1, "gridcell"]);
  await page.keyboard.press("Space");
  await expect(page.getByText(/^2 selected/)).toBeVisible();
  await page.keyboard.press("Shift+ArrowDown");
  await page.keyboard.press("Shift+ArrowDown");
  await expect(page.getByText(/^3 selected/)).toBeVisible();
  await expect(page.locator('spar-datagrid-row[aria-selected="true"]')).toHaveCount(3);
  expect(await page.locator('spar-datagrid-row[aria-selected="true"]').evaluateAll((rows) =>
    rows.map((row) => row.getAttribute("aria-rowindex"))
  )).toEqual(["3", "4", "5"]);
  // Enter on a header sorts by it.
  await page.keyboard.press("Control+Home");
  await page.keyboard.press("Enter");
  await expect(page.getByRole("columnheader", { name: "Date" })).toHaveAttribute("aria-sort", "ascending");
  expect(problems).toEqual([]);
});

test("Ledger: the grid has the roles and positions assistive technology needs", async ({ page }) => {
  const problems = await open(page, "Ledger", "10,000 transactions");
  const grid = page.getByRole("grid");
  await expect(grid).toHaveAttribute("aria-multiselectable", "true");
  await expect(grid).toHaveAttribute("aria-colcount", "3");
  // Within the grid: the charts' data tables have headers and row groups of their own.
  await expect(grid.getByRole("columnheader")).toHaveCount(3);
  await expect(grid.getByRole("rowgroup")).toHaveCount(1);
  const row = grid.getByRole("row").nth(1);
  await expect(row).toHaveAttribute("aria-rowindex", "2");
  await expect(row).toHaveAttribute("aria-selected", "false");
  await expect(row.getByRole("gridcell")).toHaveCount(3);
  expect(problems).toEqual([]);
});

test("Ledger: its charts show each month's money and the balance, with tables of their data", async ({ page }) => {
  const problems = await open(page, "Ledger", "10,000 transactions");
  const flows = page.getByRole("figure", { name: "Money in and out" });
  await expect(flows).toBeVisible();
  await expect(page.getByRole("figure", { name: "Balance at month end" })).toBeVisible();
  await expect(flows.locator(".spar-chart-marks rect")).toHaveCount(24);
  const table = page.getByRole("table", { name: "Money in and out" });
  await expect(table.locator("tbody tr")).toHaveCount(12);
  await expect(table.locator("thead th")).toHaveText(["Month", "Earned", "Spent"]);
  // The keyboard reads a month.
  await flows.locator(".spar-chart-plot").focus();
  await page.keyboard.press("ArrowRight");
  await expect(flows.locator("[aria-live]")).toHaveText(/^Jan: Earned \$[\d,]+\.\d\d, Spent \$[\d,]+\.\d\d$/);
  expect(problems).toEqual([]);
});

/** Presses Return in a field the way an input method's key ends a composition: it must not submit. */
async function composingReturn(field: Locator, init: { isComposing?: boolean; keyCode?: number }): Promise<boolean> {
  return field.evaluate((element, eventInit) => {
    const event = new KeyboardEvent("keydown", { key: "Enter", bubbles: true, cancelable: true, isComposing: eventInit.isComposing ?? false });
    // keyCode is not part of the constructor's dictionary in every engine, so it is defined on the event.
    Object.defineProperty(event, "keyCode", { value: eventInit.keyCode ?? 13 });
    element.dispatchEvent(event);
    return event.defaultPrevented;
  }, init);
}

test("FormDemo: Return in a text field runs onSubmit with the text typed, and a text editor keeps Return", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const reply = page.getByRole("textbox", { name: "Reply", exact: true });
  const sent = page.getByText(/^Sent: /);
  await expect(sent).toHaveText("Sent: nothing");
  // A key that belongs to an input method's composition is not a submit.
  await reply.fill("draft");
  expect(await composingReturn(reply, { isComposing: true })).toBe(false);
  expect(await composingReturn(reply, { keyCode: 229 })).toBe(false);
  await expect(sent).toHaveText("Sent: nothing");
  // Typed and submitted at once: the action hears every character.
  await reply.fill("");
  await reply.pressSequentially("hello");
  await page.keyboard.press("Enter");
  await expect(sent).toHaveText("Sent: hello/0");
  // A modifier makes it something else.
  await page.keyboard.press("Shift+Enter");
  await expect(sent).toHaveText("Sent: hello/0");
  // A text editor takes Return as a newline and never submits.
  const message = page.getByRole("textbox", { name: "Message", exact: true });
  await message.click();
  await page.keyboard.type("one");
  await page.keyboard.press("Enter");
  await page.keyboard.type("two");
  await expect(message).toHaveValue("one\ntwo");
  await expect(sent).toHaveText("Sent: hello/0");
  expect(problems).toEqual([]);
});

test("FormDemo: Return in a search field with results runs its closure, and its container's action", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const find = page.getByRole("searchbox", { name: "Find", exact: true });
  await find.pressSequentially("al");
  await expect(page.getByText("Result alpha")).toBeVisible();
  await expect(page.getByText("Result beta")).toHaveCount(0);
  await page.keyboard.press("Enter");
  await expect(page.getByText(/^Opened: /)).toHaveText("Opened: al");
  const other = page.getByRole("searchbox", { name: "Other", exact: true });
  await other.pressSequentially("zz");
  await page.keyboard.press("Enter");
  await expect(page.getByText(/^Both: /)).toHaveText("Both: own:zz, container");
  expect(problems).toEqual([]);
});

test("FormDemo: Return in a secure field runs onSubmit without sending the text", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const phrase = page.getByLabel("Pass phrase", { exact: true });
  await phrase.pressSequentially("abcd");
  await page.keyboard.press("Enter");
  await expect(page.getByText(/^Sent: /)).toHaveText("Sent: /4");
  expect(problems).toEqual([]);
});

test("FormDemo: a shortcut pressed right after the typing that enables its button runs, once, with the text", async ({ page }) => {
  const problems = await open(page, "FormDemo", "Profile");
  const reply = page.getByRole("textbox", { name: "Reply", exact: true });
  const kept = page.getByText(/^Kept: /);
  await expect(page.getByRole("button", { name: "Keep" })).toBeDisabled();
  // The field is empty, so the button is off and its key does nothing.
  await reply.focus();
  await page.keyboard.press("Meta+k");
  await expect(kept).toHaveText("Kept: nothing");
  // The key follows the last character within the same task, before any frame has told the page
  // the button is on.
  await reply.evaluate((field) => {
    const input = field as HTMLInputElement;
    input.value = "quick";
    input.dispatchEvent(new InputEvent("input", { bubbles: true }));
    input.dispatchEvent(new KeyboardEvent("keydown", { key: "k", metaKey: true, bubbles: true, cancelable: true }));
  });
  await expect(kept).toHaveText("Kept: quick");
  await expect(page.getByRole("button", { name: "Keep" })).toBeEnabled();
  // Emptying the field turns it off again.
  await reply.fill("");
  await page.keyboard.press("Meta+k");
  await expect(kept).toHaveText("Kept: quick");
  expect(problems).toEqual([]);
});

test("FormDemo: the chapter at the top of a scroll view follows the scroll, once for each change, and setting it scrolls", async ({
  page,
}) => {
  const problems = await open(page, "FormDemo", "Profile");
  const scroller = page.locator(".spar-scroll[data-spar-scroll-position]");
  await scroller.scrollIntoViewIfNeeded();
  // After mounting, the page reports where it is.
  await expect(page.getByText("At chapter 1", { exact: true })).toBeVisible();
  // Counts what the page reports from now on.
  await scroller.evaluate((element) => {
    const reports: string[] = [];
    element.addEventListener("spar-scrollposition", (event) => reports.push(String((event as CustomEvent).detail)));
    Object.assign(window, { scrollReports: reports });
  });
  const reports = () => page.evaluate(() => (window as unknown as { scrollReports: string[] }).scrollReports.length);
  const frames = () => page.evaluate(() => new Promise<void>((done) => requestAnimationFrame(() => requestAnimationFrame(() => done()))));

  // Scrolling within the first chapter changes nothing, and tells Swift nothing.
  for (const top of [20, 60, 90]) {
    await scroller.evaluate((element, top) => (element.scrollTop = top), top);
    await frames();
  }
  expect(await reports()).toBe(0);
  await expect(page.getByText("At chapter 1", { exact: true })).toBeVisible();

  // Into the second chapter, and the third: each is reported once, however many scroll events it took.
  await scroller.evaluate((element) => {
    for (const top of [100, 110, 130, 150]) {
      element.scrollTop = top;
    }
  });
  await expect(page.getByText("At chapter 2", { exact: true })).toBeVisible();
  expect(await reports()).toBe(1);
  await scroller.evaluate((element) => (element.scrollTop = 300));
  await expect(page.getByText("At chapter 3", { exact: true })).toBeVisible();
  expect(await reports()).toBe(2);

  // What the page reported does not scroll back.
  await frames();
  expect(await scroller.evaluate((element) => element.scrollTop)).toBe(300);

  // Setting it scrolls the chapter to the top.
  await page.getByRole("button", { name: "Go to chapter 4" }).click();
  await expect(page.getByText("At chapter 4", { exact: true })).toBeVisible();
  await expect
    .poll(() =>
      scroller.evaluate((element) => {
        const chapter = [...element.querySelectorAll("[data-spar-scroll-target]")].find((each) => each.textContent === "Chapter 4");
        return Math.round((chapter?.getBoundingClientRect().top ?? 1e9) - element.getBoundingClientRect().top);
      }),
    )
    .toBeLessThanOrEqual(1);
  await page.getByRole("button", { name: "Go to chapter 1" }).click();
  await expect(page.getByText("At chapter 1", { exact: true })).toBeVisible();
  await expect.poll(() => scroller.evaluate((element) => element.scrollTop)).toBe(0);
  expect(problems).toEqual([]);
});
