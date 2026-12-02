import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { HOVER_EVENTS, HoverReports, hoverIsHeard } from "../src/hover.ts";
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

describe("HoverReports", () => {
  /** An element with the one property the reports read, and the messages it was told. */
  function listening(reports: HoverReports) {
    const element = { isConnected: true } as unknown as Element;
    const told: string[] = [];
    reports.listen(element, "pointerenter", () => told.push("enter"));
    reports.listen(element, "pointerleave", () => told.push("leave"));
    return { element, told, state: element as unknown as { isConnected: boolean } };
  }

  test("an event that says what Swift already knows is not sent", () => {
    const reports = new HoverReports();
    const { element } = listening(reports);
    assert.equal(reports.report(element, "pointerleave"), false, "never entered");
    assert.equal(reports.report(element, "pointerenter"), true);
    assert.equal(reports.report(element, "pointerenter"), false);
    assert.equal(reports.report(element, "pointerleave"), true);
  });

  test("a pointer that left during a drag is reported leaving when it ends", () => {
    const reports = new HoverReports();
    const { element, told } = listening(reports);
    reports.report(element, "pointerenter");
    reports.hold(element);
    reports.reconcile(() => false);
    assert.deepEqual(told, ["leave"]);
    assert.equal(reports.report(element, "pointerleave"), false, "the browser's own leave is not a second one");
  });

  test("a pointer that entered during a drag is reported entering when it ends", () => {
    const reports = new HoverReports();
    const { element, told } = listening(reports);
    reports.hold(element);
    reports.reconcile(() => true);
    assert.deepEqual(told, ["enter"]);
  });

  test("a pointer back where it was is not reported", () => {
    const reports = new HoverReports();
    const { element, told } = listening(reports);
    reports.report(element, "pointerenter");
    reports.hold(element);
    reports.reconcile(() => true);
    assert.deepEqual(told, []);
  });

  test("only elements that heard an event during the drag are checked, and once", () => {
    const reports = new HoverReports();
    const { element, told } = listening(reports);
    let checked = 0;
    reports.reconcile(() => (checked += 1, true));
    assert.equal(checked, 0);
    reports.hold(element);
    reports.reconcile(() => (checked += 1, true));
    reports.reconcile(() => (checked += 1, false));
    assert.equal(checked, 1);
    assert.deepEqual(told, ["enter"]);
  });

  test("an element no longer in the page is not reported", () => {
    const reports = new HoverReports();
    const { element, told, state } = listening(reports);
    reports.report(element, "pointerenter");
    reports.hold(element);
    state.isConnected = false;
    reports.reconcile(() => false);
    assert.deepEqual(told, []);
  });

  test("an element that stopped listening is not reported", () => {
    const reports = new HoverReports();
    const { element, told } = listening(reports);
    reports.hold(element);
    reports.unlisten(element, "pointerenter");
    reports.reconcile(() => true);
    assert.deepEqual(told, []);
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
