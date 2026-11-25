import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { type FakeElement, FakeResizeObserver, setup } from "./fake-dom.ts";

function withReaders() {
  const context = setup();
  const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
  const builder = new FrameBuilder();
  renderer.receive(
    builder.create(2, "div").insert(1, 2).listen(2, "resize", 5)
      .create(3, "div").insert(1, 3).listen(3, "resize", 6).frame(),
  );
  const observer = FakeResizeObserver.instances.at(-1) as FakeResizeObserver;
  const element = (index: number) => context.root.childNodes[index] as FakeElement;
  return { ...context, renderer, builder, observer, first: element(0), second: element(1) };
}

describe("size reports (protocol v2)", () => {
  test("listening for resize watches the element with one observer", () => {
    const { observer, first, second } = withReaders();
    assert.deepEqual([...observer.observed], [first, second]);
  });

  test("the sizes that change in one frame go to Swift in one message", () => {
    const { observer, first, second, messages } = withReaders();
    observer.report([[first, 320.5, 200], [second, 100, 40]]);
    assert.deepEqual(messages, [
      { t: "sizes", sizes: [{ h: 5, width: 320.5, height: 200 }, { h: 6, width: 100, height: 40 }] },
    ]);
  });

  test("an element that isn't rendered isn't reported, so it keeps its last size", () => {
    const { observer, first, second, messages } = withReaders();
    first.rendered = false;
    observer.report([[first, 0, 0], [second, 100, 40]]);
    assert.deepEqual(messages, [{ t: "sizes", sizes: [{ h: 6, width: 100, height: 40 }] }]);
    second.rendered = false;
    observer.report([[second, 0, 0]]);
    assert.equal(messages.length, 1, "a frame with nothing to report sends nothing");
  });

  test("unlistening or removing an element stops watching it", () => {
    const { renderer, builder, observer, second } = withReaders();
    renderer.receive(builder.push({ op: "unlisten", node: 2, event: builder.sid("resize") }).frame());
    assert.deepEqual([...observer.observed], [second]);
    renderer.receive(builder.push({ op: "remove", node: 3 }).frame());
    assert.deepEqual([...observer.observed], []);
  });
});
