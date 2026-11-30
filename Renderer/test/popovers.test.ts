import assert from "node:assert/strict";
import { describe, test } from "node:test";

import type { Rect } from "../src/placement.ts";
import { Popovers } from "../src/popovers.ts";
import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { setup } from "./fake-dom.ts";

interface StubEvent {
  type: string;
  target?: unknown;
  newState?: string;
  defaultPrevented?: boolean;
  propagationStopped?: boolean;
  preventDefault?: () => void;
  stopPropagation?: () => void;
}

/** What an element, the document and the window share: listeners and delivering events to them. */
class Target {
  private readonly listeners = new Map<string, ((event: StubEvent) => void)[]>();
  addEventListener(type: string, listener: (event: StubEvent) => void): void {
    this.listeners.set(type, [...(this.listeners.get(type) ?? []), listener]);
  }
  removeEventListener(type: string, listener: (event: StubEvent) => void): void {
    this.listeners.set(
      type,
      (this.listeners.get(type) ?? []).filter((existing) => existing !== listener),
    );
  }
  listenerCount(): number {
    return [...this.listeners.values()].reduce((sum, list) => sum + list.length, 0);
  }
  /** Delivers an event to the listeners here, as a capture listener on this target hears it. */
  fire(event: StubEvent, target: unknown = this): StubEvent {
    event.target ??= target;
    event.defaultPrevented ??= false;
    event.preventDefault = () => (event.defaultPrevented = true);
    event.stopPropagation = () => (event.propagationStopped = true);
    for (const listener of this.listeners.get(event.type) ?? []) {
      listener(event);
    }
    return event;
  }
}

class StubWindow extends Target {
  innerWidth = 800;
  innerHeight = 600;
  readonly CustomEvent = class {
    readonly type: string;
    constructor(type: string) {
      this.type = type;
    }
  };
  getComputedStyle(): { getPropertyValue(name: string): string; direction: string } {
    return { getPropertyValue: () => "", direction: "ltr" };
  }
}

class StubDocument extends Target {
  activeElement: Stub | null = null;
  readonly defaultView = new StubWindow();
  readonly body: Stub = new Stub(this, "body");
}

class Stub extends Target {
  readonly nodeType = 1;
  readonly ownerDocument: StubDocument;
  parent: Stub | null = null;
  readonly children: Stub[] = [];
  readonly attributes = new Map<string, string>();
  readonly styles = new Map<string, string>();
  readonly style = {
    setProperty: (name: string, value: string) => void this.styles.set(name, value),
    left: "",
    top: "",
  };
  rect: Rect = { left: 0, top: 0, right: 100, bottom: 40 };
  rendered = true;
  open = false;
  focusable = false;
  readonly shown: number[] = [];
  readonly dispatched: string[] = [];
  readonly tag: string;

  constructor(document: StubDocument, tag: string) {
    super();
    this.ownerDocument = document;
    this.tag = tag;
  }

  add(child: Stub): Stub {
    child.parent = this;
    this.children.push(child);
    return child;
  }
  get isConnected(): boolean {
    return true;
  }
  get previousElementSibling(): Stub | null {
    const siblings = this.parent?.children ?? [];
    return siblings[siblings.indexOf(this) - 1] ?? null;
  }
  getAttribute(name: string): string | null {
    return this.attributes.get(name) ?? null;
  }
  setAttribute(name: string, value: string): void {
    this.attributes.set(name, value);
  }
  contains(other: unknown): boolean {
    for (let node = other as Stub | null; node !== null; node = node.parent) {
      if (node === this) {
        return true;
      }
    }
    return false;
  }
  matches(selector: string): boolean {
    return selector === ":popover-open" && this.open;
  }
  querySelector(): Stub | null {
    const find = (node: Stub): Stub | null => {
      for (const child of node.children) {
        if (child.focusable) {
          return child;
        }
        const found = find(child);
        if (found !== null) {
          return found;
        }
      }
      return null;
    };
    return find(this);
  }
  showPopover(): void {
    this.open = true;
  }
  hidePopover(): void {
    this.open = false;
  }
  getBoundingClientRect(): Rect & { width: number; height: number } {
    const { left, top, right, bottom } = this.rect;
    return { left, top, right, bottom, width: right - left, height: bottom - top };
  }
  getClientRects(): unknown[] {
    return this.rendered ? [this.rect] : [];
  }
  focus(): void {
    this.ownerDocument.activeElement = this;
  }
  dispatchEvent(event: { type: string }): void {
    this.dispatched.push(event.type);
  }
}

/**
 * A page: a root holding an anchor button and, after it, a popover of 200 by 100 with a field
 * in it; and an outside button.
 */
function page(anchorRect: Rect = { left: 350, top: 100, right: 450, bottom: 130 }) {
  const document = new StubDocument();
  const root = new Stub(document, "root");
  (root as unknown as { ownerDocument: StubDocument }).ownerDocument = document;
  const anchor = root.add(new Stub(document, "button"));
  anchor.rect = anchorRect;
  anchor.focusable = true;
  const popover = root.add(new Stub(document, "div"));
  popover.setAttribute("popover", "auto");
  popover.setAttribute("data-spar-edge", "bottom");
  popover.rect = { left: 0, top: 0, right: 200, bottom: 100 };
  const field = popover.add(new Stub(document, "input"));
  field.focusable = true;
  const outside = root.add(new Stub(document, "button"));
  let clock = 1000;
  const popovers = new Popovers(root as unknown as Element, () => clock);
  return {
    document,
    root,
    anchor,
    popover,
    field,
    outside,
    popovers,
    advance: (ms: number) => (clock += ms),
    show: (opener: Stub | null = anchor) => popovers.show(popover as unknown as HTMLElement, opener as unknown as Element),
    hide: () => popovers.hide(popover as unknown as HTMLElement),
    /** The page light-dismisses the popover: the engine closes it, and its `toggle` event follows. */
    lightDismiss: () => {
      popover.open = false;
      root.fire({ type: "toggle", target: popover, newState: "closed" });
    },
  };
}

describe("Popovers", () => {
  test("opening shows the popover, places it below the anchor with the arrow at its center, and focuses inside", () => {
    const p = page();
    p.show();
    assert.equal(p.popover.open, true);
    assert.equal(p.popover.style.left, "300px", "centered on the anchor's 400");
    assert.equal(p.popover.style.top, "138px", "below the anchor with the gap");
    assert.equal(p.popover.getAttribute("data-spar-side"), "bottom");
    assert.equal(p.popover.styles.get("--spar-popover-arrow-offset"), "100px");
    assert.equal(p.document.activeElement, p.field);
  });

  test("it focuses the popover itself when nothing inside takes the focus", () => {
    const p = page();
    p.field.focusable = false;
    p.show();
    assert.equal(p.document.activeElement, p.popover);
  });

  test("it flips to the other side with no room and clamps inside the window", () => {
    const p = page({ left: 700, top: 560, right: 790, bottom: 590 });
    p.show();
    assert.equal(p.popover.getAttribute("data-spar-side"), "top");
    assert.equal(p.popover.style.top, "452px");
    assert.equal(p.popover.style.left, "592px", "kept 8 from the right edge");
    assert.equal(p.popover.styles.get("--spar-popover-arrow-offset"), "153px");
  });

  test("leading and trailing follow the text direction", () => {
    const p = page();
    p.popover.setAttribute("data-spar-edge", "trailing");
    p.show();
    assert.equal(p.popover.getAttribute("data-spar-side"), "right");
    const rtl = page();
    rtl.document.defaultView.getComputedStyle = () => ({ getPropertyValue: () => "", direction: "rtl" });
    rtl.popover.setAttribute("data-spar-edge", "trailing");
    rtl.show();
    assert.equal(rtl.popover.getAttribute("data-spar-side"), "left");
  });

  test("showing an open popover again does nothing", () => {
    const p = page();
    p.show();
    p.popover.shown.length = 0;
    p.document.activeElement = p.outside;
    p.show();
    assert.equal(p.document.activeElement, p.outside, "the focus is not pulled in again");
  });

  test("it repositions when the window resizes or an ancestor of the anchor scrolls", () => {
    const p = page();
    p.show();
    p.anchor.rect = { left: 350, top: 200, right: 450, bottom: 230 };
    p.document.defaultView.fire({ type: "resize" });
    assert.equal(p.popover.style.top, "238px");
    p.anchor.rect = { left: 350, top: 220, right: 450, bottom: 250 };
    p.document.fire({ type: "scroll", target: p.root });
    assert.equal(p.popover.style.top, "258px", "the root contains the anchor");
    p.anchor.rect = { left: 350, top: 300, right: 450, bottom: 330 };
    p.document.fire({ type: "scroll", target: p.popover });
    assert.equal(p.popover.style.top, "258px", "the popover's own scroll moves nothing");
  });

  describe("dismissal", () => {
    test("a light dismiss sends spar-dismiss once and gives the focus back to the opener", () => {
      const p = page();
      p.show();
      p.document.activeElement = null;
      p.lightDismiss();
      assert.deepEqual(p.popover.dispatched, ["spar-dismiss"]);
      assert.equal(p.document.activeElement, p.anchor);
      p.lightDismiss();
      assert.deepEqual(p.popover.dispatched, ["spar-dismiss"], "a second toggle is not a second dismissal");
    });

    test("the focus stays where the user put it", () => {
      const p = page();
      p.show();
      p.document.activeElement = p.outside;
      p.lightDismiss();
      assert.equal(p.document.activeElement, p.outside);
    });

    test("opening shows nothing to dismiss, and an open event is not one", () => {
      const p = page();
      p.show();
      p.root.fire({ type: "toggle", target: p.popover, newState: "open" });
      assert.deepEqual(p.popover.dispatched, []);
    });

    test("hidePopover closes without telling Swift and returns the focus", () => {
      const p = page();
      p.show();
      p.hide();
      assert.equal(p.popover.open, false);
      assert.equal(p.document.activeElement, p.anchor);
      p.root.fire({ type: "toggle", target: p.popover, newState: "closed" });
      assert.deepEqual(p.popover.dispatched, [], "the toggle of our own close is not a dismissal");
    });

    test("hidePopover on a popover that was already dismissed does nothing", () => {
      const p = page();
      p.show();
      p.lightDismiss();
      p.document.activeElement = p.outside;
      p.hide();
      assert.deepEqual(p.popover.dispatched, ["spar-dismiss"]);
      assert.equal(p.document.activeElement, p.outside);
    });

    test("an anchor that is not rendered closes the popover and tells Swift", () => {
      const p = page();
      p.anchor.rendered = false;
      p.show();
      assert.equal(p.popover.open, false, "a popover opened from a hidden screen closes");
      assert.deepEqual(p.popover.dispatched, ["spar-dismiss"]);
      const later = page();
      later.show();
      later.anchor.rendered = false;
      later.document.defaultView.fire({ type: "resize" });
      assert.equal(later.popover.open, false);
      assert.deepEqual(later.popover.dispatched, ["spar-dismiss"]);
    });
  });

  describe("the click on the anchor", () => {
    test("a press on the anchor of an open popover swallows its click once", () => {
      const p = page();
      p.show();
      p.document.fire({ type: "pointerdown" }, p.anchor);
      p.lightDismiss();
      p.document.fire({ type: "pointerup" }, p.anchor);
      const click = p.root.fire({ type: "click" }, p.anchor);
      assert.equal(click.propagationStopped, true);
      assert.equal(click.defaultPrevented, true);
      const next = p.root.fire({ type: "click" }, p.anchor);
      assert.equal(next.propagationStopped, undefined, "only the one click");
    });

    test("a press on something else leaves its click alone", () => {
      const p = page();
      p.show();
      p.document.fire({ type: "pointerdown" }, p.outside);
      p.document.fire({ type: "pointerup" }, p.outside);
      const click = p.root.fire({ type: "click" }, p.outside);
      assert.equal(click.propagationStopped, undefined);
    });

    test("a press inside the popover is not on the anchor", () => {
      const p = page();
      p.show();
      p.document.fire({ type: "pointerdown" }, p.field);
      const click = p.root.fire({ type: "click" }, p.field);
      assert.equal(click.propagationStopped, undefined);
    });

    test("a press on the anchor with no popover open is an ordinary click", () => {
      const p = page();
      p.document.fire({ type: "pointerdown" }, p.anchor);
      p.document.fire({ type: "pointerup" }, p.anchor);
      assert.equal(p.root.fire({ type: "click" }, p.anchor).propagationStopped, undefined);
    });

    test("a click too long after the release is a new one", () => {
      const p = page();
      p.show();
      p.document.fire({ type: "pointerdown" }, p.anchor);
      p.document.fire({ type: "pointerup" }, p.anchor);
      p.advance(600);
      assert.equal(p.root.fire({ type: "click" }, p.anchor).propagationStopped, undefined);
    });

    test("a cancelled press swallows nothing", () => {
      const p = page();
      p.show();
      p.document.fire({ type: "pointerdown" }, p.anchor);
      p.document.fire({ type: "pointercancel" }, p.anchor);
      assert.equal(p.root.fire({ type: "click" }, p.anchor).propagationStopped, undefined);
    });
  });

  test("closing the session hides what is open and removes every listener", () => {
    const p = page();
    p.show();
    p.popovers.close();
    assert.equal(p.popover.open, false);
    assert.equal(p.root.listenerCount(), 0);
    assert.equal(p.document.listenerCount(), 0);
    assert.equal(p.document.defaultView.listenerCount(), 0);
    assert.deepEqual(p.popover.dispatched, [], "the page's session ending is not a dismissal");
  });
});

describe("showPopover and hidePopover in a frame", () => {
  function session() {
    const context = setup();
    const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
    const builder = new FrameBuilder();
    // A popover holder, #2, and a plain div, #3.
    renderer.receive(
      builder.create(2, "div").prop(2, "popover", builder.str("auto")).insert(1, 2).create(3, "div").insert(1, 3).frame(),
    );
    const call = (node: number, method: string) =>
      renderer.receive(builder.push({ op: "call", node, method: builder.sid(method), args: [] }).frame());
    return { ...context, renderer, builder, call };
  }

  for (const method of ["showPopover", "hidePopover"]) {
    test(`${method} is legal on an element with a popover attribute`, () => {
      assert.deepEqual(session().call(2, method), []);
    });

    test(`${method} on an element without one is wrongNodeType`, () => {
      const { call, messages } = session();
      assert.equal(call(3, method)[0]?.code, "wrongNodeType");
      assert.equal(messages.filter((message) => (message as { t: string }).t === "error").length, 1);
      assert.equal(session().call(1, method)[0]?.code, "wrongNodeType", "not on the root either");
    });
  }

  test("the attribute may be set in the same frame, and a call after it is removed is refused", () => {
    const { renderer, builder, call } = session();
    const same = builder
      .create(4, "div").prop(4, "popover", builder.str("auto")).insert(1, 4)
      .push({ op: "call", node: 4, method: builder.sid("showPopover"), args: [] })
      .frame();
    assert.deepEqual(renderer.receive(same), []);
    const before = builder.create(5, "div").insert(1, 5)
      .push({ op: "call", node: 5, method: builder.sid("showPopover"), args: [] })
      .prop(5, "popover", builder.str("auto"))
      .frame();
    assert.equal(renderer.receive(before)[0]?.code, "wrongNodeType", "the attribute comes after the call");
    renderer.receive(builder.prop(2, "popover", { type: "null" }).frame());
    assert.equal(call(2, "showPopover")[0]?.code, "wrongNodeType");
  });
});
