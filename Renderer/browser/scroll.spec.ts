import { expect, test, type Page } from "@playwright/test";
import { fixture, openRenderer } from "./harness.ts";

/**
 * Scroll views, from `Tests/VisualFixtures/scroll*.bin`: screenshots in light and dark, what
 * scrolls and what does not, keyboard scrolling, the focus ring at the edge of the box, the
 * offset across a frame and across a hidden navigation screen.
 */

type Size = { width: number | "auto"; height: number | "auto" };

/**
 * Applies the frames in order to one renderer on `#root`, which stays on the page as
 * `window.renderer` so later frames can follow, and returns what the renderer sent.
 */
async function applyFrames(page: Page, names: string[], size: Size): Promise<string[]> {
  const frames = names.map((name) => [...fixture(`VisualFixtures/${name}.bin`)]);
  return page.evaluate(
    ({ frames, size }) => {
      const root = document.getElementById("root") as HTMLElement;
      root.style.width = size.width === "auto" ? "auto" : `${size.width}px`;
      root.style.height = size.height === "auto" ? "auto" : `${size.height}px`;
      const messages: string[] = [];
      const Renderer = (window as unknown as {
        SparRenderer: new (options: object) => { receive(frame: Uint8Array): unknown[] };
      }).SparRenderer;
      const renderer = new Renderer({ root, send: (message: string) => messages.push(message) });
      (window as unknown as { renderer: unknown }).renderer = renderer;
      (window as unknown as { messages: string[] }).messages = messages;
      for (const frame of frames) {
        renderer.receive(new Uint8Array(frame));
      }
      return messages;
    },
    { frames, size },
  );
}

/** Applies one more frame to the renderer `applyFrames` left. */
async function applyMore(page: Page, name: string): Promise<string[]> {
  const frame = [...fixture(`VisualFixtures/${name}.bin`)];
  return page.evaluate((frame) => {
    const holder = window as unknown as {
      renderer: { receive(frame: Uint8Array): unknown[] };
      messages: string[];
    };
    holder.renderer.receive(new Uint8Array(frame));
    return holder.messages;
  }, frame);
}

async function open(page: Page, names: string[], size: Size = { width: 400, height: 700 }): Promise<void> {
  await openRenderer(page);
  expect(await applyFrames(page, names, size)).toEqual([]);
  await page.evaluate(() => document.fonts.ready);
  expect(await page.evaluate(() => document.fonts.check("14px 'Inter Variable'"))).toBe(true);
}

const frames = () => new Promise<void>((resolve) => requestAnimationFrame(() => requestAnimationFrame(() => resolve())));

for (const scheme of ["light", "dark"] as const) {
  test.describe(scheme, () => {
    test.use({ colorScheme: scheme, viewport: { width: 400, height: 700 } });

    test("a scrolling column and a scrolling row", async ({ page }) => {
      await open(page, ["scroll"]);
      await expect(page.locator("#root")).toHaveScreenshot(`scroll-${scheme}.png`);
    });

    test("keyboard focus on the first row, flush with the box's edge", async ({ page }) => {
      await open(page, ["scroll"]);
      await page.keyboard.press("Shift");
      await page.getByRole("button", { name: "Row 1", exact: true }).focus();
      await expect(page.getByRole("button", { name: "Row 1", exact: true })).toBeFocused();
      await expect(page.locator("#root")).toHaveScreenshot(`scroll-focus-${scheme}.png`);
    });
  });
}

test.describe("layout", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 700 } });

  test("a scroll view takes what its fixed siblings leave and scrolls the rest", async ({ page }) => {
    await open(page, ["scroll"]);
    const metrics = await page.evaluate(() => {
      const scroll = document.querySelector(".spar-scroll-y") as HTMLElement;
      const column = scroll.parentElement as HTMLElement;
      const rect = (element: Element) => element.getBoundingClientRect();
      const header = [...column.children].find((child) => child.textContent === "Pinned header")!;
      const footer = [...column.children].find((child) => child.textContent === "Pinned footer")!;
      return {
        clientHeight: scroll.clientHeight,
        scrollHeight: scroll.scrollHeight,
        overflowX: getComputedStyle(scroll).overflowX,
        columnHeight: rect(column).height,
        footerBottom: rect(footer).bottom,
        columnBottom: rect(column).bottom,
        headerHeight: rect(header).height,
        footerHeight: rect(footer).height,
      };
    });
    // The column is the frame's 220 px less its 16 px of padding; the box is what the header, footer, gaps and padding leave.
    expect(metrics.columnHeight).toBe(204);
    expect(metrics.scrollHeight).toBeGreaterThan(metrics.clientHeight);
    expect(metrics.clientHeight).toBeGreaterThan(100);
    expect(metrics.overflowX).toBe("hidden");
    // The fixed siblings are untouched and inside the column.
    expect(metrics.headerHeight).toBeGreaterThan(10);
    expect(metrics.footerHeight).toBeGreaterThan(10);
    expect(metrics.footerBottom).toBeLessThanOrEqual(metrics.columnBottom);
  });

  test("in a column as large as its content nothing scrolls", async ({ page }) => {
    await open(page, ["scroll-unbounded"], { width: 400, height: "auto" });
    const metrics = await page.evaluate(() => {
      const scroll = document.querySelector(".spar-scroll-y") as HTMLElement;
      return { client: scroll.clientHeight, scroll: scroll.scrollHeight };
    });
    expect(metrics.scroll).toBe(metrics.client);
    const entries = page.getByText(/^Entry \d+$/);
    const box = await entries.last().boundingBox();
    const footer = await page.getByText("Footer", { exact: true }).boundingBox();
    expect(box!.y + box!.height).toBeLessThan(footer!.y);
  });

  test("in a scroll view's content a flexible view is as tall as its content, beside a taller one", async ({ page }) => {
    await open(page, ["scroll-unbounded-row"], { width: 700, height: 700 });
    const metrics = await page.evaluate(() => {
      const rect = (element: Element) => element.getBoundingClientRect();
      const outer = document.querySelector(".spar-scroll-y:not(.spar-scroll-x)") as HTMLElement;
      const inner = document.querySelector(".spar-scroll-x.spar-scroll-y") as HTMLElement;
      // The grid itself: the content element is at least as large as the box across a scroll axis.
      const content = (inner.querySelector(".spar-scroll-content") as HTMLElement).firstElementChild as HTMLElement;
      const card = [...document.querySelectorAll(".spar-padding")].find((element) => element.textContent === "Card")!;
      const lastRow = [...document.querySelectorAll(".spar-text")].find((element) => element.textContent === "Row 60")!;
      // The scroll view's box has padding of the focus ring's extent around its content.
      const ring = parseFloat(getComputedStyle(inner).paddingTop) + parseFloat(getComputedStyle(inner).paddingBottom);
      return {
        outerScrolls: outer.scrollHeight > outer.clientHeight,
        innerHeight: rect(inner).height,
        contentHeight: rect(content).height + ring,
        innerScrolls: inner.scrollHeight - inner.clientHeight,
        gap: rect(card).top - rect(inner).bottom,
        sidebarBottom: rect(lastRow).bottom,
        cardBottom: rect(card).bottom,
      };
    });
    // The page is taller than the window, so the outer view scrolls; the sidebar sets its height.
    expect(metrics.outerScrolls).toBe(true);
    // The grid's scroll view is as tall as its content, so it does not scroll, and the card sits
    // right under it, the box's negative margin and the column's 8 px gap apart.
    expect(Math.abs(metrics.innerHeight - metrics.contentHeight)).toBeLessThanOrEqual(1);
    expect(metrics.innerScrolls).toBe(0);
    expect(metrics.gap).toBeGreaterThanOrEqual(0);
    expect(metrics.gap).toBeLessThanOrEqual(8);
    expect(metrics.cardBottom).toBeLessThan(metrics.sidebarBottom / 2);
  });

  test("in a sideways scroll view's content a flexible view is as wide as its content, under a wider one", async ({ page }) => {
    await open(page, ["scroll-unbounded-column"], { width: 400, height: 400 });
    const metrics = await page.evaluate(() => {
      const rect = (element: Element) => element.getBoundingClientRect();
      const outer = document.querySelector(".spar-scroll-x:not(.spar-scroll-y)") as HTMLElement;
      const inner = document.querySelector(".spar-scroll-x.spar-scroll-y") as HTMLElement;
      // The grid itself: the content element is at least as large as the box across a scroll axis.
      const content = (inner.querySelector(".spar-scroll-content") as HTMLElement).firstElementChild as HTMLElement;
      const card = [...document.querySelectorAll(".spar-padding")].find((element) => element.textContent === "Card")!;
      const ring = parseFloat(getComputedStyle(inner).paddingLeft) + parseFloat(getComputedStyle(inner).paddingRight);
      return {
        outerScrolls: outer.scrollWidth > outer.clientWidth,
        innerWidth: rect(inner).width,
        contentWidth: rect(content).width + ring,
        innerScrolls: inner.scrollWidth - inner.clientWidth,
        gap: rect(card).left - rect(inner).right,
      };
    });
    // The band makes the page wider than the window, so the outer view scrolls sideways.
    expect(metrics.outerScrolls).toBe(true);
    // The grid's scroll view is as wide as its cells, so it does not scroll, and the card sits
    // right beside it, the box's negative margin and the row's 8 px gap apart.
    expect(Math.abs(metrics.innerWidth - metrics.contentWidth)).toBeLessThanOrEqual(1);
    expect(metrics.innerScrolls).toBe(0);
    expect(metrics.gap).toBeGreaterThanOrEqual(0);
    expect(metrics.gap).toBeLessThanOrEqual(8);
  });

  test("a row scrolls sideways within its width and not up or down", async ({ page }) => {
    await open(page, ["scroll"]);
    const metrics = await page.evaluate(() => {
      const scroll = document.querySelector(".spar-scroll-x") as HTMLElement;
      const style = getComputedStyle(scroll);
      return {
        clientWidth: scroll.clientWidth,
        scrollWidth: scroll.scrollWidth,
        overflowX: style.overflowX,
        overflowY: style.overflowY,
        verticalScroll: scroll.scrollHeight - scroll.clientHeight,
      };
    });
    expect(metrics.overflowX).toBe("auto");
    expect(metrics.overflowY).toBe("hidden");
    expect(metrics.scrollWidth).toBeGreaterThan(metrics.clientWidth);
    expect(metrics.verticalScroll).toBe(0);
  });

  test("the box's padding and margin cancel, so layout does not move", async ({ page }) => {
    await open(page, ["scroll"]);
    const style = await page.evaluate(() => {
      const scroll = document.querySelector(".spar-scroll-y") as HTMLElement;
      const computed = getComputedStyle(scroll);
      return { padding: computed.paddingLeft, margin: computed.marginLeft };
    });
    expect(style).toEqual({ padding: "4px", margin: "-4px" });
  });
});

test.describe("keyboard", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 700 } });

  test("Tab reaches the region, and the arrow and page keys scroll it", async ({ page }) => {
    await open(page, ["scroll"]);
    await page.keyboard.press("Tab");
    const scroll = page.locator(".spar-scroll-y");
    await expect(scroll).toBeFocused();
    expect(await scroll.evaluate((element) => element.scrollTop)).toBe(0);
    await page.keyboard.press("PageDown");
    await expect.poll(() => scroll.evaluate((element) => element.scrollTop)).toBeGreaterThan(50);
    // WebKit animates a key's scroll and drops a key that lands as the animation ends, so the
    // arrow key is pressed again until the offset moves, from where the page key came to rest.
    const afterPage = await scroll.evaluate(
      (element) =>
        new Promise<number>((resolve) => {
          let last = -1;
          const frame = () => {
            const now = element.scrollTop;
            if (now === last) {
              resolve(now);
            } else {
              last = now;
              requestAnimationFrame(frame);
            }
          };
          requestAnimationFrame(frame);
        }),
    );
    await expect
      .poll(async () => {
        await page.keyboard.press("ArrowDown");
        return scroll.evaluate((element) => element.scrollTop);
      })
      .toBeGreaterThan(afterPage);
  });

  test("the focus ring of the first row is inside the box", async ({ page }) => {
    await open(page, ["scroll"]);
    await page.keyboard.press("Shift");
    const row = page.getByRole("button", { name: "Row 1", exact: true });
    await row.focus();
    const geometry = await page.evaluate(() => {
      const scroll = document.querySelector(".spar-scroll-y") as HTMLElement;
      const button = document.activeElement as HTMLElement;
      const style = getComputedStyle(button);
      const ring = Number.parseFloat(style.outlineWidth) + Number.parseFloat(style.outlineOffset);
      const box = scroll.getBoundingClientRect();
      const target = button.getBoundingClientRect();
      return { ring, left: target.left - ring - box.left, top: target.top - ring - box.top, outline: style.outlineStyle };
    });
    expect(geometry.outline).not.toBe("none");
    expect(geometry.ring).toBe(4);
    expect(geometry.left).toBeGreaterThanOrEqual(0);
    expect(geometry.top).toBeGreaterThanOrEqual(0);
  });
});

test.describe("scroll offset", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 700 } });

  test("is kept across a frame that adds rows", async ({ page }) => {
    await open(page, ["scroll"]);
    const scroll = page.locator(".spar-scroll-y");
    await scroll.evaluate((element) => {
      element.setAttribute("data-same", "yes");
      element.scrollTop = 150;
    });
    expect(await scroll.evaluate((element) => element.scrollTop)).toBe(150);
    const before = await scroll.evaluate((element) => element.scrollHeight);
    expect(await applyMore(page, "scroll-grown")).toEqual([]);
    expect(await page.getByRole("button", { name: "Row 40", exact: true }).count()).toBe(1);
    // The same element, taller, at the same offset.
    expect(await scroll.getAttribute("data-same")).toBe("yes");
    expect(await scroll.evaluate((element) => element.scrollHeight)).toBeGreaterThan(before);
    expect(await scroll.evaluate((element) => element.scrollTop)).toBe(150);
  });

  test("is kept while a navigation screen is hidden and shown again", async ({ page }) => {
    await open(page, ["scroll-navigation"], { width: 400, height: 500 });
    // The pushed screen is on top; the root screen, with the scroll view, is hidden.
    const hiddenScreen = page.locator(".spar-screen-hidden");
    await expect(hiddenScreen).toHaveCount(1);
    const result = await page.evaluate(async (frames) => {
      const screen = document.querySelector(".spar-screen-hidden") as HTMLElement;
      const scroll = screen.querySelector(".spar-scroll-y") as HTMLElement;
      const settle = () => new Promise<void>((resolve) => requestAnimationFrame(() => requestAnimationFrame(() => resolve())));
      // Show the screen as a pop would, scroll it, hide it as a push would, and show it again,
      // each through the class attribute, as the renderer's setClass does.
      screen.setAttribute("class", screen.getAttribute("class")!.replace("spar-screen-hidden", "").trim());
      await settle();
      const scrollable = scroll.scrollHeight - scroll.clientHeight;
      scroll.scrollTop = 250;
      const shown = scroll.scrollTop;
      screen.setAttribute("class", `${screen.getAttribute("class")} spar-screen-hidden`);
      await settle();
      const whileHidden = scroll.scrollTop;
      await settle();
      screen.setAttribute("class", screen.getAttribute("class")!.replace("spar-screen-hidden", "").trim());
      await settle();
      void frames;
      return { scrollable, shown, whileHidden, after: scroll.scrollTop };
    }, 0);
    expect(result.scrollable).toBeGreaterThan(250);
    expect(result.shown).toBe(250);
    // A box that is not rendered reports no offset, but it keeps the one it had.
    expect(result.after).toBe(250);
  });
});

test.describe("scrollTo", () => {
  test.use({ colorScheme: "light", viewport: { width: 400, height: 500 } });

  test("scrolls the scroll view to the row and leaves the page where it was", async ({ page }) => {
    await open(page, ["scroll-to"], { width: "auto", height: "auto" });
    const before = await page.evaluate(() => {
      window.scrollTo(0, 500);
      const scroll = document.querySelector(".spar-scroll-y") as HTMLElement;
      const first = [...scroll.querySelectorAll(".spar-text")].find((text) => text.textContent === "Item 1")!;
      const box = scroll.getBoundingClientRect();
      return {
        page: window.scrollY,
        scroller: scroll.scrollTop,
        scrollable: scroll.scrollHeight - scroll.clientHeight,
        firstOffset: first.getBoundingClientRect().top - (box.top + scroll.clientTop),
      };
    });
    // The first row sits inside the box's padding, which keeps a focus ring inside the clip.
    expect(before.firstOffset).toBeGreaterThan(1);
    expect(before.page).toBe(500);
    expect(before.scroller).toBe(0);
    expect(before.scrollable).toBeGreaterThan(300);

    // The frame a scrollTo to row 25 with the top anchor sends.
    expect(await applyMore(page, "scroll-to-call")).toEqual([]);
    await page.evaluate(frames);

    const after = await page.evaluate(() => {
      const scroll = document.querySelector(".spar-scroll-y") as HTMLElement;
      const item = [...scroll.querySelectorAll(".spar-text")].find((text) => text.textContent === "Item 25")!;
      const box = scroll.getBoundingClientRect();
      return {
        page: window.scrollY,
        scroller: scroll.scrollTop,
        offsetFromTop: item.getBoundingClientRect().top - (box.top + scroll.clientTop),
      };
    });
    expect(after.scroller).toBeGreaterThan(100);
    expect(after.page).toBe(500);
    // At the top anchor the row sits where the first row sat before the scroll, not flush with
    // the edge of the box's padding.
    expect(Math.abs(after.offsetFromTop - before.firstOffset)).toBeLessThanOrEqual(0.5);
  });
});

test.describe("a scroll view at the root", () => {
  test.use({ colorScheme: "light", viewport: { width: 390, height: 600 } });

  test("does not widen the page", async ({ page }) => {
    await open(page, ["scroll-root"], { width: "auto", height: "auto" });
    const geometry = await page.evaluate(() => {
      const scroll = document.querySelector(".spar-scroll") as HTMLElement;
      const box = scroll.getBoundingClientRect();
      const element = document.scrollingElement as HTMLElement;
      return {
        scrollWidth: element.scrollWidth,
        innerWidth: window.innerWidth,
        left: box.left,
        right: box.right,
        parent: scroll.parentElement?.id,
      };
    });
    expect(geometry.parent).toBe("root");
    expect(geometry.scrollWidth).toBe(geometry.innerWidth);
    expect(geometry.left).toBeGreaterThanOrEqual(0);
    expect(geometry.right).toBeLessThanOrEqual(geometry.innerWidth);
  });

  test("a scroll view inside a column keeps room for the focus ring of a control at its edge", async ({ page }) => {
    await open(page, ["scroll"], { width: 400, height: 700 });
    await page.keyboard.press("Shift");
    await page.getByRole("button", { name: "Row 1", exact: true }).focus();
    const room = await page.evaluate(() => {
      const scroll = document.querySelector(".spar-scroll-y") as HTMLElement;
      const style = getComputedStyle(scroll);
      const button = document.activeElement as HTMLElement;
      const buttonStyle = getComputedStyle(button);
      const ring = Number.parseFloat(buttonStyle.outlineWidth) + Number.parseFloat(buttonStyle.outlineOffset);
      const box = scroll.getBoundingClientRect();
      const target = button.getBoundingClientRect();
      return {
        ring,
        padding: Number.parseFloat(style.paddingLeft),
        margin: Number.parseFloat(style.marginLeft),
        left: target.left - ring - box.left,
        top: target.top - ring - box.top,
      };
    });
    expect(room.padding).toBe(room.ring);
    expect(room.margin).toBe(-room.ring);
    expect(room.left).toBeGreaterThanOrEqual(0);
    expect(room.top).toBeGreaterThanOrEqual(0);
  });
});

test.describe("scroll views that reach the window's edge", () => {
  test.use({ colorScheme: "light", viewport: { width: 640, height: 480 } });

  /** Opens the two panes in a root as large as the window, as a desktop page sizes it. */
  async function openPanes(page: Page): Promise<void> {
    await open(page, ["scroll-panes"], { width: 640, height: 480 });
    await page.evaluate(frames);
  }

  test("do not make the page scroll", async ({ page }) => {
    await openPanes(page);
    const geometry = await page.evaluate(() => {
      const element = document.scrollingElement as HTMLElement;
      const root = document.getElementById("root") as HTMLElement;
      const boxes = [...document.querySelectorAll(".spar-scroll")].map((scroll) => scroll.getBoundingClientRect());
      return {
        scrollWidth: element.scrollWidth,
        scrollHeight: element.scrollHeight,
        innerWidth: window.innerWidth,
        innerHeight: window.innerHeight,
        rootScrollWidth: root.scrollWidth,
        rootScrollHeight: root.scrollHeight,
        rootWidth: root.clientWidth,
        rootHeight: root.clientHeight,
        right: Math.max(...boxes.map((box) => box.right)),
        bottom: Math.max(...boxes.map((box) => box.bottom)),
      };
    });
    expect(geometry).toEqual({
      ...geometry,
      scrollWidth: geometry.innerWidth,
      scrollHeight: geometry.innerHeight,
      rootScrollWidth: geometry.rootWidth,
      rootScrollHeight: geometry.rootHeight,
    });
    expect(geometry.right).toBeLessThanOrEqual(geometry.innerWidth);
    expect(geometry.bottom).toBeLessThanOrEqual(geometry.innerHeight);
  });

  test("a wheel over a pane scrolls the pane and not the page", async ({ page }) => {
    await openPanes(page);
    await page.mouse.move(120, 300);
    for (let turn = 0; turn < 20; turn += 1) {
      await page.mouse.wheel(0, 400);
    }
    await expect.poll(() => page.evaluate(() => (document.querySelector(".spar-scroll") as HTMLElement).scrollTop)).toBeGreaterThan(0);
    await page.evaluate(frames);
    expect(await page.evaluate(() => [window.scrollX, window.scrollY])).toEqual([0, 0]);
  });

  test("keep ring room on the sides that are not at the end of the page", async ({ page }) => {
    await openPanes(page);
    const scroll = await page.evaluate(() => {
      const style = getComputedStyle(document.querySelector(".spar-scroll") as HTMLElement);
      return {
        padding: [style.paddingTop, style.paddingInlineStart, style.paddingInlineEnd].map(Number.parseFloat),
        margin: [style.marginTop, style.marginInlineStart, style.marginInlineEnd].map(Number.parseFloat),
      };
    });
    expect(scroll.padding.every((each) => each > 0)).toBe(true);
    expect(scroll.margin).toEqual(scroll.padding.map((each) => -each));
  });

  test("the last control, scrolled to the window's bottom edge, shows its whole box and its ring on the other sides", async ({ page }) => {
    await openPanes(page);
    await page.keyboard.press("Shift");
    const last = page.getByRole("button", { name: "Item 30", exact: true });
    await last.focus();
    await expect(last).toBeFocused();
    await page.evaluate(frames);
    const ring = await page.evaluate(() => {
      const scroll = document.querySelector(".spar-scroll") as HTMLElement;
      const button = document.activeElement as HTMLElement;
      const style = getComputedStyle(button);
      const extent = Number.parseFloat(style.outlineWidth) + Number.parseFloat(style.outlineOffset);
      const box = scroll.getBoundingClientRect();
      const clip = {
        top: box.top + scroll.clientTop,
        left: box.left + scroll.clientLeft,
        right: box.left + scroll.clientLeft + scroll.clientWidth,
        bottom: box.top + scroll.clientTop + scroll.clientHeight,
      };
      const target = button.getBoundingClientRect();
      return {
        extent,
        scrolled: scroll.scrollTop,
        clipBottom: clip.bottom,
        innerHeight: window.innerHeight,
        top: target.top - extent - clip.top,
        left: target.left - extent - clip.left,
        right: clip.right - (target.right + extent),
        bottom: clip.bottom - target.bottom,
      };
    });
    expect(ring.extent).toBeGreaterThan(0);
    expect(ring.scrolled).toBeGreaterThan(0);
    // The box clips at the window's edge, not past it, and the control is whole inside it.
    expect(ring.clipBottom).toBe(ring.innerHeight);
    expect(Math.abs(ring.bottom)).toBeLessThanOrEqual(0.5);
    // The ring shows on the sides away from the window's edge; at the edge it has nowhere to go.
    expect(ring.top).toBeGreaterThanOrEqual(0);
    expect(ring.left).toBeGreaterThanOrEqual(0);
    expect(ring.right).toBeGreaterThanOrEqual(0);
  });
});
