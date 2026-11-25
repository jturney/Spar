import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { type FakeElement, FakeEvent, setup } from "./fake-dom.ts";

function withDialog() {
  const context = setup();
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
  const builder = new FrameBuilder();
  // A button that opens the dialog, and the dialog, listening for Escape.
  renderer.receive(
    builder.create(2, "button").insert(1, 2).create(3, "dialog").insert(1, 3)
      .create(4, "button").insert(3, 4).listen(3, "cancel", 7).frame(),
  );
  const element = (index: number) => context.root.childNodes[index] as FakeElement;
  const call = (node: number, method: string) => builder.push({ op: "call", node, method: builder.sid(method), args: [] }).frame();
  return { ...context, renderer, builder, opener: element(0), dialog: element(1), call };
}

describe("modal dialogs (protocol v2)", () => {
  test("showModal and close open and close a dialog", () => {
    const { renderer, dialog, call } = withDialog();
    assert.deepEqual(renderer.receive(call(3, "showModal")), []);
    assert.equal(dialog.open, true);
    assert.deepEqual(renderer.receive(call(3, "showModal")), []);
    assert.deepEqual(dialog.calls, ["showModal"], "showing an open dialog does nothing");
    assert.deepEqual(renderer.receive(call(3, "close")), []);
    assert.equal(dialog.open, false);
  });

  test("dialog methods apply to dialogs only", () => {
    const { renderer, builder, messages } = withDialog();
    builder.sid("showModal");
    builder.sid("close");
    renderer.receive(builder.frame());
    const onButton = builder.push({ op: "call", node: 2, method: builder.sid("showModal"), args: [] }).frame();
    assert.equal(renderer.receive(onButton)[0]?.code, "wrongNodeType");
    const onRoot = builder.push({ op: "call", node: 1, method: builder.sid("close"), args: [] }).frame();
    assert.equal(renderer.receive(onRoot)[0]?.code, "wrongNodeType");
    assert.equal(messages.filter((message) => (message as { t: string }).t === "error").length, 2);
  });

  test("closing returns the focus to the element last clicked when nothing had it", () => {
    const { renderer, document, opener, dialog, call } = withDialog();
    document.dispatchEvent(new FakeEvent("click", { target: opener }));
    renderer.receive(call(3, "showModal"));
    (dialog.childNodes[0] as FakeElement).focus();
    renderer.receive(call(3, "close"));
    assert.equal(document.activeElement, opener);
  });

  test("a click on a button's label makes the button the opener", () => {
    const { renderer, document, opener, dialog, call } = withDialog();
    const label = document.createElement("span");
    opener.insertBefore(label, null);
    document.dispatchEvent(new FakeEvent("click", { target: label }));
    renderer.receive(call(3, "showModal"));
    (dialog.childNodes[0] as FakeElement).focus();
    renderer.receive(call(3, "close"));
    assert.equal(document.activeElement, opener);
  });

  test("closing leaves the focus alone when the page already moved it out of the dialog", () => {
    const { renderer, document, opener, call } = withDialog();
    const elsewhere = document.createElement("input");
    document.dispatchEvent(new FakeEvent("click", { target: opener }));
    renderer.receive(call(3, "showModal"));
    elsewhere.focus();
    renderer.receive(call(3, "close"));
    assert.equal(document.activeElement, elsewhere);
  });

  test("Escape is stopped and forwarded once, so only Swift closes a dialog", () => {
    const { renderer, dialog, messages, call } = withDialog();
    renderer.receive(call(3, "showModal"));
    const escape = new FakeEvent("keydown", { key: "Escape", isComposing: false, stopPropagation: () => {} });
    dialog.dispatchEvent(escape);
    assert.equal(escape.defaultPrevented, true, "the browser doesn't close the dialog");
    assert.deepEqual(messages, [{ t: "event", h: 7, kind: "cancel" }]);

    const cancel = new FakeEvent("cancel");
    dialog.dispatchEvent(cancel);
    assert.equal(cancel.defaultPrevented, true);
    assert.equal(messages.length, 2, "a cancel event from elsewhere is forwarded too");

    const other = new FakeEvent("keydown", { key: "a", isComposing: false, stopPropagation: () => {} });
    dialog.dispatchEvent(other);
    assert.equal(other.defaultPrevented, false, "other keys pass through");
    const composing = new FakeEvent("keydown", { key: "Escape", isComposing: true, stopPropagation: () => {} });
    dialog.dispatchEvent(composing);
    assert.equal(composing.defaultPrevented, false, "Escape that ends an input method's composition is the field's");
    assert.equal(messages.length, 2);
    assert.equal(dialog.open, true);
  });

  test("unlistening removes both the key and cancel listeners", () => {
    const { renderer, builder, dialog } = withDialog();
    assert.equal(dialog.listenerCount(), 2);
    renderer.receive(builder.push({ op: "unlisten", node: 3, event: builder.sid("cancel") }).frame());
    assert.equal(dialog.listenerCount(), 0);
  });
});
