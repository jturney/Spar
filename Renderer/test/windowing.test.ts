import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { nextRange, rangeKey, revealScrollTop, visibleRows } from "../src/windowing.ts";

describe("visibleRows", () => {
  test("the rows in view from the scroll position", () => {
    assert.deepEqual(visibleRows(0, 320, 32), { first: 0, end: 10 });
    assert.deepEqual(visibleRows(100, 320, 32), { first: 3, end: 14 });
  });

  test("a header that stays above the rows takes room from the view", () => {
    assert.deepEqual(visibleRows(0, 320, 32, 32), { first: 0, end: 9 });
  });

  test("at least one row is in view", () => {
    assert.deepEqual(visibleRows(0, 0, 32), { first: 0, end: 1 });
  });
});

describe("nextRange", () => {
  const rendered = { first: 100, end: 160, count: 1000 };

  test("nothing is asked for while the rows in view are well inside the rows rendered", () => {
    assert.equal(nextRange({ first: 120, end: 140 }, rendered, ""), undefined);
  });

  test("a view near the top or bottom edge asks for a range around it, at least ten rows each side", () => {
    assert.deepEqual(nextRange({ first: 102, end: 112 }, rendered, ""), { first: 92, end: 122 });
    assert.deepEqual(nextRange({ first: 150, end: 158 }, rendered, ""), { first: 140, end: 168 });
  });

  test("a margin is the size of the view when that is more than ten rows", () => {
    assert.deepEqual(nextRange({ first: 500, end: 540 }, rendered, ""), { first: 460, end: 580 });
  });

  test("the range is held to the rows there are", () => {
    const end = { first: 940, end: 1000, count: 1000 };
    assert.deepEqual(nextRange({ first: 992, end: 1000 }, end, ""), { first: 982, end: 1000 });
    // Rendered rows well beyond what the view needs are cut back, to the rows there are.
    assert.deepEqual(nextRange({ first: 990, end: 1000 }, end, ""), { first: 980, end: 1000 });
    assert.equal(nextRange({ first: 990, end: 1000 }, { first: 980, end: 1000, count: 1000 }, ""), undefined);
    assert.deepEqual(nextRange({ first: 0, end: 20 }, { first: 0, end: 0, count: 5 }, ""), { first: 0, end: 5 });
  });

  test("far more rows rendered than the view needs is cut back", () => {
    const before = { first: 0, end: 60, count: 10000 };
    assert.deepEqual(nextRange({ first: 0, end: 10 }, before, ""), { first: 0, end: 20 });
    assert.equal(nextRange({ first: 0, end: 10 }, { first: 0, end: 20, count: 10000 }, ""), undefined);
  });

  test("a range already asked for is not asked for again", () => {
    assert.equal(nextRange({ first: 102, end: 112 }, rendered, "92,122"), undefined);
  });

  test("a jump past the rows rendered asks for the rows around the view", () => {
    assert.deepEqual(nextRange({ first: 700, end: 720 }, rendered, ""), { first: 680, end: 740 });
  });
});

describe("rangeKey", () => {
  test("is what the page sends", () => {
    assert.equal(rangeKey({ first: 3, end: 9 }), "3,9");
  });
});

describe("revealScrollTop", () => {
  test("a row above the view scrolls up to it", () => {
    assert.equal(revealScrollTop(100, 32, 200, 320), 100);
  });

  test("a row below the view scrolls down until its bottom edge is the view's", () => {
    assert.equal(revealScrollTop(600, 32, 200, 320), 312);
  });

  test("a row in view leaves the scroll position alone", () => {
    assert.equal(revealScrollTop(250, 32, 200, 320), 200);
  });
});
