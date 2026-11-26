import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { hiddenKeyframe, relativeChange, springTiming, transitionEffects } from "../src/motion.ts";
import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { type FakeElement, setup } from "./fake-dom.ts";

/** The spring's values over time, from its `linear()` easing. */
function curve(easing: string): number[] {
  return easing.replace(/^linear\(|\)$/g, "").split(",").map(Number);
}

describe("springs", () => {
  test("a spring without bounce rises to rest without passing it", () => {
    const timing = springTiming(0.5, 0);
    const values = curve(timing.easing);
    assert.equal(values[0], 0);
    assert.equal(values.at(-1), 1);
    assert.ok(values.every((value, index) => index === 0 || value >= (values[index - 1] ?? 0)));
    assert.ok(values.every((value) => value <= 1));
    assert.ok(timing.duration > 300 && timing.duration < 1500, `settles in ${timing.duration} ms`);
  });

  test("a bouncy spring overshoots, then settles", () => {
    const values = curve(springTiming(0.5, 0.3).easing);
    // A damping ratio of 0.7 overshoots by about 4.6%.
    assert.ok(Math.max(...values) > 1.03);
    assert.equal(values.at(-1), 1);
  });

  test("a longer spring takes longer, and no duration is no animation", () => {
    assert.ok(springTiming(1, 0).duration > springTiming(0.3, 0).duration);
    assert.deepEqual(springTiming(0, 0.2), { duration: 0, easing: "linear" });
  });
});

describe("moves", () => {
  test("an element moves only by what its parent didn't carry it", () => {
    const before = { x: 10, y: 100, width: 50, height: 20 };
    const parentBefore = { x: 0, y: 90, width: 200, height: 100 };
    // The parent moved down 30; the child moved down 30 with it, and 10 more on its own.
    const after = { x: 10, y: 140, width: 50, height: 20 };
    const parentAfter = { x: 0, y: 120, width: 200, height: 100 };
    assert.deepEqual(relativeChange(before, after, parentBefore, parentAfter), { dx: 0, dy: -10, width: 50, height: 20 });
    assert.deepEqual(relativeChange(before, after, undefined, undefined), { dx: 0, dy: -40, width: 50, height: 20 });
  });
});

describe("transitions", () => {
  test("a view fades unless it names its transition", () => {
    assert.deepEqual(transitionEffects(null, true), ["opacity"]);
    assert.deepEqual(transitionEffects("move-top opacity", false), ["move-top", "opacity"]);
    assert.deepEqual(transitionEffects("in:scale out:opacity", true), ["scale"]);
    assert.deepEqual(transitionEffects("in:scale out:opacity", false), ["opacity"]);
  });

  test("the hidden keyframe combines the effects, and leading follows the reading direction", () => {
    assert.deepEqual(hiddenKeyframe(["move-top", "opacity"], false), { transform: "translateY(-100%)", opacity: 0 });
    assert.deepEqual(hiddenKeyframe(["move-leading"], false), { transform: "translateX(-100%)" });
    assert.deepEqual(hiddenKeyframe(["move-leading"], true), { transform: "translateX(100%)" });
    assert.deepEqual(hiddenKeyframe(["scale"], false), { transform: "scale(0.85)", opacity: 0 });
    assert.equal(hiddenKeyframe(["identity"], false), null);
  });
});

describe("animate and leave (protocol v2)", () => {
  function mounted() {
    const context = setup();
    const renderer = new Renderer({ root: context.root as unknown as Element, send: context.send });
    const builder = new FrameBuilder();
    renderer.receive(builder.create(2, "div").insert(1, 2).create(3, "p").insert(2, 3).frame());
    return { ...context, renderer, builder };
  }

  test("where the page can't animate, a leaving element is hidden and reported left at once", async () => {
    const { renderer, builder, messages, root } = mounted();
    renderer.receive(
      builder.push({ op: "animate", scope: 1, duration: { type: "null" }, bounce: { type: "null" } })
        .push({ op: "leave", node: 3 }).frame(),
    );
    const paragraph = (root.childNodes[0] as FakeElement).childNodes[0] as FakeElement;
    assert.equal(paragraph.getAttribute("inert"), "");
    assert.equal(paragraph.getAttribute("aria-hidden"), "true");
    await Promise.resolve();
    assert.deepEqual(messages, [{ t: "left", nodes: [3] }]);
    renderer.receive(builder.push({ op: "remove", node: 3 }).frame());
    assert.equal((root.childNodes[0] as FakeElement).childNodes.length, 0);
  });

  test("a leaving element inserted again comes back", () => {
    const { renderer, builder, root } = mounted();
    renderer.receive(builder.push({ op: "leave", node: 3 }).frame());
    renderer.receive(builder.insert(2, 3).frame());
    const paragraph = (root.childNodes[0] as FakeElement).childNodes[0] as FakeElement;
    assert.equal(paragraph.getAttribute("inert"), null);
    assert.equal(paragraph.getAttribute("aria-hidden"), null);
  });

  const float = (value: number) => {
    const view = new DataView(new ArrayBuffer(8));
    view.setFloat64(0, value);
    return { type: "float" as const, value, bits: view.getBigUint64(0).toString(16).padStart(16, "0") };
  };
  const invalid: [string, Parameters<FrameBuilder["push"]>[0]][] = [
    ["a scope that doesn't exist", { op: "animate", scope: 9, duration: { type: "null" }, bounce: { type: "null" } }],
    ["a negative duration", { op: "animate", scope: 1, duration: float(-1), bounce: float(0) }],
    ["a duration without a bounce", { op: "animate", scope: 1, duration: float(0.4), bounce: { type: "null" } }],
    ["the root leaving", { op: "leave", node: 1 }],
  ];
  for (const [name, op] of invalid) {
    test(`rejects ${name}`, () => {
      const { renderer, builder } = mounted();
      assert.equal(renderer.receive(builder.push(op).frame()).length, 1);
    });
  }
});
