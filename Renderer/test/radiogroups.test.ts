import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { RadioGroups, radioTarget } from "../src/radiogroups.ts";

describe("radioTarget", () => {
  const all = [true, true, true];

  test("Right and Down go forward, Left and Up back, in left-to-right text", () => {
    assert.equal(radioTarget(all, 0, "ArrowRight", false), 1);
    assert.equal(radioTarget(all, 0, "ArrowDown", false), 1);
    assert.equal(radioTarget(all, 1, "ArrowLeft", false), 0);
    assert.equal(radioTarget(all, 1, "ArrowUp", false), 0);
  });

  test("Left and Right swap in right-to-left text, Up and Down do not", () => {
    assert.equal(radioTarget(all, 0, "ArrowRight", true), 2);
    assert.equal(radioTarget(all, 1, "ArrowLeft", true), 2);
    assert.equal(radioTarget(all, 1, "ArrowDown", true), 2);
    assert.equal(radioTarget(all, 1, "ArrowUp", true), 0);
  });

  test("a step wraps around", () => {
    assert.equal(radioTarget(all, 2, "ArrowRight", false), 0);
    assert.equal(radioTarget(all, 0, "ArrowLeft", false), 2);
  });

  test("a step skips radios that are not available", () => {
    assert.equal(radioTarget([true, false, true], 0, "ArrowRight", false), 2);
    assert.equal(radioTarget([true, false, true], 2, "ArrowLeft", false), 0);
    assert.equal(radioTarget([false, true, true], 1, "ArrowRight", false), 2);
    assert.equal(radioTarget([false, true, true], 2, "ArrowRight", false), 1);
  });

  test("a step from a radio that is not available goes to the next one in its direction", () => {
    assert.equal(radioTarget([true, false, true], 1, "ArrowRight", false), 2);
    assert.equal(radioTarget([true, false, true], 1, "ArrowLeft", false), 0);
  });

  test("Home and End go to the first and last available radios", () => {
    assert.equal(radioTarget([false, true, true, false], 2, "Home", false), 1);
    assert.equal(radioTarget([false, true, true, false], 1, "End", false), 2);
  });

  test("nothing moves with no available radio, or for another key", () => {
    assert.equal(radioTarget([false, false], 0, "ArrowRight", false), null);
    assert.equal(radioTarget([false, false], 0, "Home", false), null);
    assert.equal(radioTarget(all, 0, "a", false), null);
    assert.equal(radioTarget(all, 0, "Tab", false), null);
  });
});

/** Just enough of an element for the radio groups' key handling. */
class Radio {
  readonly nodeType = 1;
  readonly attributes = new Map<string, string>();
  readonly group: Group | null;
  clicks = 0;
  constructor(group: Group | null, attributes: Record<string, string> = {}) {
    this.group = group;
    this.attributes = new Map(Object.entries(attributes));
  }
  getAttribute(name: string): string | null {
    return this.attributes.get(name) ?? null;
  }
  hasAttribute(name: string): boolean {
    return this.attributes.has(name);
  }
  closest(selector: string): unknown {
    if (selector === '[role="radio"]') {
      return this;
    }
    return selector === '[role="radiogroup"]' ? this.group : null;
  }
  focus(): void {
    this.group?.focused.push(this);
  }
  click(): void {
    this.clicks++;
  }
}

class Group {
  readonly nodeType = 1;
  readonly radios: Radio[] = [];
  readonly focused: Radio[] = [];
  direction = "ltr";
  readonly ownerDocument = { defaultView: { getComputedStyle: () => ({ direction: this.direction }) } };
  closest(selector: string): unknown {
    return selector === '[role="radiogroup"]' ? this : null;
  }
  querySelectorAll(): Radio[] {
    return this.radios;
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
    preventDefault: () => {
      result.prevented = true;
    },
    ...extra,
  });
  return result;
}

function setup(attributes: Record<string, string>[]): { root: Root; group: Group; groups: RadioGroups } {
  const root = new Root();
  const group = new Group();
  for (const each of attributes) {
    group.radios.push(new Radio(group, { role: "radio", ...each }));
  }
  const groups = new RadioGroups(root as unknown as Element);
  return { root, group, groups };
}

describe("RadioGroups", () => {
  test("an arrow focuses the next available radio and clicks it once", () => {
    const { root, group } = setup([{}, { "aria-disabled": "true" }, {}]);
    const result = press(root, group.radios[0], "ArrowRight");
    assert.equal(result.prevented, true);
    assert.deepEqual(group.focused, [group.radios[2]]);
    assert.deepEqual(
      group.radios.map((radio) => radio.clicks),
      [0, 0, 1],
    );
  });

  test("it wraps, skips a disabled radio, and honors right-to-left", () => {
    const { root, group } = setup([{}, { disabled: "" }, {}]);
    press(root, group.radios[2], "ArrowRight");
    assert.equal(group.radios[0]?.clicks, 1);
    group.direction = "rtl";
    press(root, group.radios[0], "ArrowRight");
    assert.equal(group.radios[2]?.clicks, 1);
  });

  test("Home and End click the first and last", () => {
    const { root, group } = setup([{}, {}, {}]);
    press(root, group.radios[1], "End");
    press(root, group.radios[1], "Home");
    assert.deepEqual(
      group.radios.map((radio) => radio.clicks),
      [1, 0, 1],
    );
  });

  test("it handles no key with a modifier, and leaves other keys alone", () => {
    const { root, group } = setup([{}, {}]);
    assert.equal(press(root, group.radios[0], "ArrowRight", { shiftKey: true }).prevented, false);
    assert.equal(press(root, group.radios[0], "ArrowRight", { metaKey: true }).prevented, false);
    assert.equal(press(root, group.radios[0], " ").prevented, false);
    assert.equal(group.radios[1]?.clicks, 0);
  });

  test("a lone available radio keeps the key but clicks nothing", () => {
    const { root, group } = setup([{}, { "aria-disabled": "true" }]);
    assert.equal(press(root, group.radios[0], "ArrowRight").prevented, true);
    assert.equal(group.radios[0]?.clicks, 0);
  });

  test("close removes the listener", () => {
    const { root, groups } = setup([{}]);
    assert.notEqual(root.listener, null);
    groups.close();
    assert.equal(root.listener, null);
  });
});
