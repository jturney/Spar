import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { fitHeight, placeAt, placeFixed, pointRect, type Rect } from "../src/placement.ts";

const view = { width: 800, height: 600 };
const rect = (left: number, top: number, right: number, bottom: number): Rect => ({ left, top, right, bottom });

describe("placeAt", () => {
  test("goes below the anchor with the left edges aligned", () => {
    assert.deepEqual(placeAt(rect(100, 50, 160, 80), { width: 200, height: 120 }, view), { left: 100, top: 80 });
  });

  test("clamps inside the right edge of the window", () => {
    assert.deepEqual(placeAt(rect(700, 50, 760, 80), { width: 200, height: 120 }, view), { left: 600, top: 80 });
  });

  test("clamps to the left edge when wider than the window", () => {
    assert.deepEqual(placeAt(rect(40, 50, 100, 80), { width: 900, height: 120 }, view), { left: 0, top: 80 });
  });

  test("flips above when there is no room below", () => {
    assert.deepEqual(placeAt(rect(100, 500, 160, 530), { width: 200, height: 120 }, view), { left: 100, top: 380 });
  });

  test("fits exactly below without flipping", () => {
    assert.deepEqual(placeAt(rect(0, 450, 60, 480), { width: 50, height: 120 }, view), { left: 0, top: 480 });
  });

  test("stays below when the anchor has no more room above", () => {
    assert.deepEqual(placeAt(rect(0, 50, 60, 580), { width: 50, height: 200 }, view), { left: 0, top: 580 });
  });

  test("never goes above the window", () => {
    assert.equal(placeAt(rect(0, -30, 60, -10), { width: 50, height: 20 }, view).top, 0);
  });

  test("a pointer is a zero-size anchor", () => {
    const pointer = pointRect(300, 590);
    assert.deepEqual(pointer, rect(300, 590, 300, 590));
    assert.deepEqual(placeAt(pointer, { width: 100, height: 80 }, view), { left: 300, top: 510 });
    assert.deepEqual(placeAt(pointRect(300, 100), { width: 100, height: 80 }, view), { left: 300, top: 100 });
    assert.deepEqual(placeAt(pointRect(790, 100), { width: 100, height: 80 }, view), { left: 700, top: 100 });
  });
});

describe("placeFixed", () => {
  test("fixes the element and sets its position from its measured size", () => {
    const element = {
      style: {} as Record<string, string>,
      getBoundingClientRect: () => ({ width: 200, height: 120 }),
    };
    placeFixed(element as unknown as HTMLElement, rect(700, 500, 760, 530), view);
    assert.equal(element.style.position, "fixed");
    assert.equal(element.style.margin, "0");
    assert.equal(element.style.left, "600px");
    assert.equal(element.style.top, "380px");
  });
});

describe("fitHeight", () => {
  test("keeps the whole height when it fits below or above", () => {
    assert.equal(fitHeight(rect(0, 100, 60, 130), 300, view, 8), 300);
    assert.equal(fitHeight(rect(0, 500, 60, 530), 300, view, 8), 300);
  });

  test("keeps the room on the side with more when it fits neither", () => {
    assert.equal(fitHeight(rect(0, 300, 60, 330), 400, view, 8), 292);
    assert.equal(fitHeight(rect(0, 330, 60, 360), 400, view, 8), 322);
    assert.equal(fitHeight(rect(0, 500, 60, 530), 700, view, 8), 492);
  });

  test("is never negative", () => {
    assert.equal(fitHeight(rect(0, 2, 60, 598), 50, view, 8), 0);
  });
});
