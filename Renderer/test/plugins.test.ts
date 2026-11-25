import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { PluginRegistry, pluginTag } from "../src/registry.ts";
import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { type FakeElement, setup } from "./fake-dom.ts";

/** A renderer whose plugin modules "load" when the test says, recording each import. */
function withPlugins() {
  const context = setup();
  const imports: string[] = [];
  let finish: (() => void) | undefined;
  let fail: ((error: Error) => void) | undefined;
  const registry = new PluginRegistry({ test: "plugins/test.js", maps: "plugins/maps.js" }, (url) => {
    imports.push(url);
    return new Promise<void>((resolve, reject) => {
      finish = resolve;
      fail = reject;
    });
  });
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send, registry });
  const builder = new FrameBuilder();
  const window = context.document.defaultView;
  const define = (tag: string, methods: Record<string, unknown> = {}) => {
    window.customElements.define(tag, class {});
    for (const element of context.root.childNodes as FakeElement[]) {
      if (element.localName === tag) {
        Object.assign(element, methods);
      }
    }
    finish?.();
  };
  return { ...context, renderer, builder, imports, define, fail: (error: Error) => fail?.(error) };
}

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

describe("plugin elements (protocol v2)", () => {
  test("a kind's custom element is spar-namespace-name", () => {
    assert.equal(pluginTag("charts/line"), "spar-charts-line");
  });

  test("hello lists the plugins the page can load, before any is loaded", () => {
    const { renderer, messages, imports } = withPlugins();
    renderer.start();
    assert.deepEqual((messages[0] as { plugins: string[] }).plugins, ["maps", "test"]);
    assert.deepEqual(imports, []);
  });

  test("the first element loads its plugin once, and patches apply to it at once", () => {
    const { renderer, builder, root, imports } = withPlugins();
    renderer.receive(
      builder.create(2, "test/badge").insert(1, 2).prop(2, "label", builder.str("new"))
        .create(3, "test/badge").insert(1, 3).frame(),
    );
    assert.deepEqual(imports, ["plugins/test.js"]);
    const badge = root.childNodes[0] as FakeElement;
    assert.equal(badge.localName, "spar-test-badge");
    assert.equal(badge.getAttribute("label"), "new");
  });

  test("calls wait until the element is defined, then run in order", async () => {
    const { renderer, builder, define } = withPlugins();
    const call = (method: string, value: number) =>
      builder.push({ op: "call", node: 2, method: builder.sid(method), args: [{ type: "int", value }] }).frame();
    renderer.receive(builder.create(2, "test/badge").insert(1, 2).frame());
    assert.deepEqual(renderer.receive(call("flash", 1)), []);
    assert.deepEqual(renderer.receive(call("flash", 2)), []);
    const seen: number[] = [];
    define("spar-test-badge", { flash: (value: number) => seen.push(value) });
    await flush();
    assert.deepEqual(seen, [1, 2]);
    renderer.receive(call("flash", 3));
    assert.deepEqual(seen, [1, 2, 3], "once defined, a call runs at once");
  });

  test("a call names one of the plugin's own methods, not one every element has", () => {
    const { renderer, builder } = withPlugins();
    // A rejected frame defines no strings, so define them in one that's accepted.
    for (const method of ["remove", "insertAdjacentHTML", "not a name"]) {
      builder.sid(method);
    }
    renderer.receive(builder.create(2, "test/badge").insert(1, 2).frame());
    for (const method of ["remove", "insertAdjacentHTML", "not a name"]) {
      const frame = builder.push({ op: "call", node: 2, method: builder.sid(method), args: [] }).frame();
      assert.equal(renderer.receive(frame)[0]?.code, "unknownMethod", method);
    }
  });

  test("malformed and unknown plugin kinds are rejected", () => {
    const { renderer, builder } = withPlugins();
    for (const kind of ["test/Badge", "test/a/b", "charts/line"]) {
      builder.sid(kind);
    }
    renderer.receive(builder.frame());
    for (const [kind, code] of [["test/Badge", "forbiddenKind"], ["test/a/b", "forbiddenKind"], ["charts/line", "unknownPlugin"]]) {
      const frame = builder.create(9, kind ?? "").frame();
      assert.equal(renderer.receive(frame)[0]?.code, code, kind);
    }
  });

  test("a renderer that doesn't load is reported once, not blamed on a frame", async () => {
    const { renderer, builder, messages, fail } = withPlugins();
    renderer.receive(builder.create(2, "maps/pin").insert(1, 2).create(3, "maps/pin").insert(1, 3).frame());
    fail(new Error("404"));
    await flush();
    assert.deepEqual(messages, [
      { t: "error", code: "pluginLoadFailed", offset: 0, detail: 'the renderer for plugin "maps" didn\'t load: 404' },
    ]);
  });
});
