import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { pageEnds } from "../src/scroll-edges.ts";

const root = { top: 0, right: 640, bottom: 480, left: 0 };

describe("pageEnds", () => {
  test("a place inside the root reaches no end", () => {
    assert.deepEqual(pageEnds({ top: 40, right: 600, bottom: 440, left: 40 }, root, false), []);
  });

  test("a place that reaches or passes the bottom reaches the block end", () => {
    assert.deepEqual(pageEnds({ top: 40, right: 240, bottom: 480, left: 0 }, root, false), ["block"]);
    assert.deepEqual(pageEnds({ top: 40, right: 240, bottom: 900, left: 0 }, root, false), ["block"]);
    assert.deepEqual(pageEnds({ top: 40, right: 240, bottom: 479.99, left: 0 }, root, false), ["block"], "within a layout unit");
  });

  test("the inline end is the right, or the left where text runs right to left", () => {
    const right = { top: 40, right: 640, bottom: 440, left: 241 };
    const left = { top: 40, right: 240, bottom: 440, left: 0 };
    assert.deepEqual(pageEnds(right, root, false), ["inline"]);
    assert.deepEqual(pageEnds(left, root, false), [], "the start of the page never scrolls it");
    assert.deepEqual(pageEnds(left, root, true), ["inline"]);
    assert.deepEqual(pageEnds(right, root, true), []);
  });

  test("a place that fills the root reaches both ends", () => {
    assert.deepEqual(pageEnds(root, root, false), ["block", "inline"]);
  });
});
