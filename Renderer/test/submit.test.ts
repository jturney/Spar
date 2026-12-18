import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { FakeElement, FakeEvent, setup } from "./fake-dom.ts";

/** A renderer with an `input` (node 2), a `textarea` (3) and a search `input` (4). */
function mounted() {
  const context = setup();
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
  const builder = new FrameBuilder();
  builder.create(2, "input").insert(1, 2).create(3, "textarea").insert(1, 3);
  builder.create(4, "input").prop(4, "type", builder.str("search")).insert(1, 4);
  assert.deepEqual(renderer.receive(builder.frame()), []);
  const nodes = context.root.childNodes as FakeElement[];
  return { ...context, renderer, builder, input: nodes[0] as FakeElement, area: nodes[1] as FakeElement };
}

const press = (element: FakeElement, init: Record<string, unknown> = {}) => {
  const event = new FakeEvent("keydown", { key: "Enter", isComposing: false, keyCode: 13, shiftKey: false, ctrlKey: false, altKey: false, metaKey: false, ...init });
  element.dispatchEvent(event);
  return event;
};

describe("submitting a text field", () => {
  test("Return sends spar-submit with no value, and its default is prevented", () => {
    const context = mounted();
    context.renderer.receive(context.builder.listen(2, "spar-submit", 9).frame());
    context.messages.length = 0;
    const event = press(context.input);
    assert.deepEqual(context.messages, [{ t: "event", h: 9, kind: "spar-submit" }]);
    assert.equal(event.defaultPrevented, true);
  });

  test("typing is reported before the submit", () => {
    const context = mounted();
    context.renderer.receive(context.builder.listen(2, "input", 8).listen(2, "spar-submit", 9).frame());
    context.messages.length = 0;
    context.input.value = "abc";
    context.input.dispatchEvent(new FakeEvent("input"));
    press(context.input);
    assert.deepEqual(context.messages, [
      { t: "event", h: 8, kind: "input", value: "abc", seq: 1 },
      { t: "event", h: 9, kind: "spar-submit" },
    ]);
  });

  test("other keys, modifiers and composition do not submit", () => {
    const context = mounted();
    context.renderer.receive(context.builder.listen(2, "spar-submit", 9).frame());
    context.messages.length = 0;
    press(context.input, { key: "a" });
    for (const modifier of ["shiftKey", "ctrlKey", "altKey", "metaKey"]) {
      assert.equal(press(context.input, { [modifier]: true }).defaultPrevented, false, modifier);
    }
    assert.equal(press(context.input, { isComposing: true }).defaultPrevented, false, "composing");
    assert.equal(press(context.input, { keyCode: 229 }).defaultPrevented, false, "Safari's key that ends a composition");
    assert.equal(press(context.input, { defaultPrevented: true }).defaultPrevented, true);
    assert.deepEqual(context.messages, []);
  });

  test("a field nobody listens on keeps Return", () => {
    const context = mounted();
    context.messages.length = 0;
    assert.equal(press(context.input).defaultPrevented, false);
    assert.deepEqual(context.messages, []);
  });

  test("a text area never submits, whatever listens", () => {
    const context = mounted();
    context.renderer.receive(context.builder.listen(3, "spar-submit", 9).frame());
    context.messages.length = 0;
    assert.equal(press(context.area).defaultPrevented, false);
    assert.deepEqual(context.messages, []);
  });

  test("unlistening stops the submit", () => {
    const context = mounted();
    context.renderer.receive(context.builder.listen(2, "spar-submit", 9).frame());
    const b = context.builder;
    context.renderer.receive(b.push({ op: "unlisten", node: 2, event: b.sid("spar-submit") }).frame());
    context.messages.length = 0;
    press(context.input);
    assert.deepEqual(context.messages, []);
  });
});

describe("submitting a search field", () => {
  test("a submit listened for before the field's class is set is still forwarded once, with the text", () => {
    const context = setup();
    const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
    const b = new FrameBuilder();
    // The listener comes before the class, as a mount writes them.
    b.create(2, "input").prop(2, "type", b.str("search")).listen(2, "spar-submit", 9).prop(2, "class", b.str("spar-textfield spar-search-input")).insert(1, 2);
    assert.deepEqual(renderer.receive(b.frame()), []);
    const input = context.root.childNodes[0] as FakeElement;
    input.value = "cat";
    context.messages.length = 0;
    context.root.dispatchEvent(new FakeEvent("keydown", { target: input, key: "Enter" }));
    assert.deepEqual(context.messages, [{ t: "event", h: 9, kind: "spar-submit", value: "cat" }]);
  });
});
