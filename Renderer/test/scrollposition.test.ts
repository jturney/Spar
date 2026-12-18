import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { anchorLine, parseAnchor, ScrollPositions, targetAtAnchor } from "../src/scrollposition.ts";

const sections = [
  { key: "a", start: 0, end: 100 },
  { key: "b", start: 100, end: 250 },
  { key: "c", start: 250, end: 400 },
];

describe("targetAtAnchor", () => {
  test("the target whose frame contains the line is chosen", () => {
    assert.equal(targetAtAnchor(sections, 10), "a");
    assert.equal(targetAtAnchor(sections, 150), "b");
    assert.equal(targetAtAnchor(sections, 399), "c");
  });

  test("a line on the boundary between two targets is on the one that starts there", () => {
    assert.equal(targetAtAnchor(sections, 100), "b");
    assert.equal(targetAtAnchor(sections, 250), "c");
  });

  test("a target that is a fraction of a pixel below the line is still at it", () => {
    assert.equal(targetAtAnchor([{ key: "a", start: 0.4, end: 50 }], 0), "a");
    assert.equal(targetAtAnchor([{ key: "a", start: 0.6, end: 50 }], 0), "");
  });

  test("in a gap, the last target before the line is chosen", () => {
    const gapped = [
      { key: "a", start: 0, end: 40 },
      { key: "b", start: 60, end: 100 },
      { key: "c", start: 200, end: 300 },
    ];
    assert.equal(targetAtAnchor(gapped, 50), "a");
    assert.equal(targetAtAnchor(gapped, 150), "b");
  });

  test("past the last target, it is the last one", () => {
    assert.equal(targetAtAnchor(sections, 900), "c");
  });

  test("with no target before the line, there is none", () => {
    assert.equal(targetAtAnchor([{ key: "a", start: 50, end: 100 }], 10), "");
    assert.equal(targetAtAnchor([], 10), "");
  });

  test("of nested frames that contain the line, the innermost, the last in document order, is chosen", () => {
    const nested = [
      { key: "outer", start: 0, end: 300 },
      { key: "inner", start: 100, end: 200 },
      { key: "after", start: 300, end: 400 },
    ];
    assert.equal(targetAtAnchor(nested, 150), "inner");
    assert.equal(targetAtAnchor(nested, 50), "outer");
    assert.equal(targetAtAnchor(nested, 250), "outer");
  });

  test("a containing target wins over an earlier one that ends before the line", () => {
    assert.equal(targetAtAnchor(sections, 120), "b");
  });
});

describe("anchorLine", () => {
  test("is a fraction of the way along the view", () => {
    assert.equal(anchorLine(100, 300, 0), 100);
    assert.equal(anchorLine(100, 300, 0.5), 200);
  });

  test("stays a pixel inside the far edge, so a target aligned to the end is at it", () => {
    assert.equal(anchorLine(100, 300, 1), 299);
  });

  test("clamps a fraction outside the view and ignores one that is not a number", () => {
    assert.equal(anchorLine(0, 100, -2), 0);
    assert.equal(anchorLine(0, 100, 7), 99);
    assert.equal(anchorLine(0, 100, Number.NaN), 0);
  });
});

describe("parseAnchor", () => {
  test("reads across then down", () => {
    assert.deepEqual(parseAnchor("0.25 0.75"), [0.25, 0.75]);
  });

  test("takes anything unreadable as the top leading corner and clamps the rest", () => {
    assert.deepEqual(parseAnchor(null), [0, 0]);
    assert.deepEqual(parseAnchor("x"), [0, 0]);
    assert.deepEqual(parseAnchor("2 -1"), [1, 0]);
  });
});

/** An element with the part of the DOM the module reads. */
class Box {
  readonly nodeType = 1;
  readonly attributes = new Map<string, string>();
  readonly children: Box[] = [];
  parentElement: Box | null = null;
  isConnected = true;
  top = 0;
  height = 100;
  rendered = true;
  readonly dispatched: { type: string; detail: string }[] = [];
  readonly listeners = new Map<string, ((event: unknown) => void)[]>();
  readonly ownerDocument: { defaultView: Window };

  constructor(view: Window, attributes: Record<string, string> = {}) {
    this.ownerDocument = { defaultView: view };
    for (const [name, value] of Object.entries(attributes)) {
      this.attributes.set(name, value);
    }
  }

  get firstElementChild(): Box | null {
    return this.children[0] ?? null;
  }
  add(child: Box): Box {
    child.parentElement = this;
    this.children.push(child);
    return child;
  }
  getAttribute(name: string): string | null {
    return this.attributes.get(name) ?? null;
  }
  has(selector: string): boolean {
    const classes = (this.getAttribute("class") ?? "").split(/\s+/);
    return selector.split(",").some((each) => {
      const [, cls, attribute] = /^\s*(?:\.([\w-]+))?(?:\[([\w-]+)\])*\s*$/.exec(each) ?? [];
      return (cls === undefined || classes.includes(cls)) && (attribute === undefined || this.attributes.has(attribute));
    });
  }
  matches(selector: string): boolean {
    return this.has(selector);
  }
  closest(selector: string): Box | null {
    for (let at: Box | null = this; at !== null; at = at.parentElement) {
      if (at.matches(selector)) {
        return at;
      }
    }
    return null;
  }
  descendants(): Box[] {
    return this.children.flatMap((child) => [child, ...child.descendants()]);
  }
  querySelectorAll(selector: string): Box[] {
    return this.descendants().filter((each) => each.matches(selector));
  }
  getClientRects(): object[] {
    return this.rendered ? [{}] : [];
  }
  getBoundingClientRect() {
    return { top: this.top, bottom: this.top + this.height, left: 0, right: 100 };
  }
  get clientTop() {
    return 0;
  }
  get clientLeft() {
    return 0;
  }
  get clientHeight() {
    return this.height;
  }
  get clientWidth() {
    return 100;
  }
  addEventListener(type: string, listener: (event: unknown) => void): void {
    this.listeners.set(type, [...(this.listeners.get(type) ?? []), listener]);
  }
  removeEventListener(type: string, listener: (event: unknown) => void): void {
    this.listeners.set(type, (this.listeners.get(type) ?? []).filter((each) => each !== listener));
  }
  dispatchEvent(event: { type: string; detail?: unknown }): boolean {
    if (event.type === "spar-scrollposition") {
      this.dispatched.push({ type: event.type, detail: String(event.detail) });
    }
    return true;
  }
}

/** A window that runs its frames when a test says. */
function makeView() {
  const frames = new Map<number, () => void>();
  let next = 1;
  const view = {
    frames,
    getComputedStyle: () => ({ overflowX: "visible", overflowY: "auto" }),
    requestAnimationFrame(callback: () => void) {
      frames.set(next, callback);
      return next++;
    },
    CustomEvent: class {
      readonly type: string;
      readonly detail: unknown;
      constructor(type: string, init: { detail?: unknown }) {
        this.type = type;
        this.detail = init.detail;
      }
    },
    runFrame() {
      const callbacks = [...frames.values()];
      frames.clear();
      for (const callback of callbacks) {
        callback();
      }
    },
  };
  return view;
}

/** A scroll view of three 100px targets, one of them with a scroll view of its own. */
function harness(anchor = "0 0") {
  const view = makeView();
  const root = new Box(view as unknown as Window, {});
  const scroller = root.add(new Box(view as unknown as Window, { class: "spar-scroll spar-scroll-y", "data-spar-scroll-position": anchor }));
  scroller.top = 0;
  scroller.height = 100;
  const content = scroller.add(new Box(view as unknown as Window, { class: "spar-scroll-content" }));
  const targets = ["a", "b", "c"].map((key, index) => {
    const target = content.add(new Box(view as unknown as Window, { "data-spar-scroll-target": key }));
    target.top = index * 100;
    return target;
  });
  const positions = new ScrollPositions(root as unknown as Element);
  /** Scrolls the view: every target moves up by `offset`. */
  const scrollTo = (offset: number) => {
    targets.forEach((target, index) => {
      target.top = index * 100 - offset;
    });
    for (const listener of root.listeners.get("scroll") ?? []) {
      listener({ target: scroller });
    }
  };
  return { view, root, scroller, content, targets, positions, scrollTo, reports: () => scroller.dispatched.map((each) => each.detail) };
}

describe("ScrollPositions", () => {
  test("reports the target at the anchor once after the scroll view is first seen", () => {
    const { view, positions, reports } = harness();
    assert.deepEqual(reports(), []);
    view.runFrame();
    assert.deepEqual(reports(), ["a"]);
    positions.close();
  });

  test("reports nothing again until the target at the anchor changes", () => {
    const { view, scrollTo, reports } = harness();
    view.runFrame();
    scrollTo(30);
    view.runFrame();
    scrollTo(60);
    view.runFrame();
    assert.deepEqual(reports(), ["a"]);
    scrollTo(120);
    view.runFrame();
    assert.deepEqual(reports(), ["a", "b"]);
    scrollTo(250);
    view.runFrame();
    assert.deepEqual(reports(), ["a", "b", "c"]);
    scrollTo(0);
    view.runFrame();
    assert.deepEqual(reports(), ["a", "b", "c", "a"]);
  });

  test("a burst of scrolls in one frame is one check that reports the last place", () => {
    const { view, scrollTo, reports } = harness();
    view.runFrame();
    scrollTo(120);
    scrollTo(130);
    scrollTo(260);
    assert.equal(view.frames.size, 1);
    assert.deepEqual(reports(), ["a"]);
    view.runFrame();
    assert.deepEqual(reports(), ["a", "c"]);
  });

  test("a target moving through several others in one frame reports only where it stops", () => {
    const { view, scrollTo, reports } = harness();
    view.runFrame();
    scrollTo(110);
    scrollTo(0);
    view.runFrame();
    assert.deepEqual(reports(), ["a"]);
  });

  test("the anchor sets the line", () => {
    const { view, reports } = harness("0 0.5");
    view.runFrame();
    // The line is 50 down: the first target holds it.
    assert.deepEqual(reports(), ["a"]);
    const end = harness("0 1");
    end.scrollTo(100);
    end.view.runFrame();
    // A pixel above the bottom edge: the second target, which ends the view.
    assert.deepEqual(end.reports(), ["b"]);
  });

  test("a target of a scroll view of its own is left out", () => {
    const { view, content, targets, positions, scroller, reports } = harness();
    const inner = content.add(new Box(scroller.ownerDocument.defaultView, { class: "spar-scroll", "data-spar-scroll-position": "0 0" }));
    const hidden = inner.add(new Box(scroller.ownerDocument.defaultView, { "data-spar-scroll-target": "inner" }));
    hidden.top = 0;
    targets[0]!.top = -50;
    void positions;
    view.runFrame();
    assert.deepEqual(reports(), ["a"]);
  });

  test("a target that is removed moves the value to the one before the line, or to none", () => {
    const { view, content, targets, scrollTo, reports } = harness();
    view.runFrame();
    scrollTo(120);
    view.runFrame();
    assert.deepEqual(reports(), ["a", "b"]);
    content.children.splice(1, 1);
    scrollTo(120);
    view.runFrame();
    // "c" is now 80 below the line, so the target before it is "a".
    assert.deepEqual(reports(), ["a", "b", "a"]);
    content.children.length = 0;
    scrollTo(0);
    view.runFrame();
    assert.deepEqual(reports(), ["a", "b", "a", ""]);
  });

  test("after a scroll Swift asked for, the next frame reports the target at the anchor even if it is the last one reported", () => {
    const { view, scroller, positions, scrollTo, reports } = harness();
    view.runFrame();
    scrollTo(120);
    view.runFrame();
    assert.deepEqual(reports(), ["a", "b"]);
    // Swift asked for "c", which cannot reach the top: the scroll view stops where "b" is.
    scrollTo(150);
    positions.requested(scroller as unknown as Element);
    assert.deepEqual(reports(), ["a", "b"]);
    view.runFrame();
    assert.deepEqual(reports(), ["a", "b", "b"]);
    // And only that once.
    view.runFrame();
    scrollTo(160);
    view.runFrame();
    assert.deepEqual(reports(), ["a", "b", "b"]);
  });

  test("a scroll Swift asked for on an element with no position asks for no report", () => {
    const { view, content, positions, reports } = harness();
    view.runFrame();
    positions.requested(content as unknown as Element);
    assert.equal(view.frames.size, 0);
    assert.deepEqual(reports(), ["a"]);
  });

  test("a target that is not rendered is not one", () => {
    const { view, targets, reports } = harness();
    targets[0]!.rendered = false;
    view.runFrame();
    assert.deepEqual(reports(), [""]);
  });

  test("a scroll view that left the page reports nothing", () => {
    const { view, scroller, scrollTo, reports } = harness();
    view.runFrame();
    scroller.isConnected = false;
    scrollTo(150);
    view.runFrame();
    assert.deepEqual(reports(), ["a"]);
  });

  test("close removes the listener and stops reporting", () => {
    const { view, root, positions, scrollTo, reports } = harness();
    view.runFrame();
    positions.close();
    assert.equal((root.listeners.get("scroll") ?? []).length, 0);
    scrollTo(150);
    view.runFrame();
    assert.deepEqual(reports(), ["a"]);
  });
});
