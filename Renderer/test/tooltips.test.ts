import assert from "node:assert/strict";
import { afterEach, beforeEach, describe, test } from "node:test";

import { Tooltips, type TooltipTimers } from "../src/tooltips.ts";
import { FakeDocument, FakeElement, FakeEvent, setup } from "./fake-dom.ts";

/** What a tooltip needs of an element, beyond what the fake DOM gives. */
type TipElement = FakeElement & {
  textContent: string;
  rect: { left: number; top: number; right: number; bottom: number };
  focusVisible: boolean;
  popoverOpen: boolean;
};

const proto = FakeElement.prototype as unknown as Record<string, unknown>;
const patched = ["nodeType", "matches", "getBoundingClientRect", "showPopover", "hidePopover"] as const;
const originals = new Map<string, PropertyDescriptor | undefined>();

beforeEach(() => {
  for (const name of patched) {
    originals.set(name, Object.getOwnPropertyDescriptor(FakeElement.prototype, name));
  }
  Object.defineProperty(proto, "nodeType", { value: 1, configurable: true });
  proto.matches = function (this: TipElement, selector: string): boolean {
    return selector === ":focus-visible" ? this.focusVisible : false;
  };
  proto.getBoundingClientRect = function (this: TipElement) {
    return this.rect ?? { left: 0, top: 0, right: 100, bottom: 20, width: 100, height: 20 };
  };
  proto.showPopover = function (this: TipElement) {
    this.popoverOpen = true;
  };
  proto.hidePopover = function (this: TipElement) {
    this.popoverOpen = false;
  };
});

afterEach(() => {
  for (const name of patched) {
    const original = originals.get(name);
    if (original === undefined) {
      delete proto[name];
    } else {
      Object.defineProperty(FakeElement.prototype, name, original);
    }
  }
  delete (globalThis as { MutationObserver?: unknown }).MutationObserver;
});

/** Manual time: callbacks run when a test moves the clock past them. */
class Clock implements TooltipTimers {
  time = 1000;
  private nextHandle = 1;
  private readonly pending = new Map<number, { at: number; callback: () => void }>();
  now(): number {
    return this.time;
  }
  set(callback: () => void, milliseconds: number): unknown {
    const handle = this.nextHandle++;
    this.pending.set(handle, { at: this.time + milliseconds, callback });
    return handle;
  }
  clear(handle: unknown): void {
    this.pending.delete(handle as number);
  }
  advance(milliseconds: number): void {
    const end = this.time + milliseconds;
    for (;;) {
      const due = [...this.pending.entries()].filter(([, item]) => item.at <= end).sort((a, b) => a[1].at - b[1].at)[0];
      if (due === undefined) {
        break;
      }
      this.pending.delete(due[0]);
      this.time = due[1].at;
      due[1].callback();
    }
    this.time = end;
  }
}

function event(type: string, target: unknown, init: Record<string, unknown> = {}): FakeEvent {
  return new FakeEvent(type, { target, stopPropagation() {}, ...init });
}

function fixture() {
  const { document, root } = setup();
  const body = root.parentNode as FakeElement;
  (document as { body: unknown }).body = body;
  Object.assign(document.defaultView, { innerWidth: 800, innerHeight: 600 });
  const clock = new Clock();
  const tooltips = new Tooltips(root as unknown as Element, clock);
  const make = (help: string | null, rect = { left: 10, top: 10, right: 90, bottom: 30 }): TipElement => {
    const element = document.createElement("button") as TipElement;
    if (help !== null) {
      element.setAttribute("data-spar-help", help);
    }
    element.rect = rect;
    element.focusVisible = false;
    root.append(element);
    return element;
  };
  const tip = (): TipElement | undefined =>
    body.childNodes.find((node) => (node as FakeElement).getAttribute?.("role") === "tooltip") as TipElement | undefined;
  const hover = (element: unknown, init: Record<string, unknown> = {}) =>
    root.dispatchEvent(event("pointerover", element, { pointerType: "mouse", ...init }));
  const unhover = (element: unknown, to: unknown = null) =>
    root.dispatchEvent(event("pointerout", element, { pointerType: "mouse", relatedTarget: to }));
  return { document, root, body, clock, tooltips, make, tip, hover, unhover };
}

const shows = (tip: TipElement | undefined): boolean => tip?.popoverOpen === true;

describe("tooltips", () => {
  test("show after the delay over an element with help, and carry its text", () => {
    const { clock, make, tip, hover } = fixture();
    const button = make("Add a row");
    hover(button);
    assert.equal(tip(), undefined);
    clock.advance(499);
    assert.equal(tip(), undefined);
    clock.advance(1);
    assert.equal(shows(tip()), true);
    assert.equal(tip()?.textContent, "Add a row");
    assert.equal(tip()?.getAttribute("popover"), "manual");
    assert.equal(tip()?.getAttribute("role"), "tooltip");
    assert.equal(tip()?.getAttribute("aria-hidden"), "true");
  });

  test("are placed below the element, with the popover offset between", () => {
    const { clock, make, tip, hover } = fixture();
    const button = make("Add a row");
    hover(button);
    clock.advance(500);
    assert.equal((tip()?.style as unknown as Record<string, string>)["position"], "fixed");
    assert.equal((tip()?.style as unknown as Record<string, string>)["left"], "10px");
    // The element's bottom is 30 and the default offset 8.
    assert.equal((tip()?.style as unknown as Record<string, string>)["top"], "38px");
  });

  test("ignore an element without help", () => {
    const { clock, make, tip, hover } = fixture();
    hover(make(null));
    clock.advance(2000);
    assert.equal(tip(), undefined);
  });

  test("find help on an ancestor of the pointed element", () => {
    const { clock, document, make, tip, hover } = fixture();
    const button = make("Outer");
    const inner = document.createElement("span");
    button.append(inner);
    hover(inner);
    clock.advance(500);
    assert.equal(tip()?.textContent, "Outer");
  });

  test("do not show for touch", () => {
    const { clock, make, tip, hover } = fixture();
    hover(make("Tip"), { pointerType: "touch" });
    clock.advance(2000);
    assert.equal(tip(), undefined);
  });

  test("hide when the pointer leaves, after a grace period", () => {
    const { clock, make, tip, hover, unhover } = fixture();
    const button = make("Tip");
    hover(button);
    clock.advance(500);
    unhover(button);
    assert.equal(shows(tip()), true);
    clock.advance(150);
    assert.equal(shows(tip()), false);
  });

  test("do not show when the pointer leaves before the delay", () => {
    const { clock, make, tip, hover, unhover } = fixture();
    const button = make("Tip");
    hover(button);
    clock.advance(300);
    unhover(button);
    clock.advance(1000);
    assert.equal(tip(), undefined);
  });

  test("stay while the pointer moves onto the tooltip, and hide when it leaves that", () => {
    const { clock, make, tip, hover, unhover } = fixture();
    const button = make("Tip");
    hover(button);
    clock.advance(500);
    const element = tip();
    assert.ok(element);
    unhover(button, element);
    clock.advance(1000);
    assert.equal(shows(element), true);
    element.dispatchEvent(event("pointerout", element, { relatedTarget: null }));
    clock.advance(150);
    assert.equal(shows(element), false);
  });

  test("stay through the gap between the element and the tooltip", () => {
    const { clock, make, tip, hover, unhover } = fixture();
    const button = make("Tip");
    hover(button);
    clock.advance(500);
    unhover(button, null);
    clock.advance(100);
    const element = tip();
    assert.ok(element);
    element.dispatchEvent(event("pointerover", element));
    clock.advance(1000);
    assert.equal(shows(element), true);
  });

  test("show the next element at once within the warm window", () => {
    const { clock, make, tip, hover, unhover } = fixture();
    const first = make("First");
    const second = make("Second");
    hover(first);
    clock.advance(500);
    unhover(first, second);
    hover(second);
    assert.equal(tip()?.textContent, "Second");
    assert.equal(shows(tip()), true);
  });

  test("show the next at once just after one hid, but not long after", () => {
    const { clock, make, tip, hover, unhover } = fixture();
    const first = make("First");
    const second = make("Second");
    hover(first);
    clock.advance(500);
    unhover(first, null);
    clock.advance(150);
    assert.equal(shows(tip()), false);
    clock.advance(100);
    hover(second);
    assert.equal(shows(tip()), true);
    assert.equal(tip()?.textContent, "Second");
    unhover(second, null);
    clock.advance(150 + 400);
    hover(first);
    assert.equal(tip()?.textContent, "Second");
    assert.equal(shows(tip()), false);
    clock.advance(500);
    assert.equal(tip()?.textContent, "First");
    assert.equal(shows(tip()), true);
  });

  test("show for keyboard focus only", () => {
    const { clock, root, make, tip } = fixture();
    const button = make("Tip");
    root.dispatchEvent(event("focusin", button));
    clock.advance(2000);
    assert.equal(tip(), undefined);
    button.focusVisible = true;
    root.dispatchEvent(event("focusin", button));
    clock.advance(500);
    assert.equal(shows(tip()), true);
    root.dispatchEvent(event("focusout", button));
    assert.equal(shows(tip()), false);
  });

  test("hide on Escape without moving the focus, and only when one shows", () => {
    const { clock, document, make, tip, hover } = fixture();
    const button = make("Tip");
    const before = document.activeElement;
    const idle = event("keydown", null, { key: "Escape" });
    document.dispatchEvent(idle);
    assert.equal(idle.defaultPrevented, false);
    hover(button);
    clock.advance(500);
    const escape = event("keydown", null, { key: "Escape" });
    document.dispatchEvent(escape);
    assert.equal(shows(tip()), false);
    assert.equal(escape.defaultPrevented, true);
    assert.equal(document.activeElement, before);
    assert.deepEqual(button.calls, []);
  });

  test("hide on a press, and on a scroll", () => {
    const { clock, document, root, make, tip, hover } = fixture();
    const button = make("Tip");
    hover(button);
    clock.advance(500);
    root.dispatchEvent(event("pointerdown", button));
    assert.equal(shows(tip()), false);
    hover(make("Other"));
    clock.advance(500);
    assert.equal(shows(tip()), true);
    document.dispatchEvent(event("scroll", null));
    assert.equal(shows(tip()), false);
  });

  test("follow the text while shown, and hide when the element goes", () => {
    const observers: { callback: () => void }[] = [];
    (globalThis as { MutationObserver?: unknown }).MutationObserver = class {
      constructor(callback: () => void) {
        observers.push({ callback });
      }
      observe(): void {}
      disconnect(): void {}
    };
    const { clock, make, tip, hover } = fixture();
    const button = make("One");
    hover(button);
    clock.advance(500);
    button.setAttribute("data-spar-help", "Two");
    observers[0]?.callback();
    assert.equal(tip()?.textContent, "Two");
    button.remove();
    observers[0]?.callback();
    assert.equal(shows(tip()), false);
  });

  test("read the delay from the token", () => {
    const { clock, document, root, make, tip, hover } = fixture();
    (document.defaultView as unknown as Record<string, unknown>).getComputedStyle = () => ({
      getPropertyValue: (name: string) => (name === "--spar-tooltip-delay" ? " 0.25s" : ""),
    });
    void root;
    const button = make("Tip");
    hover(button);
    clock.advance(249);
    assert.equal(tip(), undefined);
    clock.advance(1);
    assert.equal(shows(tip()), true);
  });

  test("close removes the listeners and the element", () => {
    const { clock, document, root, body, tooltips, make, tip, hover } = fixture();
    const button = make("Tip");
    hover(button);
    clock.advance(500);
    assert.ok(tip());
    tooltips.close();
    assert.equal(tip(), undefined);
    assert.equal(root.listenerCount(), 0);
    assert.equal((document as FakeDocument).listenerCount(), 0);
    void body;
  });
});
