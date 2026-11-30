import { expect, test, type Page } from "@playwright/test";
import { decodeFrame } from "../src/decode.ts";
import { FrameBuilder } from "../test/encode.ts";
import { fixture, openRenderer } from "./harness.ts";

/**
 * Sliders, from `Tests/VisualFixtures/sliders.bin`: screenshots in light and dark with keyboard
 * focus, the fill and the sizes, keyboard stepping, and drags against a page that answers late.
 * The unit tests for the module are in `test/sliders.test.ts`; this is the engines' side:
 * the order of pointer, key, input and change events, the track drawn from tokens, and what
 * the thumb does while Swift is slow.
 */

const frame = fixture("VisualFixtures/sliders.bin");

/** What the fixture defines: its strings, and the node and handler of each slider by its name. */
function inspect() {
  const { ops } = decodeFrame(frame);
  const strings = new Map<number, string>();
  for (const op of ops) {
    if (op.op === "defineString") {
      strings.set(op.sid, op.value);
    }
  }
  const nodes = new Map<string, number>();
  const handlers = new Map<number, number>();
  for (const op of ops) {
    if (op.op === "setProp" && strings.get(op.key) === "aria-label" && op.value.type === "string") {
      nodes.set(strings.get(op.value.sid) ?? "", op.node);
    }
    if (op.op === "listen" && strings.get(op.event) === "input") {
      handlers.set(op.node, op.handler);
    }
  }
  return { stringCount: strings.size, nodes, handlers };
}

interface Logged {
  time: number;
  message: { t: string; kind?: string; value?: string; seq?: number };
}

/**
 * Mounts the fixture. With a `delay`, the page plays Swift on a slow connection: each `input`
 * report is answered, after the delay, with `setInputValue` carrying the value it reported
 * and its `seq`, as Swift does when the binding ends up holding what the page already shows.
 */
async function open(page: Page, delay: number | null = null): Promise<void> {
  await openRenderer(page);
  const { stringCount, nodes } = inspect();
  // A builder that carries on numbering strings where the fixture's frame left off.
  const builder = new FrameBuilder();
  for (let index = 0; index < stringCount; index++) {
    builder.sid(`pad ${index}`);
  }
  builder.frame();
  await page.exposeFunction("sparAnswer", (node: number, value: string, seq: number) => {
    const answer = builder.push({ op: "setInputValue", node, value: builder.sid(value), seq }).frame();
    return [...answer];
  });
  const errors = await page.evaluate(
    ({ frame, delay, nodes }) => {
      const root = document.getElementById("root") as HTMLElement;
      root.style.width = "auto";
      root.style.height = "auto";
      const log: unknown[] = [];
      const w = window as unknown as Record<string, unknown>;
      w["__log"] = log;
      const Renderer = w["SparRenderer"] as new (options: object) => {
        receive(frame: Uint8Array): unknown[];
      };
      const volume = nodes["Volume"];
      const send = (text: string) => {
        const message = JSON.parse(text) as { t: string; kind?: string; value?: string; seq?: number };
        log.push({ time: performance.now(), message });
        if (delay !== null && message.kind === "input") {
          const { value, seq } = message;
          setTimeout(async () => {
            const answer = await (w["sparAnswer"] as (...args: unknown[]) => Promise<number[]>)(volume, value, seq);
            renderer.receive(new Uint8Array(answer));
          }, delay);
        }
      };
      const renderer = new Renderer({ root, send });
      return renderer.receive(new Uint8Array(frame));
    },
    { frame: [...frame], delay, nodes: Object.fromEntries(nodes) },
  );
  expect(errors).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

const log = (page: Page) => page.evaluate(() => (window as unknown as { __log: Logged[] }).__log);

/** The messages a slider's page sent, as short text. */
async function sent(page: Page): Promise<string[]> {
  return (await log(page)).map(({ message }) =>
    message.kind === "input" ? `input ${message.value}` : `${message.kind} ${message.value}`,
  );
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 560, height: 760 } });

    test.beforeEach(async ({ page }) => open(page));

    test("sliders", async ({ page }) => {
      await expect(page.locator("#root")).toHaveScreenshot(`sliders-${scheme}.png`);
    });

    test("keyboard focus on a slider", async ({ page }) => {
      await page.keyboard.press("Shift");
      const volume = page.getByRole("slider", { name: "Volume" });
      await volume.focus();
      await expect(volume).toBeFocused();
      await expect(page.locator("#root")).toHaveScreenshot(`sliders-focus-${scheme}.png`);
    });
  });
}

test.describe("geometry and accessibility", () => {
  test.use({ colorScheme: "light", viewport: { width: 560, height: 760 } });
  test.beforeEach(async ({ page }) => open(page));

  const fill = (page: Page, name: string) =>
    page.getByRole("slider", { name }).evaluate((element) => (element as HTMLElement).style.getPropertyValue("--spar-slider-fill"));

  test("the fill follows each slider's value", async ({ page }) => {
    expect(await fill(page, "Empty")).toBe("0");
    expect(await fill(page, "Volume")).toBe("40");
    expect(await fill(page, "Full")).toBe("100");
    expect(await fill(page, "Level")).toBe("25");
    expect(await fill(page, "Price")).toBe("25");
    expect(await fill(page, "Brightness")).toBe("60");
    expect(await fill(page, "Spoken")).toBe("50");
  });

  test("a slider is as tall as a control and a range input", async ({ page }) => {
    const heights: number[] = [];
    for (const name of ["Small", "Volume", "Large"]) {
      const slider = page.getByRole("slider", { name });
      expect(await slider.getAttribute("type")).toBe("range");
      heights.push((await slider.boundingBox())?.height ?? 0);
    }
    expect(heights).toEqual([24, 32, 40]);
  });

  test("labels sit either side of the track and the spoken value reaches the input", async ({ page }) => {
    const slider = page.getByRole("slider", { name: "Spoken" });
    await expect(slider).toHaveAttribute("aria-valuetext", "three of five");
    const input = await slider.boundingBox();
    const low = await page.getByText("1", { exact: true }).first().boundingBox();
    const high = await page.getByText("5", { exact: true }).first().boundingBox();
    expect((low?.x ?? 0) + (low?.width ?? 0)).toBeLessThanOrEqual(input?.x ?? 0);
    expect(high?.x ?? 0).toBeGreaterThanOrEqual((input?.x ?? 0) + (input?.width ?? 0));
    // The row has no role and no label of its own.
    const row = page.locator(".spar-slider-row").nth(1);
    expect(await row.getAttribute("aria-valuetext")).toBeNull();
    expect(await row.getAttribute("aria-label")).toBeNull();
  });

  test("a disabled slider takes no focus", async ({ page }) => {
    const disabled = page.getByRole("slider", { name: "Disabled" });
    await expect(disabled).toBeDisabled();
  });
});

test.describe("keyboard", () => {
  test.use({ colorScheme: "light", viewport: { width: 560, height: 760 } });
  test.beforeEach(async ({ page }) => open(page));

  test("an arrow key is one editing, with the value reported before it ends", async ({ page }) => {
    const volume = page.getByRole("slider", { name: "Volume" });
    await volume.focus();
    await page.keyboard.press("ArrowRight");
    await expect.poll(() => sent(page)).toEqual(["spar-editing begin", "input 41", "spar-editing end"]);
    expect(await volume.inputValue()).toBe("41");
    expect(await fillOf(page)).toBe("41");
  });

  test("Home, End and the page keys step the thumb", async ({ page }) => {
    const volume = page.getByRole("slider", { name: "Volume" });
    await volume.focus();
    await page.keyboard.press("End");
    expect(await volume.inputValue()).toBe("100");
    await page.keyboard.press("Home");
    expect(await volume.inputValue()).toBe("0");
    await page.keyboard.press("PageUp");
    expect(Number(await volume.inputValue())).toBeGreaterThan(0);
    await expect.poll(async () => (await sent(page)).filter((entry) => entry === "spar-editing begin").length).toBe(3);
    await expect.poll(async () => (await sent(page)).filter((entry) => entry === "spar-editing end").length).toBe(3);
  });

  test("Tab leaving the slider ends the editing", async ({ page }) => {
    const volume = page.getByRole("slider", { name: "Volume" });
    await volume.focus();
    await page.keyboard.down("ArrowRight");
    await page.keyboard.press("Tab");
    await page.keyboard.up("ArrowRight");
    const entries = await sent(page);
    expect(entries.filter((entry) => entry === "spar-editing begin")).toHaveLength(1);
    expect(entries.filter((entry) => entry === "spar-editing end")).toHaveLength(1);
    expect(entries.at(-1)).toBe("spar-editing end");
  });
});

const fillOf = (page: Page) =>
  page.getByRole("slider", { name: "Volume" }).evaluate((element) => (element as HTMLElement).style.getPropertyValue("--spar-slider-fill"));

test.describe("dragging", () => {
  test.use({ colorScheme: "light", viewport: { width: 560, height: 760 } });

  /** Where along the input's width the thumb's center is at `fraction`, for a 16 px thumb. */
  async function drag(page: Page, from: number, to: number, moves: number, pause: number) {
    const volume = page.getByRole("slider", { name: "Volume" });
    const box = (await volume.boundingBox()) as { x: number; y: number; width: number; height: number };
    const x = (fraction: number) => box.x + 8 + fraction * (box.width - 16);
    const y = box.y + box.height / 2;
    const values: number[] = [];
    await page.mouse.move(x(from), y);
    await page.mouse.down();
    for (let index = 1; index <= moves; index++) {
      await page.mouse.move(x(from + ((to - from) * index) / moves), y);
      // The thumb is the page's: it is where the pointer is, with no wait for Swift.
      values.push(Number(await volume.inputValue()));
      await page.waitForTimeout(pause);
    }
    await page.mouse.up();
    return values;
  }

  for (const [name, delay] of [["with no answers", null], ["with answers 150 ms late", 150]] as const) {
    test(`a drag ${name}: the thumb never waits, reports are ordered and the final value is exact`, async ({ page }) => {
      await open(page, delay);
      const values = await drag(page, 0.1, 0.9, 80, 12);
      // The thumb followed the pointer all the way and was never pulled back by an answer.
      expect(values.every((value, index) => index === 0 || value >= (values[index - 1] ?? 0))).toBe(true);
      expect(values.at(-1)).toBe(90);
      await expect.poll(async () => (await sent(page)).at(-1)).toBe("spar-editing end");
      if (delay !== null) {
        await page.waitForTimeout(delay + 200);
      }
      const entries = await sent(page);
      expect(entries.filter((entry) => entry === "spar-editing begin")).toHaveLength(1);
      expect(entries.filter((entry) => entry === "spar-editing end")).toHaveLength(1);
      expect(entries[0]).toBe("spar-editing begin");
      expect(entries.at(-1)).toBe("spar-editing end");
      // The last report is the exact final value, and comes before the end.
      expect(entries.at(-2)).toBe("input 90");
      const inputs = (await log(page)).filter(({ message }) => message.kind === "input");
      const reported = inputs.map(({ message }) => Number(message.value));
      expect(reported.every((value, index) => index === 0 || value >= (reported[index - 1] ?? 0))).toBe(true);
      expect(inputs.map(({ message }) => message.seq)).toEqual(inputs.map((_, index) => index + 1));
      const volume = page.getByRole("slider", { name: "Volume" });
      expect(await volume.inputValue()).toBe("90");
      expect(await fillOf(page)).toBe("90");
    });
  }

  test("a drag stays far under the server's message limit", async ({ page }) => {
    await open(page);
    // Moves as fast as the engine takes them for about two seconds.
    const volume = page.getByRole("slider", { name: "Volume" });
    const box = (await volume.boundingBox()) as { x: number; y: number; width: number; height: number };
    await page.mouse.move(box.x + 20, box.y + box.height / 2);
    await page.mouse.down();
    const start = Date.now();
    let index = 0;
    while (Date.now() - start < 2000) {
      index += 1;
      await page.mouse.move(box.x + 20 + (index % 2 === 0 ? 0 : 200), box.y + box.height / 2);
    }
    await page.mouse.up();
    await expect.poll(async () => (await sent(page)).at(-1)).toBe("spar-editing end");
    const times = (await log(page)).map(({ time }) => time);
    let busiest = 0;
    for (const [at, time] of times.entries()) {
      busiest = Math.max(busiest, times.slice(at).filter((other) => other < time + 1000).length);
    }
    // The server allows 200 a second; a slider reports at most one per 16 ms, 63 a second.
    expect(busiest).toBeLessThanOrEqual(66);
    expect(times.length).toBeGreaterThan(10);
  });

  test("a click on the track jumps the thumb and is one editing", async ({ page }) => {
    await open(page);
    const volume = page.getByRole("slider", { name: "Volume" });
    const box = (await volume.boundingBox()) as { x: number; y: number; width: number; height: number };
    await page.mouse.click(box.x + 8 + 0.75 * (box.width - 16), box.y + box.height / 2);
    await expect.poll(async () => (await sent(page)).at(-1)).toBe("spar-editing end");
    const entries = await sent(page);
    expect(entries.filter((entry) => entry === "spar-editing begin")).toHaveLength(1);
    expect(entries.at(-2)).toBe("input 75");
  });

  test("a press and release in place is a begin and an end", async ({ page }) => {
    await open(page);
    const volume = page.getByRole("slider", { name: "Volume" });
    const box = (await volume.boundingBox()) as { x: number; y: number; width: number; height: number };
    // The thumb sits at 40: pressing on it moves nothing.
    await page.mouse.click(box.x + 8 + 0.4 * (box.width - 16), box.y + box.height / 2);
    await expect.poll(() => sent(page)).toContain("spar-editing end");
    const entries = await sent(page);
    expect(entries.filter((entry) => entry === "spar-editing begin")).toHaveLength(1);
    expect(entries.filter((entry) => entry === "spar-editing end")).toHaveLength(1);
  });
});
