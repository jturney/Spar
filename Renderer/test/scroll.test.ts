import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { nearestScroller, scrollDelta, type ScrollAlignment, type ScrollBox, scrollWithinNearest } from "../src/scroll.ts";

type Rect = { top: number; bottom: number; left: number; right: number };

/** A stand-in box with a rectangle in viewport coordinates and, optionally, scrolling. */
class Box implements ScrollBox {
  parentNode: Box | null;
  ownerDocument: { defaultView: { getComputedStyle(box: never): Record<string, string> & { overflowX: string; overflowY: string } } };
  scrollTop = 0;
  scrollLeft = 0;
  clientTop = 0;
  clientLeft = 0;
  clientHeight = 0;
  clientWidth = 0;
  scrollHeight = 0;
  scrollWidth = 0;
  overflowX = "visible";
  overflowY = "visible";
  scrollPadding = 0;

  private readonly rect: Rect;

  constructor(rect: Rect, parent: Box | null = null) {
    this.rect = rect;
    this.parentNode = parent;
    this.ownerDocument = parent?.ownerDocument ?? {
      defaultView: {
        getComputedStyle: (box: never) => {
          const at = box as Box;
          const padding = `${at.scrollPadding}px`;
          return {
            overflowX: at.overflowX,
            overflowY: at.overflowY,
            scrollPaddingTop: padding,
            scrollPaddingBottom: padding,
            scrollPaddingLeft: padding,
            scrollPaddingRight: padding,
          };
        },
      },
    };
  }

  getBoundingClientRect(): Rect {
    return this.rect;
  }

  /** Makes the box a vertical scroller with `content` pixels of content. */
  scrolls(content: number): this {
    this.overflowY = "auto";
    this.clientHeight = this.rect.bottom - this.rect.top;
    this.clientWidth = this.rect.right - this.rect.left;
    this.scrollHeight = content;
    return this;
  }
}

describe("scrollDelta", () => {
  // For a view of [100, 300]: alignment, start, end, expected.
  const cases: [ScrollAlignment, number, number, number][] = [
    ["start", 400, 440, 300],
    ["end", 400, 440, 140],
    ["center", 400, 440, 220],
    ["nearest", 400, 440, 140],
    ["nearest", 20, 60, -80],
    ["nearest", 150, 190, 0],
  ];
  for (const [alignment, start, end, expected] of cases) {
    test(`${alignment} for ${start} to ${end}`, () => {
      assert.equal(scrollDelta(start, end, 100, 300, alignment), expected);
    });
  }

  test("nearest, for a span larger than the view, shows its start unless that is already in view", () => {
    assert.equal(scrollDelta(50, 500, 100, 300, "nearest"), -50);
    assert.equal(scrollDelta(150, 500, 100, 300, "nearest"), 0);
  });
});

describe("scrolling the nearest scroller", () => {
  function tree() {
    const page = new Box({ top: 0, bottom: 600, left: 0, right: 400 }).scrolls(2000);
    const scroller = new Box({ top: 100, bottom: 300, left: 0, right: 400 }, page).scrolls(1000);
    const item = new Box({ top: 400, bottom: 440, left: 0, right: 400 }, scroller);
    return { page, scroller, item };
  }

  test("scrolls the scroller and leaves the page where it is", () => {
    const { page, scroller, item } = tree();
    scrollWithinNearest(item, "start");
    assert.equal(scroller.scrollTop, 300);
    assert.equal(page.scrollTop, 0);
  });

  test("end, center and nearest place the item as named", () => {
    for (const [alignment, expected] of [["end", 140], ["center", 220], ["nearest", 140]] as const) {
      const { scroller, item } = tree();
      scrollWithinNearest(item, alignment);
      assert.equal(scroller.scrollTop, expected, alignment);
    }
  });

  test("start and end leave the scroller's scroll padding clear", () => {
    for (const [alignment, expected] of [["start", 296], ["end", 144], ["center", 220]] as const) {
      const { scroller, item } = tree();
      scroller.scrollPadding = 4;
      scrollWithinNearest(item, alignment);
      assert.equal(scroller.scrollTop, expected, alignment);
    }
  });

  test("does nothing for an item already in view", () => {
    const { scroller } = tree();
    const inside = new Box({ top: 150, bottom: 190, left: 0, right: 400 }, scroller);
    scrollWithinNearest(inside, "nearest");
    assert.equal(scroller.scrollTop, 0);
  });

  test("skips an ancestor with nothing to scroll", () => {
    const { page, scroller, item } = tree();
    scroller.scrollHeight = scroller.clientHeight;
    assert.equal(nearestScroller(item), page);
  });

  test("with no scrolling ancestor nothing moves", () => {
    const outer = new Box({ top: 0, bottom: 600, left: 0, right: 400 });
    const item = new Box({ top: 400, bottom: 440, left: 0, right: 400 }, outer);
    assert.equal(nearestScroller(item), null);
    scrollWithinNearest(item, "start");
    assert.equal(outer.scrollTop, 0);
  });
});
