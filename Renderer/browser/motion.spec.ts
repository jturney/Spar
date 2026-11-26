import { expect, type Page, test } from "@playwright/test";
import { FrameBuilder } from "../test/encode.ts";
import { openRenderer } from "./harness.ts";

/**
 * Motion in real engines: entering, leaving, coming back, moving and resizing in an animated
 * segment, and none of it with reduced motion. Animations are paused halfway to look at them,
 * then finished, so nothing here depends on timing.
 */

const tokens = { type: "null" } as const;
const float = (value: number) => {
  const view = new DataView(new ArrayBuffer(8));
  view.setFloat64(0, value);
  return { type: "float" as const, value, bits: view.getBigUint64(0).toString(16).padStart(16, "0") };
};

/** A column (node 2) of three 40-pixel rows, nodes 3 to 5. */
async function column(page: Page): Promise<FrameBuilder> {
  await openRenderer(page);
  await page.evaluate(() => {
    const root = document.getElementById("root") as HTMLElement;
    const state = window as unknown as { messages: string[]; renderer: { receive(frame: Uint8Array): unknown[] } };
    state.messages = [];
    const Renderer = (window as unknown as { SparRenderer: new (options: object) => typeof state.renderer }).SparRenderer;
    state.renderer = new Renderer({ root, send: (message: string) => state.messages.push(message) });
  });
  const builder = new FrameBuilder();
  builder.create(2, "div").prop(2, "style", builder.str("display: flex; flex-direction: column; position: relative; width: 300px"));
  for (const node of [3, 4, 5]) {
    builder.create(node, "div").prop(node, "style", builder.str("height: 40px; flex: none")).prop(node, "id", builder.str(`row${node}`)).insert(2, node);
  }
  await send(page, builder.insert(1, 2).frame());
  return builder;
}

async function send(page: Page, frame: Uint8Array): Promise<void> {
  const errors = await page.evaluate((bytes) => {
    const state = window as unknown as { renderer: { receive(frame: Uint8Array): unknown[] } };
    return state.renderer.receive(new Uint8Array(bytes)).length;
  }, [...frame]);
  expect(errors).toBe(0);
}

/** Pauses every animation at `fraction` of its duration. */
async function pauseAt(page: Page, fraction: number): Promise<number> {
  return page.evaluate((fraction) => {
    const animations = document.getAnimations();
    for (const animation of animations) {
      animation.pause();
      const duration = Number(animation.effect?.getComputedTiming().duration ?? 0);
      animation.currentTime = duration * fraction;
    }
    return animations.length;
  }, fraction);
}

async function finishAll(page: Page): Promise<void> {
  await page.evaluate(async () => {
    for (const animation of document.getAnimations()) {
      animation.finish();
    }
    await new Promise((resolve) => setTimeout(resolve, 0));
  });
}

const top = (page: Page, id: string) =>
  page.evaluate((id) => {
    const element = document.getElementById(id) as HTMLElement;
    const parent = element.parentElement as HTMLElement;
    return Math.round(element.getBoundingClientRect().top - parent.getBoundingClientRect().top);
  }, id);

const opacity = (page: Page, id: string) =>
  page.evaluate((id) => Number(getComputedStyle(document.getElementById(id) as HTMLElement).opacity), id);

const messages = (page: Page) => page.evaluate(() => (window as unknown as { messages: string[] }).messages.map((text) => JSON.parse(text) as unknown));

test("an entering row fades in while the rows below slide down to make room", async ({ page }) => {
  const builder = await column(page);
  builder.push({ op: "animate", scope: 2, duration: float(0.4), bounce: float(0) });
  builder.create(6, "div").prop(6, "style", builder.str("height: 40px; flex: none")).prop(6, "id", builder.str("row6")).insert(2, 6, 4);
  await send(page, builder.frame());

  // The new row, the two rows below it, and the column growing.
  expect(await pauseAt(page, 0.5)).toBe(4);
  const entering = await opacity(page, "row6");
  expect(entering).toBeGreaterThan(0);
  expect(entering).toBeLessThan(1);
  // Row 4 is now at 80, and on its way from 40.
  const halfway = await top(page, "row4");
  expect(halfway).toBeGreaterThan(40);
  expect(halfway).toBeLessThan(80);
  expect(await top(page, "row3")).toBe(0);

  await finishAll(page);
  expect(await top(page, "row4")).toBe(80);
  expect(await top(page, "row5")).toBe(120);
  expect(await opacity(page, "row6")).toBe(1);
  expect(await page.evaluate(() => document.getAnimations().length)).toBe(0);
});

test("a leaving row fades out where it was, out of flow, then is reported left", async ({ page }) => {
  const builder = await column(page);
  await send(page, builder.push({ op: "animate", scope: 2, duration: tokens, bounce: tokens }).push({ op: "leave", node: 4 }).frame());

  const leaving = await page.evaluate(() => {
    const element = document.getElementById("row4") as HTMLElement;
    return { position: getComputedStyle(element).position, inert: element.hasAttribute("inert"), hidden: element.getAttribute("aria-hidden") };
  });
  expect(leaving).toEqual({ position: "absolute", inert: true, hidden: "true" });
  // The leaving row, the row below it, and the column shrinking.
  expect(await pauseAt(page, 0.5)).toBe(3);
  expect(await top(page, "row4")).toBe(40);
  const fading = await opacity(page, "row4");
  expect(fading).toBeGreaterThan(0);
  expect(fading).toBeLessThan(1);
  const closing = await top(page, "row5");
  expect(closing).toBeGreaterThan(40);
  expect(closing).toBeLessThan(80);
  expect(await messages(page)).toEqual([]);

  await finishAll(page);
  expect(await top(page, "row5")).toBe(40);
  expect(await messages(page)).toEqual([{ t: "left", nodes: [4] }]);
  await send(page, builder.push({ op: "remove", node: 4 }).frame());
  expect(await page.locator("#row4").count()).toBe(0);
});

test("a row that comes back while it leaves returns from where its exit got to", async ({ page }) => {
  const builder = await column(page);
  await send(page, builder.push({ op: "animate", scope: 2, duration: float(0.4), bounce: float(0) }).push({ op: "leave", node: 4 }).frame());
  await pauseAt(page, 0.5);
  const faded = await opacity(page, "row4");

  await send(page, builder.push({ op: "animate", scope: 2, duration: float(0.4), bounce: float(0) }).insert(2, 4, 5).frame());
  const returned = await page.evaluate(() => {
    const element = document.getElementById("row4") as HTMLElement;
    return { position: getComputedStyle(element).position, inert: element.hasAttribute("inert") };
  });
  expect(returned).toEqual({ position: "static", inert: false });
  // The reversed exit starts where the exit stopped, not from nothing.
  expect(Math.abs((await opacity(page, "row4")) - faded)).toBeLessThan(0.05);

  await finishAll(page);
  expect(await opacity(page, "row4")).toBe(1);
  expect(await top(page, "row4")).toBe(40);
  expect(await top(page, "row5")).toBe(80);
  expect(await messages(page)).toEqual([]);
});

test("moved rows slide from their old places to their new ones", async ({ page }) => {
  const builder = await column(page);
  await send(page, builder.push({ op: "animate", scope: 2, duration: float(0.4), bounce: float(0.2) }).insert(2, 5, 3).frame());
  // Early on: a bouncy spring reaches its place well before it settles.
  await pauseAt(page, 0.1);
  const moving = await top(page, "row5");
  expect(moving).toBeGreaterThan(0);
  expect(moving).toBeLessThan(80);
  await finishAll(page);
  expect([await top(page, "row5"), await top(page, "row3"), await top(page, "row4")]).toEqual([0, 40, 80]);
});

test("a resized element grows from its old size; a change before the segment doesn't animate", async ({ page }) => {
  const builder = await column(page);
  builder.push({ op: "setStyle", node: 3, key: builder.sid("height"), value: builder.str("60px") });
  builder.push({ op: "animate", scope: 2, duration: float(0.4), bounce: float(0) });
  builder.push({ op: "setStyle", node: 5, key: builder.sid("height"), value: builder.str("100px") });
  await send(page, builder.frame());
  await pauseAt(page, 0.5);
  const heights = await page.evaluate(() =>
    ["row3", "row5"].map((id) => Math.round((document.getElementById(id) as HTMLElement).getBoundingClientRect().height)));
  expect(heights[0]).toBe(60);
  expect(heights[1]).toBeGreaterThan(40);
  expect(heights[1]).toBeLessThan(100);
  await finishAll(page);
  expect(await page.evaluate(() => (document.getElementById("row5") as HTMLElement).getBoundingClientRect().height)).toBe(100);
});

test("with reduced motion, every change is immediate", async ({ page }) => {
  await page.emulateMedia({ reducedMotion: "reduce" });
  const builder = await column(page);
  builder.push({ op: "animate", scope: 2, duration: float(0.4), bounce: float(0) });
  builder.create(6, "div").prop(6, "id", builder.str("row6")).insert(2, 6, 3);
  builder.insert(2, 5, 3).push({ op: "leave", node: 4 });
  builder.push({ op: "setStyle", node: 3, key: builder.sid("height"), value: builder.str("80px") });
  await send(page, builder.frame());
  expect(await page.evaluate(() => document.getAnimations().length)).toBe(0);
  expect(await page.evaluate(() => getComputedStyle(document.getElementById("row4") as HTMLElement).display)).toBe("none");
  await page.evaluate(() => new Promise((resolve) => setTimeout(resolve, 0)));
  expect(await messages(page)).toEqual([{ t: "left", nodes: [4] }]);
});

test("a hidden page ends its animations, and animates nothing while hidden", async ({ page }) => {
  const builder = await column(page);
  await send(page, builder.push({ op: "animate", scope: 2, duration: float(0.4), bounce: float(0) }).push({ op: "leave", node: 4 }).frame());
  await pauseAt(page, 0.5);
  expect(await messages(page)).toEqual([]);

  // The page's animation clock stands still while it's hidden, so an exit would never end.
  await page.evaluate(async () => {
    Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "hidden" });
    document.dispatchEvent(new Event("visibilitychange"));
    await new Promise((resolve) => setTimeout(resolve, 0));
  });
  expect(await messages(page)).toEqual([{ t: "left", nodes: [4] }]);
  expect(await page.evaluate(() => document.getAnimations().filter((each) => each.playState === "running" || each.playState === "paused").length)).toBe(0);

  await send(page, builder.push({ op: "remove", node: 4 }).frame());
  await send(page, builder.push({ op: "animate", scope: 2, duration: float(0.4), bounce: float(0) }).insert(2, 5, 3).push({ op: "leave", node: 3 }).frame());
  expect(await page.evaluate(() => document.getAnimations().filter((each) => each.playState === "running").length)).toBe(0);
  await page.evaluate(() => new Promise((resolve) => setTimeout(resolve, 0)));
  expect(await messages(page)).toEqual([{ t: "left", nodes: [4] }, { t: "left", nodes: [3] }]);
});
