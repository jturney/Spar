import { expect, test, type Locator, type Page } from "@playwright/test";
import { fixture, openRenderer } from "./harness.ts";

/**
 * `ViewThatFits`, from `Tests/VisualFixtures/fits.bin`: two rows of a list of cities in a
 * vertical scroll view, each a `ViewThatFits(in: .horizontal)` of three layouts, the widest with
 * a sparkline, then without it, then with the temperature under the name. The page chooses, so
 * these tests change the width, and the text, and look at which layout is shown.
 */

test.use({ colorScheme: "light", viewport: { width: 700, height: 500 } });

const wide = 0;
const medium = 1;
const narrow = 2;

/** Opens the page, applies the mount frame in a root `width` wide and 400 high. */
async function open(page: Page, width: number): Promise<void> {
  await openRenderer(page);
  await page.evaluate(() => document.fonts.ready);
  const messages = await page.evaluate(
    ({ frame, width }) => {
      const root = document.getElementById("root") as HTMLElement;
      root.style.width = `${width}px`;
      root.style.height = "400px";
      const messages: string[] = [];
      const Renderer = (window as unknown as { SparRenderer: new (options: object) => { receive(frame: Uint8Array): unknown[] } }).SparRenderer;
      const renderer = new Renderer({ root, send: (message: string) => messages.push(message) });
      (window as unknown as { renderer: typeof renderer }).renderer = renderer;
      renderer.receive(new Uint8Array(frame));
      return messages;
    },
    { frame: [...fixture("VisualFixtures/fits.bin")], width },
  );
  expect(messages).toEqual([]);
}

async function resize(page: Page, width: number): Promise<void> {
  await page.evaluate((width) => {
    (document.getElementById("root") as HTMLElement).style.width = `${width}px`;
  }, width);
  // The choice is made in the frame that lays out the new width.
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
}

/** The index of each row's shown layout: the candidates of a row that are not hidden. */
async function shown(page: Page): Promise<number[][]> {
  return page.evaluate(() =>
    [...document.querySelectorAll(".spar-fits")].map((row) =>
      [...row.children].filter((child) => !child.classList.contains("spar-fits-probe")).flatMap((child, index) => (child.hasAttribute("hidden") ? [] : [index])),
    ),
  );
}

const rows = (page: Page): Locator => page.locator(".spar-fits");

test("the wide layout is shown where it fits", async ({ page }) => {
  await open(page, 600);
  expect(await shown(page)).toEqual([[wide], [wide]]);
});

test("the layout without the sparkline is shown at a middle width", async ({ page }) => {
  await open(page, 250);
  expect(await shown(page)).toEqual([[medium], [medium]]);
});

test("the stacked layout is shown at a narrow width", async ({ page }) => {
  await open(page, 200);
  expect(await shown(page)).toEqual([[narrow], [narrow]]);
});

test("the last layout is shown when none fits", async ({ page }) => {
  await open(page, 100);
  expect(await shown(page)).toEqual([[narrow], [narrow]]);
});

test("the layouts that are not shown are out of the layout and the accessibility tree", async ({ page }) => {
  await open(page, 600);
  for (const row of await rows(page).all()) {
    const candidates = await row.locator("> :not(.spar-fits-probe)").all();
    expect(candidates).toHaveLength(3);
    await expect(candidates[0] as Locator).toBeVisible();
    for (const hidden of candidates.slice(1)) {
      await expect(hidden).toBeHidden();
      expect(await hidden.evaluate((element) => getComputedStyle(element).display)).toBe("none");
    }
  }
  // Each row has one Open button the accessibility tree knows, not one for each layout.
  await expect(page.getByRole("button", { name: "Open" })).toHaveCount(2);
  expect((await page.locator("#root").ariaSnapshot()).match(/21 degrees/g)).toHaveLength(2);
  await resize(page, 200);
  await expect(page.getByRole("button", { name: "Open" })).toHaveCount(2);
  expect(await page.getByRole("button", { name: "Open" }).first().evaluate((button) => button.closest(".spar-fits > *")?.hasAttribute("hidden"))).toBe(false);
});

test("a hidden layout takes no focus", async ({ page }) => {
  await open(page, 600);
  const tabbable = await page.evaluate(() => {
    const names: string[] = [];
    for (const button of document.querySelectorAll<HTMLElement>("button")) {
      if (button.closest("[hidden]") === null) {
        names.push(button.textContent ?? "");
      }
    }
    return names;
  });
  expect(tabbable).toEqual(["Open", "Open"]);
  await page.keyboard.press("Tab");
  await page.keyboard.press("Tab");
  await page.keyboard.press("Tab");
  expect(await page.evaluate(() => document.activeElement?.closest("[hidden]") ?? null)).toBeNull();
});

test("a narrower container changes the choice, and a wider one changes it back", async ({ page }) => {
  await open(page, 600);
  const choices: number[] = [];
  for (const width of [600, 250, 200, 250, 600, 200, 600]) {
    await resize(page, width);
    const [first, second] = await shown(page);
    expect(first).toEqual(second);
    choices.push(first?.[0] ?? -1);
  }
  expect(choices).toEqual([wide, medium, narrow, medium, wide, narrow, wide]);
});

test("the choice is made in the frame that lays out the change, before it is painted", async ({ page }) => {
  await open(page, 600);
  // A resize observer made after the renderer's runs after it in the same frame, and sees the
  // layout it chose; a frame later would be a frame that painted the wrong one.
  const seen = await page.evaluate(
    () =>
      new Promise<number[][]>((done) => {
        const root = document.getElementById("root") as HTMLElement;
        const row = document.querySelector(".spar-fits") as HTMLElement;
        const observer = new ResizeObserver(() => {
          observer.disconnect();
          done([...document.querySelectorAll(".spar-fits")].map((fits) => [...fits.children].filter((child) => !child.classList.contains("spar-fits-probe")).flatMap((child, index) => (child.hasAttribute("hidden") ? [] : [index]))));
        });
        observer.observe(row);
        root.style.width = "200px";
      }),
  );
  expect(seen).toEqual([[narrow], [narrow]]);
});

test("content that changes inside a layout changes the choice, before the next paint", async ({ page }) => {
  await open(page, 600);
  expect(await shown(page)).toEqual([[wide], [wide]]);
  const during = await page.evaluate(async () => {
    const state = () => [...document.querySelectorAll(".spar-fits")].map((fits) => [...fits.children].filter((child) => !child.classList.contains("spar-fits-probe")).flatMap((child, index) => (child.hasAttribute("hidden") ? [] : [index])));
    // The same text in every layout of the first row, as a frame from Swift sets it.
    for (const text of document.querySelectorAll(".spar-fits:first-of-type .spar-text")) {
      if (text.textContent === "Lisbon") {
        text.textContent = "Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch";
      }
    }
    await Promise.resolve();
    return state();
  });
  // After a microtask, which is before the frame is rendered, the first row has moved on.
  expect(during[0]?.[0]).not.toBe(wide);
  expect(during[1]).toEqual([wide]);
});

test("a longer name in a frame from the app changes one row only", async ({ page }) => {
  await open(page, 600);
  await page.evaluate((frame) => {
    (window as unknown as { renderer: { receive(frame: Uint8Array): unknown[] } }).renderer.receive(new Uint8Array(frame));
  }, [...fixture("VisualFixtures/fits-longer-city.bin")]);
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(done)));
  await expect(page.getByText("Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch")).toHaveCount(3);
  const [first, second] = await shown(page);
  expect(first?.[0]).not.toBe(wide);
  expect(second).toEqual([wide]);
});

test("nothing overlaps in the layout shown, at any width that fits it", async ({ page }) => {
  await open(page, 600);
  for (const width of [600, 400, 300, 250, 230, 200, 170]) {
    await resize(page, width);
    const problems = await page.evaluate(() => {
      const found: string[] = [];
      for (const row of document.querySelectorAll<HTMLElement>(".spar-fits")) {
        const shownChild = [...row.children].find((child) => !child.hasAttribute("hidden") && !child.classList.contains("spar-fits-probe")) as HTMLElement;
        const box = row.getBoundingClientRect();
        const leaves = [...shownChild.querySelectorAll<HTMLElement>(".spar-text, button, .spar-frame")].filter((element) => element.getClientRects().length > 0 && element.querySelector(".spar-text, button") === null);
        const rects = leaves.map((leaf) => leaf.getBoundingClientRect());
        rects.forEach((rect, index) => {
          if (rect.right > box.right + 0.5) {
            found.push(`${leaves[index]?.textContent} overflows its row by ${rect.right - box.right}`);
          }
          rects.forEach((other, next) => {
            if (next <= index) {
              return;
            }
            const across = Math.min(rect.right, other.right) - Math.max(rect.left, other.left);
            const down = Math.min(rect.bottom, other.bottom) - Math.max(rect.top, other.top);
            if (across > 0.5 && down > 0.5) {
              found.push(`${leaves[index]?.textContent} overlaps ${leaves[next]?.textContent}`);
            }
          });
        });
      }
      return found;
    });
    // Narrower than the last layout's own width, nothing fits and the row overflows its box.
    {
      expect(problems, `at ${width}`).toEqual([]);
    }
  }
});

test("a row is as tall as the layout shown", async ({ page }) => {
  await open(page, 600);
  const heightAt = async (width: number) => {
    await resize(page, width);
    return rows(page).first().evaluate((row) => row.getBoundingClientRect().height);
  };
  const wideHeight = await heightAt(600);
  // One row of the wide layout, not the three layouts stacked.
  expect(wideHeight).toBeLessThan(70);
  const narrowHeight = await heightAt(200);
  expect(narrowHeight).toBeGreaterThan(wideHeight);
  expect(await heightAt(600)).toBe(wideHeight);
});

test("resizing raises no page error", async ({ page }) => {
  const problems: string[] = [];
  page.on("pageerror", (error) => problems.push(error.message));
  page.on("console", (message) => {
    if (message.type() === "error" || message.type() === "warning") {
      problems.push(message.text());
    }
  });
  await open(page, 600);
  for (const width of [200, 600, 250, 100, 600]) {
    await resize(page, width);
  }
  expect(problems).toEqual([]);
});

/** A renderer on `#root` with a layout written by hand, as the runtime would write it, in a root of the given size. */
async function openMarkup(page: Page, html: string, size: { width: number; height: number }): Promise<void> {
  await openRenderer(page);
  await page.evaluate(() => document.fonts.ready);
  await page.evaluate(
    ({ html, size }) => {
      const root = document.getElementById("root") as HTMLElement;
      root.style.width = `${size.width}px`;
      root.style.height = `${size.height}px`;
      const Renderer = (window as unknown as { SparRenderer: new (options: object) => unknown }).SparRenderer;
      new Renderer({ root, send: () => {} });
      root.innerHTML = html;
    },
    { html, size },
  );
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(done)));
}

const block = (height: number, label: string): string => `<div class="spar-frame spar-sized-v" style="height:${height}px;width:40px">${label}</div>`;

async function setRootHeight(page: Page, height: number): Promise<void> {
  await page.evaluate((height) => ((document.getElementById("root") as HTMLElement).style.height = `${height}px`), height);
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
}

test("a view measured vertically picks by the height it is offered", async ({ page }) => {
  const html = `<div class="spar-vstack spar-align-leading spar-fill-v"><div class="spar-fits spar-fill-v" data-spar-fits="vertical">${block(300, "tall")}${block(100, "middle")}${block(20, "short")}</div></div>`;
  await openMarkup(page, html, { width: 200, height: 150 });
  expect(await shown(page)).toEqual([[1]]);
  await setRootHeight(page, 400);
  expect(await shown(page)).toEqual([[0]]);
  await setRootHeight(page, 10);
  expect(await shown(page)).toEqual([[2]]);
});

test("the height of a vertical scroll view is no bound", async ({ page }) => {
  const html = `<div class="spar-scroll spar-scroll-y spar-fill-v"><div class="spar-scroll-content"><div class="spar-vstack spar-align-leading spar-fill-v"><div class="spar-fits spar-fill-v" data-spar-fits="vertical">${block(900, "tall")}${block(20, "short")}</div></div></div></div>`;
  await openMarkup(page, html, { width: 200, height: 150 });
  expect(await shown(page)).toEqual([[0]]);
});

test("an axis that is not measured never counts", async ({ page }) => {
  const html = `<div class="spar-vstack spar-align-leading spar-fill-v"><div class="spar-fits spar-fill-h" data-spar-fits="horizontal">${block(900, "tall")}${block(20, "short")}</div></div>`;
  await openMarkup(page, html, { width: 200, height: 150 });
  expect(await shown(page)).toEqual([[0]]);
});
