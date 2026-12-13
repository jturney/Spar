import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { FakeEvent, type FakeElement, serialize, setup } from "./fake-dom.ts";

/** An app's renderer with a slot, and an extension instance's renderer inside that slot. */
function withInstance() {
  const context = setup();
  const app = new Renderer({ root: context.root as unknown as Element, send: context.send });
  const appFrames = new FrameBuilder();
  assert.deepEqual(app.receive(appFrames.create(2, "div").insert(1, 2).frame()), []);
  const slot = context.root.childNodes[0] as FakeElement;
  const container = context.document.createElement("div");
  slot.insertBefore(container, null);
  const messages: unknown[] = [];
  const emitted: string[] = [];
  const instance = new Renderer({
    root: container as unknown as Element,
    send: (message) => messages.push(JSON.parse(message)),
    instance: { id: "x1", element: "reports/summary", emit: (json) => emitted.push(json) },
  });
  return { ...context, app, appFrames, slot, container, instance, messages, emitted, builder: new FrameBuilder() };
}

function call(builder: FrameBuilder, node: number, method: string, ...args: string[]): FrameBuilder {
  return builder.push({ op: "call", node, method: builder.sid(method), args: args.map((arg) => builder.str(arg)) });
}

describe("extension instance sessions", () => {
  test("hello names the instance and its element, and no location", () => {
    const { instance, messages, document } = withInstance();
    document.defaultView.location.hash = "#/[1]";
    instance.start();
    assert.deepEqual(messages, [
      { t: "hello", protocol: [2, 6], plugins: [], platform: "apple", instance: "x1", element: "reports/summary", timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone },
    ]);
  });

  test("a session renders only into its own root, beside the app's", () => {
    const { app, appFrames, instance, builder, root } = withInstance();
    // Both sessions use node 2; each id names a node in its own session only.
    assert.deepEqual(instance.receive(builder.create(2, "p").text(3, "inside").insert(2, 3).insert(1, 2).frame()), []);
    assert.deepEqual(app.receive(appFrames.prop(2, "data-spar-extension", appFrames.str("reports/summary")).frame()), []);
    assert.equal(
      serialize(root),
      '<main class="spar-root"><div data-spar-extension="reports/summary"><div class="spar-root"><p>"inside"</></></></>',
    );
  });

  test("emitEvent on the root hands the app the event's JSON", () => {
    const { instance, builder, emitted } = withInstance();
    assert.deepEqual(instance.receive(call(builder, 1, "emitEvent", '{"open":{"_0":3}}').frame()), []);
    assert.deepEqual(emitted, ['{"open":{"_0":3}}']);
  });

  test("emitEvent must be on the root and carry JSON, and the frame is all or nothing", () => {
    // Each rejected frame takes its strings with it, so each case starts a fresh instance.
    const attempts: [string, (builder: FrameBuilder) => FrameBuilder][] = [
      ["wrongNodeType", (builder) => call(builder.create(2, "div").insert(1, 2), 2, "emitEvent", "{}")],
      ["invalidValue", (builder) => call(builder.create(2, "div").insert(1, 2), 1, "emitEvent", "{open")],
      ["invalidValue", (builder) => builder.create(2, "div").insert(1, 2).push({ op: "call", node: 1, method: builder.sid("emitEvent"), args: [] })],
    ];
    for (const [code, frame] of attempts) {
      const { instance, builder, emitted, container } = withInstance();
      assert.deepEqual(instance.receive(frame(builder).frame()).map((error) => error.code), [code]);
      assert.deepEqual(emitted, []);
      assert.equal(container.childNodes.length, 0, "nothing in the rejected frame applied");
    }
  });

  test("an app's root has no emitEvent", () => {
    const { app, appFrames, messages } = withInstance();
    const errors = app.receive(call(appFrames, 1, "emitEvent", "{}").frame());
    assert.deepEqual(errors.map((error) => error.code), ["unknownMethod"]);
    assert.equal(messages.length, 0);
  });

  test("an instance can't reach the page: no history, title or overlay", () => {
    const { instance, builder, document, container } = withInstance();
    const window = document.defaultView;
    const push = builder.push({
      op: "call",
      node: 1,
      method: builder.sid("pushHistory"),
      args: [builder.str("#/[1]"), { type: "int", value: 1 }],
    });
    assert.deepEqual(instance.receive(push.frame()).map((error) => error.code), ["unknownMethod"]);
    assert.equal(window.entries.length, 1);

    // The rejected frame's strings went with it, so the next frame starts the table again.
    const windowListeners = window.listenerCount();
    const next = new FrameBuilder();
    const page = next
      .prop(1, "data-spar-title", next.str("Extension"))
      .prop(1, "data-spar-overlay", next.str("layout"))
      .listen(1, "popstate", 4);
    assert.deepEqual(instance.receive(page.frame()), []);
    assert.equal(document.title, "");
    assert.equal(window.listenerCount(), windowListeners, "popstate isn't heard from the window");
    assert.equal(container.getAttribute("data-spar-title"), "Extension", "attributes still apply");
  });

  test("an instance's root hears only keys pressed inside it", () => {
    const { instance, builder, document, container, messages } = withInstance();
    const documentListeners = document.listenerCount();
    instance.receive(builder.prop(1, "data-spar-shortcuts", builder.str("meta+s")).listen(1, "keydown", 7).frame());
    assert.equal(document.listenerCount(), documentListeners);
    const event = new FakeEvent("keydown", { key: "s", metaKey: true, altKey: false, ctrlKey: false, shiftKey: false });
    container.dispatchEvent(event);
    assert.deepEqual(messages.at(-1), { t: "event", h: 7, kind: "keydown", key: "s", mods: ["meta"] });
    assert.equal(event.defaultPrevented, true);
  });

  test("new inputs go to Swift as input messages; an app's renderer sends none", () => {
    const { instance, app, messages, document } = withInstance();
    instance.sendInput('{"year":2026}');
    assert.deepEqual(messages, [{ t: "input", value: '{"year":2026}' }]);
    app.sendInput("{}");
    assert.equal(document.title, "");
  });

  test("end tells Swift and leaves nothing of the session behind", () => {
    const { instance, builder, container, document, messages, slot } = withInstance();
    const documentListeners = document.listenerCount();
    instance.receive(
      builder.create(2, "button").listen(2, "click", 3).listen(2, "resize", 4).insert(1, 2).listen(1, "keydown", 5)
        .prop(1, "data-spar-shortcuts", builder.str("meta+s"))
        .push({ op: "setStyle", node: 1, key: builder.sid("--accent"), value: builder.str("red") })
        .frame(),
    );
    const button = container.childNodes[0] as FakeElement;
    instance.end();
    assert.deepEqual(messages.at(-1), { t: "end" });
    assert.equal(serialize(slot), "<div><div></></>");
    assert.equal(button.listenerCount(), 0);
    assert.equal(container.listenerCount(), 0);
    assert.equal(document.listenerCount(), documentListeners - 18, "the click recorder, the clipped text listener, the visibility listener, the tooltips' two, the sliders' three and the search fields' one, the menus' press listener, the popovers' four and the drags' four are gone too");
    // Later frames and inputs are ignored, and ending again sends nothing.
    assert.deepEqual(instance.receive(new FrameBuilder().create(9, "p").insert(1, 9).frame()), []);
    instance.sendInput("{}");
    instance.end();
    assert.equal(serialize(slot), "<div><div></></>");
    assert.deepEqual(messages.at(-1), { t: "end" });
    assert.equal(messages.filter((message) => (message as { t: string }).t === "end").length, 1);
  });

  test("an app's renderer can't be ended", () => {
    const { app, root, messages } = withInstance();
    app.end();
    assert.equal(messages.length, 0);
    assert.equal(root.childNodes.length, 1);
  });
});
