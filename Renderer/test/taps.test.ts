import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { tapTarget, type TapElement } from "../src/taps.ts";

/** Just enough of an element for deciding a tap: its name, attributes, parent and label control. */
function element(localName: string, attributes: Record<string, string> = {}, parent: TapElement | null = null): TapElement {
  return {
    localName,
    parentElement: parent,
    getAttribute: (name) => attributes[name] ?? null,
    hasAttribute: (name) => name in attributes,
  };
}

const nobody = () => false;

describe("tapTarget", () => {
  test("a click inside a tappable element taps it, for a count it lists", () => {
    const root = element("div");
    const card = element("div", { "data-spar-tap": "1" }, root);
    const text = element("span", {}, card);
    assert.equal(tapTarget(text, root, 1, nobody), card);
    assert.equal(tapTarget(card, root, 1, nobody), card);
    assert.equal(tapTarget(text, root, 2, nobody), null);
  });

  test("a click with no count, as from the keyboard or a script, taps nothing", () => {
    const root = element("div");
    const card = element("div", { "data-spar-tap": "1" }, root);
    assert.equal(tapTarget(card, root, 0, nobody), null);
  });

  test("an element with a double and a single tap hears either", () => {
    const root = element("div");
    const photo = element("span", { "data-spar-tap": "2 1" }, root);
    assert.equal(tapTarget(photo, root, 1, nobody), photo);
    assert.equal(tapTarget(photo, root, 2, nobody), photo);
    assert.equal(tapTarget(photo, root, 3, nobody), null);
  });

  test("the innermost tap that lists the count wins, and one that doesn't lets it through", () => {
    const root = element("div");
    const card = element("div", { "data-spar-tap": "1" }, root);
    const inner = element("span", { "data-spar-tap": "2" }, card);
    assert.equal(tapTarget(inner, root, 2, nobody), inner);
    assert.equal(tapTarget(inner, root, 1, nobody), card);
  });

  test("a click that starts on a control inside taps nothing", () => {
    const root = element("div");
    const card = element("div", { "data-spar-tap": "1" }, root);
    for (const [name, attributes] of [
      ["button", {}],
      ["a", {}],
      ["input", {}],
      ["select", {}],
      ["textarea", {}],
      ["summary", {}],
      ["dialog", {}],
      ["div", { popover: "auto" }],
      ["div", { contenteditable: "" }],
      ["div", { role: "button" }],
      ["div", { role: "menuitem" }],
      ["div", { role: "menu" }],
      ["div", { role: "link" }],
      ["div", { role: "checkbox" }],
      ["div", { role: "switch" }],
      ["div", { role: "tab" }],
      ["div", { role: "option" }],
    ] as const) {
      const control = element(name, attributes, card);
      const label = element("span", {}, control);
      assert.equal(tapTarget(label, root, 1, nobody), null, `${name} ${JSON.stringify(attributes)}`);
    }
  });

  test("a label for a control is a control, and one for nothing isn't", () => {
    const root = element("div");
    const card = element("div", { "data-spar-tap": "1" }, root);
    const forControl = { ...element("label", {}, card), control: {} };
    assert.equal(tapTarget(forControl, root, 1, nobody), null);
    const plain = { ...element("label", {}, card), control: null };
    assert.equal(tapTarget(plain, root, 1, nobody), card);
  });

  test("an element inside with its own click handler keeps the click", () => {
    const root = element("div");
    const card = element("div", { "data-spar-tap": "1" }, root);
    const heard = element("div", {}, card);
    const text = element("span", {}, heard);
    assert.equal(
      tapTarget(text, root, 1, (candidate) => candidate === heard),
      null,
    );
    // The tappable element's own click handler is not in the way.
    assert.equal(
      tapTarget(text, root, 1, (candidate) => candidate === card),
      card,
    );
  });

  test("nothing outside the root is tapped", () => {
    const outer = element("div", { "data-spar-tap": "1" });
    const root = element("div", {}, outer);
    const text = element("span", {}, root);
    assert.equal(tapTarget(text, root, 1, nobody), null);
  });
});
