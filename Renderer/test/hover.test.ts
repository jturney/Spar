import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { HOVER_EVENTS, hoverIsHeard } from "../src/hover.ts";
import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { FakeElement, FakeEvent, setup } from "./fake-dom.ts";

/** An event as the page makes it, with the kind of pointer that caused it. */
function pointerEvent(type: string, pointerType: string): Event {
  return new FakeEvent(type, { pointerType }) as unknown as Event;
}

describe("hoverIsHeard", () => {
  test("a mouse or pen is heard", () => {
    assert.equal(hoverIsHeard(pointerEvent("pointerenter", "mouse"), false), true);
    assert.equal(hoverIsHeard(pointerEvent("pointerleave", "pen"), false), true);
  });

  test("a finger is not heard, in either direction", () => {
    assert.equal(hoverIsHeard(pointerEvent("pointerenter", "touch"), false), false);
    assert.equal(hoverIsHeard(pointerEvent("pointerleave", "touch"), false), false);
  });

  test("nothing is heard while a drag runs, from any pointer", () => {
    for (const pointerType of ["mouse", "pen", "touch"]) {
      assert.equal(hoverIsHeard(pointerEvent("pointerenter", pointerType), true), false);
      assert.equal(hoverIsHeard(pointerEvent("pointerleave", pointerType), true), false);
    }
  });

  test("an event with no pointer type is heard, as a pointer that doesn't say is a mouse", () => {
    assert.equal(hoverIsHeard(new FakeEvent("pointerenter") as unknown as Event, false), true);
  });

  test("only the two pointer events are hover events", () => {
    assert.deepEqual([...HOVER_EVENTS].sort(), ["pointerenter", "pointerleave"]);
  });
});

describe("through the renderer", () => {
  /** A div, node 2, listening for both events with handlers 7 and 8. */
  function mounted() {
    const context = setup();
    const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
    const b = new FrameBuilder();
    b.create(2, "div").insert(1, 2).listen(2, "pointerenter", 7).listen(2, "pointerleave", 8);
    assert.deepEqual(renderer.receive(b.frame()), []);
    const target = context.root.childNodes[0] as FakeElement;
    context.messages.length = 0;
    return { ...context, renderer, target, b };
  }

  test("a mouse's enter and leave are sent with their handlers", () => {
    const { target, messages } = mounted();
    target.dispatchEvent(new FakeEvent("pointerenter", { pointerType: "mouse" }));
    target.dispatchEvent(new FakeEvent("pointerleave", { pointerType: "mouse" }));
    assert.deepEqual(messages, [
      { t: "event", h: 7, kind: "pointerenter" },
      { t: "event", h: 8, kind: "pointerleave" },
    ]);
  });

  test("a finger's enter and leave send nothing", () => {
    const { target, messages } = mounted();
    target.dispatchEvent(new FakeEvent("pointerenter", { pointerType: "touch" }));
    target.dispatchEvent(new FakeEvent("pointerleave", { pointerType: "touch" }));
    assert.deepEqual(messages, []);
  });

  test("unlistening stops the events", () => {
    const { target, messages, renderer, b } = mounted();
    assert.deepEqual(
      renderer.receive(b.push({ op: "unlisten", node: 2, event: b.sid("pointerenter") }).frame()),
      [],
    );
    target.dispatchEvent(new FakeEvent("pointerenter", { pointerType: "mouse" }));
    assert.deepEqual(messages, []);
  });
});
