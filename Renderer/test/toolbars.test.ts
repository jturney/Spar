import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { Toolbars, toolbarTarget } from "../src/toolbars.ts";

describe("toolbarTarget", () => {
  test("Right goes forward and Left back, in left-to-right text", () => {
    assert.equal(toolbarTarget(4, 1, "ArrowRight", false), 2);
    assert.equal(toolbarTarget(4, 1, "ArrowLeft", false), 0);
  });

  test("Left and Right swap in right-to-left text", () => {
    assert.equal(toolbarTarget(4, 1, "ArrowRight", true), 0);
    assert.equal(toolbarTarget(4, 1, "ArrowLeft", true), 2);
  });

  test("a step wraps around", () => {
    assert.equal(toolbarTarget(4, 3, "ArrowRight", false), 0);
    assert.equal(toolbarTarget(4, 0, "ArrowLeft", false), 3);
    assert.equal(toolbarTarget(4, 0, "ArrowRight", true), 3);
  });

  test("Home and End go to the first and last, in either direction of text", () => {
    assert.equal(toolbarTarget(4, 2, "Home", false), 0);
    assert.equal(toolbarTarget(4, 1, "End", false), 3);
    assert.equal(toolbarTarget(4, 2, "Home", true), 0);
    assert.equal(toolbarTarget(4, 1, "End", true), 3);
  });

  test("nothing moves with no controls, or for another key", () => {
    assert.equal(toolbarTarget(0, 0, "ArrowRight", false), null);
    assert.equal(toolbarTarget(0, 0, "Home", false), null);
    assert.equal(toolbarTarget(4, 1, "ArrowDown", false), null);
    assert.equal(toolbarTarget(4, 1, "Tab", false), null);
  });
});

/**
 * Just enough of an element for the toolbar's key handling. `tags` says which of the selectors
 * the handler asks about an element matches: the kinds of control it is.
 */
class Control {
  readonly nodeType = 1;
  readonly bar: Bar;
  readonly kind: "button" | "text" | "popover";
  readonly focused: Control[];
  constructor(bar: Bar, kind: "button" | "text" | "popover") {
    this.bar = bar;
    this.kind = kind;
    this.focused = bar.focused;
  }
  closest(selector: string): unknown {
    if (selector === '[role="toolbar"]') {
      return this.bar;
    }
    if (selector === "[popover]") {
      return this.kind === "popover" ? this : null;
    }
    if (selector === "[hidden]") {
      return null;
    }
    if (selector.startsWith("textarea")) {
      // The keeps-arrows selector: a text field, or inside a menu.
      return this.kind === "text" || this.kind === "popover" ? this : null;
    }
    // The focusable selector.
    return this;
  }
  focus(): void {
    this.focused.push(this);
  }
}

class Bar {
  readonly nodeType = 1;
  readonly controls: Control[] = [];
  readonly focused: Control[] = [];
  direction = "ltr";
  readonly ownerDocument = { defaultView: { getComputedStyle: () => ({ direction: this.direction }) } };
  closest(selector: string): unknown {
    return selector === '[role="toolbar"]' ? this : null;
  }
  querySelectorAll(): Control[] {
    return this.controls;
  }
}

class Root {
  listener: ((event: unknown) => void) | null = null;
  addEventListener(_type: string, listener: (event: unknown) => void): void {
    this.listener = listener;
  }
  removeEventListener(): void {
    this.listener = null;
  }
}

function press(root: Root, target: unknown, key: string, extra: Record<string, unknown> = {}): { prevented: boolean } {
  const result = { prevented: false };
  root.listener?.({
    key,
    target,
    ctrlKey: false,
    metaKey: false,
    altKey: false,
    shiftKey: false,
    defaultPrevented: false,
    preventDefault: () => {
      result.prevented = true;
    },
    ...extra,
  });
  return result;
}

function setup(kinds: ("button" | "text" | "popover")[]): { root: Root; bar: Bar } {
  const root = new Root();
  const bar = new Bar();
  for (const kind of kinds) {
    bar.controls.push(new Control(bar, kind));
  }
  new Toolbars(root as unknown as Element);
  return { root, bar };
}

describe("Toolbars", () => {
  test("an arrow focuses the next control and keeps the browser from scrolling", () => {
    const { root, bar } = setup(["button", "button", "button"]);
    const result = press(root, bar.controls[0], "ArrowRight");
    assert.equal(result.prevented, true);
    assert.deepEqual(bar.focused, [bar.controls[1]]);
  });

  test("it wraps, and Home and End go to the ends", () => {
    const { root, bar } = setup(["button", "button", "button"]);
    press(root, bar.controls[2], "ArrowRight");
    press(root, bar.controls[1], "Home");
    press(root, bar.controls[0], "End");
    assert.deepEqual(bar.focused, [bar.controls[0], bar.controls[0], bar.controls[2]]);
  });

  test("Left and Right swap in right-to-left text", () => {
    const { root, bar } = setup(["button", "button", "button"]);
    bar.direction = "rtl";
    press(root, bar.controls[1], "ArrowLeft");
    assert.deepEqual(bar.focused, [bar.controls[2]]);
  });

  test("a text field keeps its keys and is not a stop", () => {
    const { root, bar } = setup(["button", "text", "button"]);
    const kept = press(root, bar.controls[1], "ArrowLeft");
    assert.equal(kept.prevented, false);
    assert.deepEqual(bar.focused, []);
    press(root, bar.controls[0], "ArrowRight");
    assert.deepEqual(bar.focused, [bar.controls[2]], "the arrow skips the field");
  });

  test("the items of a menu are not stops, and an open menu keeps its keys", () => {
    const { root, bar } = setup(["button", "popover", "button"]);
    assert.equal(press(root, bar.controls[1], "ArrowRight").prevented, false);
    press(root, bar.controls[0], "ArrowRight");
    assert.deepEqual(bar.focused, [bar.controls[2]]);
  });

  test("a key with a modifier, another key, or one already handled is left alone", () => {
    const { root, bar } = setup(["button", "button"]);
    assert.equal(press(root, bar.controls[0], "ArrowRight", { shiftKey: true }).prevented, false);
    assert.equal(press(root, bar.controls[0], "ArrowRight", { metaKey: true }).prevented, false);
    assert.equal(press(root, bar.controls[0], "ArrowDown").prevented, false);
    assert.equal(press(root, bar.controls[0], "ArrowRight", { defaultPrevented: true }).prevented, false);
    assert.deepEqual(bar.focused, []);
  });

  test("a target outside a toolbar is left alone", () => {
    const { root } = setup(["button"]);
    const outside = { nodeType: 1, closest: () => null };
    assert.equal(press(root, outside, "ArrowRight").prevented, false);
  });
});
