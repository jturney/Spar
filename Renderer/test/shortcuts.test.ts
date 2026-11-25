import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { shortcutName } from "../src/apply.ts";
import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { FakeEvent, setup } from "./fake-dom.ts";

/** A renderer whose root listens for keydown, with `meta+s`, `meta+enter`, `enter` and `meta+a` listed. */
function withShortcuts() {
  const context = setup();
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
  const builder = new FrameBuilder();
  builder
    .prop(1, "data-spar-shortcuts", builder.str("meta+s meta+enter enter meta+a"))
    .listen(1, "keydown", 7)
    .create(2, "input")
    .insert(1, 2);
  assert.deepEqual(renderer.receive(builder.frame()), []);
  const field = context.root.childNodes[0];
  const press = (init: Record<string, unknown>, target: unknown = context.root) => {
    const event = new FakeEvent("keydown", { altKey: false, ctrlKey: false, metaKey: false, shiftKey: false, target, ...init });
    context.document.dispatchEvent(event);
    return event;
  };
  return { ...context, renderer, builder, field, press };
}

describe("keyboard shortcuts", () => {
  test("combinations are named with their modifiers in a fixed order", () => {
    const base = { code: "", altKey: false, ctrlKey: false, metaKey: false, shiftKey: false };
    assert.equal(shortcutName({ ...base, key: "S", metaKey: true, shiftKey: true }), "meta+shift+s");
    assert.equal(shortcutName({ ...base, key: "Enter", altKey: true, ctrlKey: true }), "alt+ctrl+enter");
    assert.equal(shortcutName({ ...base, key: " " }), "space");
  });

  test("with Option held, a letter or digit is named by its key, not the character macOS types", () => {
    const base = { altKey: true, ctrlKey: true, metaKey: true, shiftKey: false };
    assert.equal(shortcutName({ ...base, key: "¬", code: "KeyL" }), "alt+ctrl+meta+l");
    assert.equal(shortcutName({ ...base, key: "¡", code: "Digit1" }), "alt+ctrl+meta+1");
    assert.equal(shortcutName({ ...base, key: "Enter", code: "Enter" }), "alt+ctrl+meta+enter");
    assert.equal(
      shortcutName({ ...base, altKey: false, key: "ł", code: "KeyL" }),
      "ctrl+meta+ł",
      "without Option, the character typed names the key, as on other layouts",
    );
  });

  test("the root hears listed combinations from anywhere in the document, and takes them", () => {
    const { press, messages } = withShortcuts();
    const save = press({ key: "s", metaKey: true }, null);
    assert.ok(save.defaultPrevented, "the browser's own Save doesn't open");
    assert.deepEqual(messages.at(-1), { t: "event", h: 7, kind: "keydown", key: "s", mods: ["meta"] });

    const count = messages.length;
    const other = press({ key: "p", metaKey: true });
    assert.equal(other.defaultPrevented, false, "unlisted combinations are left alone");
    assert.equal(messages.length, count, "and not sent");
  });

  test("a focused text field keeps the keys it needs, even listed ones", () => {
    const { press, field, messages } = withShortcuts();
    const count = messages.length;
    const enter = press({ key: "Enter" }, field);
    assert.equal(enter.defaultPrevented, false, "Return without Command belongs to the field");
    const selectAll = press({ key: "a", metaKey: true }, field);
    assert.equal(selectAll.defaultPrevented, false, "so does select all");
    assert.equal(messages.length, count, "neither reaches the app");

    const shortcut = press({ key: "Enter", metaKey: true }, field);
    assert.ok(shortcut.defaultPrevented, "a listed combination with Command still works");
    assert.equal(messages.length, count + 1);

    const outside = press({ key: "Enter" });
    assert.ok(outside.defaultPrevented, "outside a field, listed Return is the app's");
    assert.equal(messages.length, count + 2);
  });

  test("the list is read when the key is pressed, and unlisten stops the root hearing keys", () => {
    const { press, renderer, builder, messages } = withShortcuts();
    renderer.receive(builder.prop(1, "data-spar-shortcuts", builder.str("meta+p")).frame());
    const count = messages.length;
    press({ key: "s", metaKey: true });
    assert.equal(messages.length, count, "meta+s is no longer listed");
    press({ key: "p", metaKey: true });
    assert.equal(messages.length, count + 1);
    renderer.receive(builder.push({ op: "unlisten", node: 1, event: builder.sid("keydown") }).frame());
    press({ key: "p", metaKey: true });
    assert.equal(messages.length, count + 1);
  });
});
