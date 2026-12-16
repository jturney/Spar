import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, type Locator, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";

/**
 * Drag and drop in real engines, from frames as Swift sends them: the page starts a drag past a
 * threshold or after a finger's hold, highlights only destinations of the same type, tells Swift
 * with custom events, swallows the click after a drag, cancels on Escape, and does the same move
 * from the keyboard. The highlight is checked by eye in light and dark.
 */

const dist = new URL("../dist/", import.meta.url);

const page = `<!doctype html>
<html><head><meta charset="utf-8"><link rel="stylesheet" href="/spar.css">
<style>body { margin: 0; background-color: var(--spar-color-bg); color: var(--spar-color-text); font-family: var(--spar-font-family); }</style>
</head>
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
    const file = { "/spar-renderer.js": "spar-renderer.js", "/spar.css": "spar.css", "/InterVariable.woff2": "InterVariable.woff2" }[path];
    if (path === "/") {
      await route.fulfill({ contentType: "text/html", body: page });
    } else if (file !== undefined && existsSync(fileURLToPath(new URL(file, dist)))) {
      const type = file.endsWith(".css") ? "text/css" : file.endsWith(".woff2") ? "font/woff2" : "text/javascript";
      await route.fulfill({ contentType: type, body: readFileSync(new URL(file, dist)) });
    } else {
      await route.fulfill({ status: 404 });
    }
  });
  await browserPage.goto("http://spar.test/");
  await browserPage.waitForFunction(() => "app" in window);
}

const CARD = "Test.Card";

/** The handlers Swift would have given each listener. */
const handlers = {
  cardA: { start: 10, end: 11, click: 12 },
  cardB: { start: 13, end: 14, click: 15 },
  first: { enter: 20, leave: 21, drop: 22 },
  second: { enter: 30, leave: 31, drop: 32 },
  numbers: { enter: 40, leave: 41, drop: 42 },
};

/**
 * Three lists side by side: First holds Card A and Card B, Second is empty, and Numbers takes a
 * payload of another type, so a card never highlights it.
 */
async function mount(browserPage: Page): Promise<FrameBuilder> {
  await open(browserPage);
  const b = new FrameBuilder();
  const style = (node: number, declarations: string) => {
    for (const declaration of declarations.split(";").filter((each) => each.trim() !== "")) {
      const [name, value] = declaration.split(":");
      b.push({ op: "setStyle", node, key: b.sid(name!.trim()), value: b.str(value!.trim()) });
    }
  };
  const list = (node: number, label: string, token: string, left: number, h: { enter: number; leave: number; drop: number }) => {
    b.create(node, "div").text(node + 100, label).insert(node, node + 100);
    b.prop(node, "data-spar-drop", b.str(token));
    b.prop(node, "aria-label", b.str(label));
    style(node, `position:absolute;left:${left}px;top:20px;width:180px;height:200px;padding:8px;box-sizing:border-box;display:flex;flex-direction:column;gap:8px;border-radius:8px;border:1px solid var(--spar-color-divider)`);
    b.listen(node, "spar-dragenter", h.enter).listen(node, "spar-dragleave", h.leave).listen(node, "spar-drop", h.drop);
    b.insert(1, node);
  };
  const card = (node: number, title: string, parent: number, h: { start: number; end: number; click: number }) => {
    b.create(node, "div").text(node + 100, title).insert(node, node + 100);
    b.prop(node, "data-spar-drag", b.str(CARD));
    style(node, "padding:8px;border-radius:6px;background-color:var(--spar-color-elevated);border:1px solid var(--spar-color-divider)");
    b.listen(node, "spar-dragstart", h.start).listen(node, "spar-dragend", h.end).listen(node, "click", h.click);
    b.insert(parent, node);
  };
  list(2, "First", CARD, 20, handlers.first);
  list(3, "Second", CARD, 220, handlers.second);
  list(4, "Numbers", "Swift.Int", 420, handlers.numbers);
  card(5, "Card A", 2, handlers.cardA);
  card(6, "Card B", 2, handlers.cardB);
  const errors = await browserPage.evaluate(
    (frame) => (window as unknown as { app: { receive(frame: Uint8Array): unknown[] } }).app.receive(new Uint8Array(frame)),
    [...b.frame()],
  );
  expect(errors).toEqual([]);
  await clearSent(browserPage);
  return b;
}

/** Applies a later frame from the same session. */
async function receive(browserPage: Page, frame: Uint8Array): Promise<void> {
  const errors = await browserPage.evaluate(
    (bytes) => (window as unknown as { app: { receive(frame: Uint8Array): unknown[] } }).app.receive(new Uint8Array(bytes)),
    [...frame],
  );
  expect(errors).toEqual([]);
}

/** The text of the focused element and the label of the list it is in. */
async function focused(browserPage: Page): Promise<{ text: string; list: string | null }> {
  return browserPage.evaluate(() => {
    const active = document.activeElement;
    return {
      text: (active?.textContent ?? "").trim(),
      list: active?.closest("[data-spar-drop]")?.getAttribute("aria-label") ?? null,
    };
  });
}

async function sent(browserPage: Page): Promise<Record<string, unknown>[]> {
  return browserPage.evaluate(() => (window as unknown as { sent: Record<string, unknown>[] }).sent);
}

async function clearSent(browserPage: Page): Promise<void> {
  await browserPage.evaluate(() => {
    (window as unknown as { sent: unknown[] }).sent.length = 0;
  });
}

const event = (h: number, kind: string, extra: Record<string, unknown> = {}) => ({ t: "event", h, kind, ...extra });

async function center(locator: Locator): Promise<{ x: number; y: number }> {
  const box = await locator.boundingBox();
  expect(box).not.toBeNull();
  return { x: box!.x + box!.width / 2, y: box!.y + box!.height / 2 };
}

const cardA = (browserPage: Page) => browserPage.locator("[data-spar-drag]", { hasText: "Card A" });
const destination = (browserPage: Page, name: string) => browserPage.locator(`[aria-label="${name}"]`);

/** Presses Card A and moves the mouse, in steps, to `to`; leaves the button down. */
async function dragCardTo(browserPage: Page, to: { x: number; y: number }): Promise<void> {
  const from = await center(cardA(browserPage));
  await browserPage.mouse.move(from.x, from.y);
  await browserPage.mouse.down();
  await browserPage.mouse.move(to.x, to.y, { steps: 12 });
}

test("a mouse drags a card from one list to another, and the page tells Swift each step", async ({ page: browserPage }) => {
  await mount(browserPage);
  const second = await center(destination(browserPage, "Second"));
  await dragCardTo(browserPage, second);
  await expect(cardA(browserPage)).toHaveClass(/spar-dragging/);
  await expect(destination(browserPage, "Second")).toHaveClass(/spar-drop-targeted/);
  await expect(destination(browserPage, "First")).not.toHaveClass(/spar-drop-targeted/);
  await expect(browserPage.locator(".spar-drag-preview")).toHaveCount(1);
  await expect(browserPage.locator(".spar-drag-preview")).toHaveAttribute("aria-hidden", "true");
  // Over a destination of another type, nothing is highlighted.
  const numbers = await center(destination(browserPage, "Numbers"));
  await browserPage.mouse.move(numbers.x, numbers.y, { steps: 6 });
  await expect(destination(browserPage, "Numbers")).not.toHaveClass(/spar-drop-targeted/);
  await expect(destination(browserPage, "Second")).not.toHaveClass(/spar-drop-targeted/);
  await browserPage.mouse.move(second.x, second.y + 30, { steps: 6 });
  await browserPage.mouse.up();

  const box = (await destination(browserPage, "Second").boundingBox())!;
  const messages = await sent(browserPage);
  expect(messages.map((message) => [message["h"], message["kind"]])).toEqual([
    [handlers.cardA.start, "spar-dragstart"],
    [handlers.first.enter, "spar-dragenter"],
    [handlers.first.leave, "spar-dragleave"],
    [handlers.second.enter, "spar-dragenter"],
    [handlers.second.leave, "spar-dragleave"],
    [handlers.second.enter, "spar-dragenter"],
    [handlers.second.drop, "spar-drop"],
    [handlers.cardA.end, "spar-dragend"],
  ]);
  const drop = messages.at(-2)!;
  expect(drop["x"] as number).toBeCloseTo(second.x - box.x, 0);
  expect(drop["y"] as number).toBeCloseTo(second.y + 30 - box.y, 0);
  expect(messages.at(-1)).toEqual(event(handlers.cardA.end, "spar-dragend", { value: "dropped" }));
  // Everything the drag added is gone, and the click the release would make is swallowed.
  await expect(cardA(browserPage)).not.toHaveClass(/spar-dragging/);
  await expect(browserPage.locator(".spar-drop-targeted")).toHaveCount(0);
  await expect(browserPage.locator(".spar-drag-preview")).toHaveCount(0);
  expect((await sent(browserPage)).some((message) => message["kind"] === "click")).toBe(false);
});

test("a press that moves less than the threshold is a click, not a drag", async ({ page: browserPage }) => {
  await mount(browserPage);
  const from = await center(cardA(browserPage));
  await browserPage.mouse.move(from.x, from.y);
  await browserPage.mouse.down();
  await browserPage.mouse.move(from.x + 2, from.y + 1);
  await browserPage.mouse.up();
  expect(await sent(browserPage)).toEqual([event(handlers.cardA.click, "click")]);
  await expect(browserPage.locator(".spar-drag-preview")).toHaveCount(0);
});

test("Escape cancels a drag: the destination is left and nothing drops", async ({ page: browserPage }) => {
  await mount(browserPage);
  await dragCardTo(browserPage, await center(destination(browserPage, "Second")));
  await clearSent(browserPage);
  await browserPage.keyboard.press("Escape");
  expect(await sent(browserPage)).toEqual([
    event(handlers.second.leave, "spar-dragleave"),
    event(handlers.cardA.end, "spar-dragend", { value: "cancelled" }),
  ]);
  await expect(browserPage.locator(".spar-drag-preview")).toHaveCount(0);
  await browserPage.mouse.up();
  expect((await sent(browserPage)).length).toBe(2);
});

test("a release away from any destination cancels", async ({ page: browserPage }) => {
  await mount(browserPage);
  await dragCardTo(browserPage, { x: 300, y: 400 });
  await browserPage.mouse.up();
  const messages = await sent(browserPage);
  expect(messages.at(-1)).toEqual(event(handlers.cardA.end, "spar-dragend", { value: "cancelled" }));
  expect(messages.some((message) => message["kind"] === "spar-drop")).toBe(false);
});

test("the keyboard picks a card up, chooses a list, and drops it there", async ({ page: browserPage }) => {
  await mount(browserPage);
  const card = cardA(browserPage);
  await expect(card).toHaveAttribute("tabindex", "0");
  await expect(card).toHaveAttribute("aria-roledescription", "draggable");
  await expect(card).toHaveAccessibleDescription(/Space or Enter/);
  await card.focus();
  await browserPage.keyboard.press("Space");
  const live = browserPage.locator("[aria-live=polite]");
  await expect(live).toHaveText("Picked up, 2 places to drop. Arrow keys choose a place, Enter drops, Escape cancels.");
  await expect(card).toHaveClass(/spar-dragging/);
  await browserPage.keyboard.press("ArrowDown");
  await expect(live).toHaveText("First, drop place 1 of 2");
  await expect(destination(browserPage, "First")).toHaveClass(/spar-drop-targeted/);
  await browserPage.keyboard.press("Tab");
  await expect(live).toHaveText("Second, drop place 2 of 2");
  await expect(destination(browserPage, "Second")).toHaveClass(/spar-drop-targeted/);
  await expect(card).toBeFocused();
  await browserPage.keyboard.press("Enter");
  await expect(live).toHaveText("Dropped on Second.");
  const box = (await destination(browserPage, "Second").boundingBox())!;
  expect(await sent(browserPage)).toEqual([
    event(handlers.cardA.start, "spar-dragstart"),
    event(handlers.first.enter, "spar-dragenter"),
    event(handlers.first.leave, "spar-dragleave"),
    event(handlers.second.enter, "spar-dragenter"),
    event(handlers.second.drop, "spar-drop", { x: box.width / 2, y: box.height / 2 }),
    event(handlers.cardA.end, "spar-dragend", { value: "dropped" }),
  ]);
  await expect(browserPage.locator(".spar-drop-targeted, .spar-dragging")).toHaveCount(0);
});

/** Picks Card A up from the keyboard and drops it on Second. */
async function dropCardAOnSecond(browserPage: Page): Promise<void> {
  await cardA(browserPage).focus();
  await browserPage.keyboard.press("Space");
  await browserPage.keyboard.press("ArrowUp");
  await expect(destination(browserPage, "Second")).toHaveClass(/spar-drop-targeted/);
  await browserPage.keyboard.press("Enter");
}

test("after a keyboard drop the focus follows the card to its new place", async ({ page: browserPage }) => {
  const b = await mount(browserPage);
  await dropCardAOnSecond(browserPage);
  // Swift answers as an app does: the card's element goes, and a new one shows it in Second.
  b.push({ op: "remove", node: 5 });
  b.create(7, "div").text(107, "Card A").insert(7, 107);
  b.prop(7, "data-spar-drag", b.str(CARD));
  b.listen(7, "spar-dragstart", 16).listen(7, "spar-dragend", 17);
  b.insert(3, 7);
  await receive(browserPage, b.frame());
  await expect.poll(() => focused(browserPage)).toEqual({ text: "Card A", list: "Second" });
  await expect(cardA(browserPage)).toBeFocused();
});

test("after a keyboard drop that takes the card away, the focus goes to the destination", async ({ page: browserPage }) => {
  const b = await mount(browserPage);
  await dropCardAOnSecond(browserPage);
  b.push({ op: "remove", node: 5 });
  await receive(browserPage, b.frame());
  await expect(destination(browserPage, "Second")).toBeFocused();
  // It takes the focus for this, and gives up its Tab stop once the focus moves on.
  await expect(destination(browserPage, "Second")).toHaveAttribute("tabindex", "-1");
  await browserPage.locator("[data-spar-drag]", { hasText: "Card B" }).focus();
  await expect(destination(browserPage, "Second")).not.toHaveAttribute("tabindex");
});

test("after a keyboard drop Swift answers by moving the same element, the focus stays on it", async ({ page: browserPage }) => {
  const b = await mount(browserPage);
  await dropCardAOnSecond(browserPage);
  b.insert(3, 5);
  await receive(browserPage, b.frame());
  await expect.poll(() => focused(browserPage)).toEqual({ text: "Card A", list: "Second" });
});

test("after a keyboard cancel the focus stays on the card, even when Swift renders it again", async ({ page: browserPage }) => {
  const b = await mount(browserPage);
  await cardA(browserPage).focus();
  await browserPage.keyboard.press("Space");
  await browserPage.keyboard.press("ArrowDown");
  await browserPage.keyboard.press("Escape");
  await expect(cardA(browserPage)).toBeFocused();
  b.push({ op: "remove", node: 5 });
  b.create(8, "div").text(108, "Card A").insert(8, 108);
  b.prop(8, "data-spar-drag", b.str(CARD));
  b.insert(2, 8, 6);
  await receive(browserPage, b.frame());
  await expect.poll(() => focused(browserPage)).toEqual({ text: "Card A", list: "First" });
});

test("Escape cancels the keyboard's drag, and the arrow keys wrap around", async ({ page: browserPage }) => {
  await mount(browserPage);
  await cardA(browserPage).focus();
  await browserPage.keyboard.press("Enter");
  await browserPage.keyboard.press("ArrowUp");
  await expect(destination(browserPage, "Second")).toHaveClass(/spar-drop-targeted/);
  await browserPage.keyboard.press("Escape");
  await expect(browserPage.locator("[aria-live=polite]")).toHaveText("Cancelled.");
  expect(await sent(browserPage)).toEqual([
    event(handlers.cardA.start, "spar-dragstart"),
    event(handlers.second.enter, "spar-dragenter"),
    event(handlers.second.leave, "spar-dragleave"),
    event(handlers.cardA.end, "spar-dragend", { value: "cancelled" }),
  ]);
});

/** Sends a touch pointer's events as a finger would, from inside the page. */
async function touch(browserPage: Page, type: string, x: number, y: number): Promise<void> {
  await browserPage.evaluate(
    ({ type, x, y }) => {
      const target = type === "pointerdown" ? document.elementFromPoint(x, y) : document;
      target?.dispatchEvent(new PointerEvent(type, {
        bubbles: true, cancelable: true, composed: true, pointerId: 7, pointerType: "touch", isPrimary: true,
        button: type === "pointermove" ? -1 : 0, clientX: x, clientY: y,
      }));
    },
    { type, x, y },
  );
}

test("a finger drags after a press and hold, and a quick swipe is left to scroll", async ({ page: browserPage }) => {
  await mount(browserPage);
  const from = await center(cardA(browserPage));
  const to = await center(destination(browserPage, "Second"));
  // A swipe that starts at once is a scroll.
  await touch(browserPage, "pointerdown", from.x, from.y);
  await touch(browserPage, "pointermove", from.x, from.y + 20);
  await browserPage.waitForTimeout(600);
  await touch(browserPage, "pointerup", from.x, from.y + 20);
  expect(await sent(browserPage)).toEqual([]);
  // A press and hold picks the card up; the finger then carries it.
  await touch(browserPage, "pointerdown", from.x, from.y);
  await browserPage.waitForTimeout(600);
  await expect(cardA(browserPage)).toHaveClass(/spar-dragging/);
  await touch(browserPage, "pointermove", to.x, to.y);
  await touch(browserPage, "pointerup", to.x, to.y);
  const kinds = (await sent(browserPage)).map((message) => [message["h"], message["kind"]]);
  expect(kinds).toEqual([
    [handlers.cardA.start, "spar-dragstart"],
    [handlers.first.enter, "spar-dragenter"],
    [handlers.first.leave, "spar-dragleave"],
    [handlers.second.enter, "spar-dragenter"],
    [handlers.second.drop, "spar-drop"],
    [handlers.cardA.end, "spar-dragend"],
  ]);
});

for (const scheme of ["light", "dark"] as const) {
  test(`a targeted list and a dragged card in ${scheme} mode`, async ({ page: browserPage }) => {
    await browserPage.emulateMedia({ colorScheme: scheme, reducedMotion: "reduce" });
    await mount(browserPage);
    await browserPage.evaluate(() => document.fonts.ready);
    const second = await center(destination(browserPage, "Second"));
    await dragCardTo(browserPage, { x: second.x, y: second.y - 40 });
    await expect(destination(browserPage, "Second")).toHaveClass(/spar-drop-targeted/);
    await expect(browserPage).toHaveScreenshot(`drag-${scheme}.png`, { clip: { x: 0, y: 0, width: 640, height: 240 } });
    await browserPage.mouse.up();
  });
}

// MARK: Refusing a drop

/** Five bins of cards under one card; the handlers Swift would have given their listeners. */
const bins = [1, 2, 3, 4, 5].map((index) => ({
  node: 20 + index,
  name: `Bin ${index}`,
  enter: 200 + index * 10,
  leave: 201 + index * 10,
  drop: 202 + index * 10,
}));
const binCard = { node: 30, start: 300, end: 301 };

/**
 * Card A above five bins in a row, all of which take cards. Bin 4 has a description of its own,
 * which a refusal stands in for until the drag ends.
 */
async function mountBins(browserPage: Page): Promise<FrameBuilder> {
  await open(browserPage);
  const b = new FrameBuilder();
  const style = (node: number, declarations: string) => {
    for (const declaration of declarations.split(";").filter((each) => each.trim() !== "")) {
      const [name, value] = declaration.split(":");
      b.push({ op: "setStyle", node, key: b.sid(name!.trim()), value: b.str(value!.trim()) });
    }
  };
  b.create(binCard.node, "div").text(binCard.node + 100, "Card A").insert(binCard.node, binCard.node + 100);
  b.prop(binCard.node, "data-spar-drag", b.str(CARD));
  style(binCard.node, "position:absolute;left:20px;top:20px;width:100px;padding:8px;border-radius:6px;background-color:var(--spar-color-elevated);border:1px solid var(--spar-color-divider)");
  b.listen(binCard.node, "spar-dragstart", binCard.start).listen(binCard.node, "spar-dragend", binCard.end);
  b.insert(1, binCard.node);
  bins.forEach((bin, index) => {
    b.create(bin.node, "div").text(bin.node + 100, bin.name).insert(bin.node, bin.node + 100);
    b.prop(bin.node, "data-spar-drop", b.str(CARD));
    b.prop(bin.node, "aria-label", b.str(bin.name));
    if (bin.name === "Bin 4") {
      b.prop(bin.node, "aria-description", b.str("Holds the cards set aside"));
    }
    style(bin.node, `position:absolute;left:${20 + index * 120}px;top:120px;width:110px;height:100px;padding:8px;box-sizing:border-box;border-radius:8px;border:1px solid var(--spar-color-divider)`);
    b.listen(bin.node, "spar-dragenter", bin.enter).listen(bin.node, "spar-dragleave", bin.leave).listen(bin.node, "spar-drop", bin.drop);
    b.insert(1, bin.node);
  });
  await receive(browserPage, b.frame());
  await clearSent(browserPage);
  return b;
}

/** Swift's answer to the drag's start: every bin but Bin 3 refuses, each with its own reason. */
function refuseAllButBin3(b: FrameBuilder): Uint8Array {
  const refusing = bins.filter((bin) => bin.name !== "Bin 3");
  return b.push({ op: "refuseDrops", refusals: refusing.map((bin) => ({ node: bin.node, reason: b.sid(`${bin.name} is full`) })) }).frame();
}

const bin = (browserPage: Page, name: string) => destination(browserPage, name);
const binCardA = (browserPage: Page) => browserPage.locator("[data-spar-drag]", { hasText: "Card A" });

/** Presses Card A and moves the mouse past the threshold, over no bin; leaves the button down. */
async function pickUpBinCard(browserPage: Page): Promise<void> {
  const from = await center(binCardA(browserPage));
  await browserPage.mouse.move(from.x, from.y);
  await browserPage.mouse.down();
  await browserPage.mouse.move(from.x + 40, from.y + 20, { steps: 4 });
  await expect(binCardA(browserPage)).toHaveClass(/spar-dragging/);
}

test("Swift's verdicts mark each refusing bin at once with its reason, and leave the accepting one", async ({ page: browserPage }) => {
  const b = await mountBins(browserPage);
  await pickUpBinCard(browserPage);
  expect(await sent(browserPage)).toEqual([event(binCard.start, "spar-dragstart")]);
  await receive(browserPage, refuseAllButBin3(b));
  // Before the pointer comes over any of them, all four refusing bins show it.
  for (const each of bins) {
    if (each.name === "Bin 3") {
      await expect(bin(browserPage, each.name)).not.toHaveClass(/spar-drop-refused/);
      await expect(bin(browserPage, each.name)).not.toHaveAttribute("aria-description");
    } else {
      await expect(bin(browserPage, each.name)).toHaveClass(/spar-drop-refused/);
      await expect(bin(browserPage, each.name)).toHaveAttribute("aria-description", `${each.name} is full`);
      await expect(bin(browserPage, each.name)).toHaveAccessibleDescription(`${each.name} is full`);
    }
  }
  await expect(browserPage.locator(".spar-drop-refused")).toHaveCount(4);
  const opacity = (name: string) => bin(browserPage, name).evaluate((element) => Number(getComputedStyle(element).opacity));
  expect(await opacity("Bin 2")).toBeLessThan(1);
  expect(await opacity("Bin 3")).toBe(1);
  // Over a refusing bin it is targeted, and the pointer says no.
  const cursorOver = (name: string) => bin(browserPage, name).evaluate((element) => getComputedStyle(element).cursor);
  const second = await center(bin(browserPage, "Bin 2"));
  await browserPage.mouse.move(second.x, second.y, { steps: 6 });
  await expect(bin(browserPage, "Bin 2")).toHaveClass(/spar-drop-targeted/);
  expect(await cursorOver("Bin 2")).toBe("not-allowed");
  const third = await center(bin(browserPage, "Bin 3"));
  await browserPage.mouse.move(third.x, third.y, { steps: 6 });
  await expect(bin(browserPage, "Bin 3")).toHaveClass(/spar-drop-targeted/);
  expect(await cursorOver("Bin 3")).toBe("grabbing");
  await browserPage.mouse.move(second.x, second.y, { steps: 6 });
  await clearSent(browserPage);
  // Releasing on it drops nothing: the drag ends as refused.
  await browserPage.mouse.up();
  expect(await sent(browserPage)).toEqual([
    event(bins[1]!.leave, "spar-dragleave"),
    event(binCard.end, "spar-dragend", { value: "refused" }),
  ]);
  // Everything the refusals added is gone, and Bin 4's own description is back.
  await expect(browserPage.locator(".spar-drop-refused, .spar-drop-targeted, .spar-dragging")).toHaveCount(0);
  await expect(bin(browserPage, "Bin 2")).not.toHaveAttribute("aria-description");
  await expect(bin(browserPage, "Bin 4")).toHaveAttribute("aria-description", "Holds the cards set aside");
  expect(await browserPage.evaluate(() => document.documentElement.classList.contains("spar-drag-refusing"))).toBe(false);
});

test("until Swift's verdicts arrive, a bin takes the drop as any destination does", async ({ page: browserPage }) => {
  await mountBins(browserPage);
  await pickUpBinCard(browserPage);
  const second = await center(bin(browserPage, "Bin 2"));
  await browserPage.mouse.move(second.x, second.y, { steps: 6 });
  await browserPage.mouse.up();
  const messages = await sent(browserPage);
  expect(messages.map((message) => message["kind"])).toEqual(["spar-dragstart", "spar-dragenter", "spar-drop", "spar-dragend"]);
  expect(messages.at(-1)).toEqual(event(binCard.end, "spar-dragend", { value: "dropped" }));
});

test("a verdict that takes a refusal back makes the bin take the drop again", async ({ page: browserPage }) => {
  const b = await mountBins(browserPage);
  await pickUpBinCard(browserPage);
  await receive(browserPage, refuseAllButBin3(b));
  await receive(browserPage, b.push({ op: "refuseDrops", refusals: [{ node: bins[1]!.node, reason: 0 }] }).frame());
  await expect(bin(browserPage, "Bin 2")).not.toHaveClass(/spar-drop-refused/);
  await expect(bin(browserPage, "Bin 2")).not.toHaveAttribute("aria-description");
  await expect(browserPage.locator(".spar-drop-refused")).toHaveCount(3);
  const second = await center(bin(browserPage, "Bin 2"));
  await browserPage.mouse.move(second.x, second.y, { steps: 6 });
  await browserPage.mouse.up();
  expect((await sent(browserPage)).at(-1)).toEqual(event(binCard.end, "spar-dragend", { value: "dropped" }));
});

test("a refusal stays while Swift renders the bin's classes again mid-drag", async ({ page: browserPage }) => {
  const b = await mountBins(browserPage);
  await pickUpBinCard(browserPage);
  await receive(browserPage, refuseAllButBin3(b));
  await receive(browserPage, b.push({ op: "setClass", node: bins[0]!.node, classes: b.sid("spar-bin") }).frame());
  await expect(bin(browserPage, "Bin 1")).toHaveClass(/spar-drop-refused/);
  await browserPage.mouse.up();
});

test("the keyboard hears a bin's refusal, and Enter on it drops nothing", async ({ page: browserPage }) => {
  const b = await mountBins(browserPage);
  const card = binCardA(browserPage);
  await card.focus();
  await browserPage.keyboard.press("Space");
  const live = browserPage.locator("[aria-live=polite]");
  await expect(live).toHaveText("Picked up, 5 places to drop. Arrow keys choose a place, Enter drops, Escape cancels.");
  await receive(browserPage, refuseAllButBin3(b));
  await expect(browserPage.locator(".spar-drop-refused")).toHaveCount(4);
  await browserPage.keyboard.press("ArrowDown");
  await expect(live).toHaveText("Bin 1, refused: Bin 1 is full, drop place 1 of 5");
  await browserPage.keyboard.press("ArrowDown");
  await browserPage.keyboard.press("ArrowDown");
  await expect(live).toHaveText("Bin 3, drop place 3 of 5");
  await browserPage.keyboard.press("ArrowUp");
  await expect(live).toHaveText("Bin 2, refused: Bin 2 is full, drop place 2 of 5");
  await expect(bin(browserPage, "Bin 2")).toHaveClass(/spar-drop-targeted/);
  await browserPage.keyboard.press("Enter");
  await expect(live).toHaveText("Not dropped. Bin 2, refused: Bin 2 is full.");
  await expect(card).toBeFocused();
  const messages = await sent(browserPage);
  expect(messages.some((message) => message["kind"] === "spar-drop")).toBe(false);
  expect(messages.at(-2)).toEqual(event(bins[1]!.leave, "spar-dragleave"));
  expect(messages.at(-1)).toEqual(event(binCard.end, "spar-dragend", { value: "refused" }));
  await expect(browserPage.locator(".spar-drop-refused, .spar-drop-targeted, .spar-dragging")).toHaveCount(0);
});

test("a verdict for the bin the keyboard is on is read out when it arrives", async ({ page: browserPage }) => {
  const b = await mountBins(browserPage);
  await binCardA(browserPage).focus();
  await browserPage.keyboard.press("Space");
  await browserPage.keyboard.press("ArrowDown");
  const live = browserPage.locator("[aria-live=polite]");
  await expect(live).toHaveText("Bin 1, drop place 1 of 5");
  await receive(browserPage, refuseAllButBin3(b));
  await expect(live).toHaveText("Bin 1, refused: Bin 1 is full");
  await browserPage.keyboard.press("Escape");
});

for (const scheme of ["light", "dark"] as const) {
  test(`refusing bins and a targeted refusing bin in ${scheme} mode`, async ({ page: browserPage }) => {
    await browserPage.emulateMedia({ colorScheme: scheme, reducedMotion: "reduce" });
    const b = await mountBins(browserPage);
    await browserPage.evaluate(() => document.fonts.ready);
    await pickUpBinCard(browserPage);
    await receive(browserPage, refuseAllButBin3(b));
    const second = await center(bin(browserPage, "Bin 2"));
    await browserPage.mouse.move(second.x, second.y + 30, { steps: 6 });
    await expect(bin(browserPage, "Bin 2")).toHaveClass(/spar-drop-targeted/);
    await expect(browserPage).toHaveScreenshot(`drag-refused-${scheme}.png`, { clip: { x: 0, y: 0, width: 640, height: 240 } });
    await browserPage.mouse.up();
  });
}
