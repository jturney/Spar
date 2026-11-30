import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { fitHeight, placeAt, placeBeside, placeFixed, pointRect, type Rect } from "../src/placement.ts";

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

describe("placeBeside", () => {
  const options = { gap: 8, margin: 8, arrowInset: 12 };
  const size = { width: 200, height: 100 };
  // A 60 by 30 anchor in the middle of the window, centered at (400, 300).
  const middle = rect(370, 285, 430, 315);

  test("goes on the preferred side, centered on the anchor, with the arrow at its center", () => {
    assert.deepEqual(placeBeside(middle, size, view, "bottom", options), { left: 300, top: 323, side: "bottom", arrow: 100 });
    assert.deepEqual(placeBeside(middle, size, view, "top", options), { left: 300, top: 177, side: "top", arrow: 100 });
    assert.deepEqual(placeBeside(middle, size, view, "right", options), { left: 438, top: 250, side: "right", arrow: 50 });
    assert.deepEqual(placeBeside(middle, size, view, "left", options), { left: 162, top: 250, side: "left", arrow: 50 });
  });

  test("flips to the opposite side when the preferred one has no room and the opposite does", () => {
    assert.equal(placeBeside(rect(370, 500, 430, 530), size, view, "bottom", options).side, "top");
    assert.equal(placeBeside(rect(370, 500, 430, 530), size, view, "bottom", options).top, 392);
    assert.equal(placeBeside(rect(370, 10, 430, 40), size, view, "top", options).side, "bottom");
    assert.equal(placeBeside(rect(700, 285, 760, 315), size, view, "right", options).side, "left");
    assert.equal(placeBeside(rect(20, 285, 80, 315), size, view, "left", options).side, "right");
  });

  test("does not flip when the preferred side fits exactly", () => {
    // Room below: 600 - 484 - 8 - 8 = 100, exactly the height.
    assert.equal(placeBeside(rect(370, 454, 430, 484), size, view, "bottom", options).side, "bottom");
    assert.equal(placeBeside(rect(370, 455, 430, 485), size, view, "bottom", options).side, "top");
  });

  test("stays on the preferred side when the opposite has no more room", () => {
    const tall = { width: 200, height: 580 };
    assert.equal(placeBeside(rect(370, 200, 430, 230), tall, view, "bottom", options).side, "bottom");
    assert.equal(placeBeside(rect(370, 380, 430, 410), tall, view, "bottom", options).side, "top");
  });

  test("clamps along the cross axis and points the arrow at the anchor", () => {
    const nearLeft = placeBeside(rect(0, 285, 40, 315), size, view, "bottom", options);
    assert.equal(nearLeft.left, 8);
    assert.equal(nearLeft.arrow, 12, "the arrow keeps off the corner");
    const nearRight = placeBeside(rect(740, 285, 800, 315), size, view, "bottom", options);
    assert.equal(nearRight.left, 592);
    assert.equal(nearRight.arrow, 178);
    const between = placeBeside(rect(20, 285, 80, 315), size, view, "bottom", options);
    assert.equal(between.left, 8);
    assert.equal(between.arrow, 42);
    const nearTop = placeBeside(rect(300, 0, 340, 30), size, view, "right", options);
    assert.equal(nearTop.top, 8);
    assert.equal(nearTop.arrow, 12);
    const nearBottom = placeBeside(rect(300, 580, 340, 600), size, view, "right", options);
    assert.equal(nearBottom.top, 492);
    assert.equal(nearBottom.arrow, 88);
  });

  test("an element wider than the window starts at the margin", () => {
    const result = placeBeside(middle, { width: 900, height: 100 }, view, "bottom", options);
    assert.equal(result.left, 8);
  });

  test("never goes above or left of the window", () => {
    assert.equal(placeBeside(rect(0, 400, 40, 430), { width: 200, height: 700 }, view, "top", options).top, 0);
    assert.equal(placeBeside(rect(500, 100, 510, 130), { width: 700, height: 100 }, view, "left", options).left, 0);
  });
});
