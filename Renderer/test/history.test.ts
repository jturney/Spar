import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { setup } from "./fake-dom.ts";

function withHistory() {
  const context = setup();
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
  const builder = new FrameBuilder();
  const window = context.document.defaultView;
  return { ...context, renderer, builder, window };
}

describe("history and the title (protocol v2)", () => {
  test("hello carries the location, so Swift can start on a deep link", () => {
    const { renderer, window, messages } = withHistory();
    window.location.hash = '#/[{"record":{"_0":7}}]';
    renderer.start();
    assert.deepEqual(messages.at(-1), {
      t: "hello",
      protocol: [2, 9],
      plugins: [],
      platform: "apple",
      location: '#/[{"record":{"_0":7}}]',
      timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone,
    });
  });

  test("pushHistory and replaceHistory add and replace entries carrying Swift's index", () => {
    const { renderer, builder, window } = withHistory();
    const call = (method: string, url: string, index: number) =>
      builder.push({ op: "call", node: 1, method: builder.sid(method), args: [builder.str(url), { type: "int", value: index }] });
    assert.deepEqual(renderer.receive(call("replaceHistory", "#/[]", 0).frame()), []);
    assert.deepEqual(renderer.receive(call("pushHistory", "#/[1]", 1).frame()), []);
    assert.deepEqual(window.entries, [
      { state: { spar: 0 }, url: "#/[]" },
      { state: { spar: 1 }, url: "#/[1]" },
    ]);
    assert.equal(window.location.hash, "#/[1]");
  });

  test("the back and forward buttons tell Swift the entry's index", () => {
    const { renderer, builder, window, messages } = withHistory();
    const call = (method: string, url: string, index: number) =>
      builder.push({ op: "call", node: 1, method: builder.sid(method), args: [builder.str(url), { type: "int", value: index }] });
    renderer.receive(call("replaceHistory", "#/[]", 0).listen(1, "popstate", 9).frame());
    renderer.receive(call("pushHistory", "#/[1]", 1).frame());
    window.go(-1);
    assert.deepEqual(messages.at(-1), { t: "event", h: 9, kind: "popstate", value: "0" });
    window.go(1);
    assert.deepEqual(messages.at(-1), { t: "event", h: 9, kind: "popstate", value: "1" });
  });

  test("an entry Swift didn't make, such as an edited address bar, tells Swift the fragment", () => {
    const { renderer, builder, window, messages } = withHistory();
    const call = (method: string, url: string, index: number) =>
      builder.push({ op: "call", node: 1, method: builder.sid(method), args: [builder.str(url), { type: "int", value: index }] });
    renderer.receive(call("replaceHistory", "#/[]", 0).listen(1, "popstate", 9).frame());
    window.navigateToHash('#/[{"doc":"x"}]');
    assert.deepEqual(messages.at(-1), { t: "event", h: 9, kind: "popstate", value: '#/[{"doc":"x"}]' });
  });

  test("history methods take a URL and an index, on the root only", () => {
    const { renderer, builder, messages } = withHistory();
    // A rejected frame defines no strings, so define them in one that's accepted.
    for (const text of ["pushHistory", "focus", "#/"]) {
      builder.sid(text);
    }
    renderer.receive(builder.create(2, "div").insert(1, 2).frame());
    const onElement = builder
      .push({ op: "call", node: 2, method: builder.sid("pushHistory"), args: [builder.str("#/"), { type: "int", value: 1 }] })
      .frame();
    assert.equal(renderer.receive(onElement)[0]?.code, "wrongNodeType");
    const focusOnRoot = builder.push({ op: "call", node: 1, method: builder.sid("focus"), args: [] }).frame();
    assert.equal(renderer.receive(focusOnRoot)[0]?.code, "wrongNodeType");
    const missingIndex = builder.push({ op: "call", node: 1, method: builder.sid("pushHistory"), args: [builder.str("#/")] }).frame();
    assert.equal(renderer.receive(missingIndex)[0]?.code, "invalidValue");
    assert.equal(messages.filter((message) => (message as { t: string }).t === "error").length, 3);
  });

  test("the root's title attribute is the document's title", () => {
    const { renderer, builder, document } = withHistory();
    renderer.receive(builder.prop(1, "data-spar-title", builder.str("Budget")).frame());
    assert.equal(document.title, "Budget");
    renderer.receive(builder.create(2, "div").insert(1, 2).prop(2, "data-spar-title", builder.str("not me")).frame());
    assert.equal(document.title, "Budget", "only the root's attribute counts");
  });
});
