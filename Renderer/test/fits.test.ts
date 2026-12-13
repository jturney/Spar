import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { chooseFit, parseFitAxes } from "../src/fits.ts";

const both = { horizontal: true, vertical: true };
const across = { horizontal: true, vertical: false };
const down = { horizontal: false, vertical: true };

const ideals = [
  { width: 400, height: 40 },
  { width: 300, height: 40 },
  { width: 180, height: 80 },
];

describe("chooseFit", () => {
  test("the first child that fits is chosen", () => {
    assert.equal(chooseFit(ideals, { width: 500, height: 100 }, both), 0);
    assert.equal(chooseFit(ideals, { width: 400, height: 100 }, both), 0, "an exact fit fits");
    assert.equal(chooseFit(ideals, { width: 399, height: 100 }, both), 1);
    assert.equal(chooseFit(ideals, { width: 250, height: 100 }, both), 2);
  });

  test("the last child is chosen when none fits", () => {
    assert.equal(chooseFit(ideals, { width: 100, height: 100 }, both), 2);
    assert.equal(chooseFit(ideals, { width: 0.5, height: 1 }, both), 2);
  });

  test("an axis that is not measured never counts", () => {
    assert.equal(chooseFit(ideals, { width: 100, height: 100 }, down), 0);
    assert.equal(chooseFit(ideals, { width: 500, height: 10 }, across), 0);
    assert.equal(chooseFit(ideals, { width: 350, height: 10 }, across), 1);
  });

  test("an axis with no bound always fits", () => {
    assert.equal(chooseFit(ideals, { width: 350, height: null }, both), 1);
    assert.equal(chooseFit(ideals, { width: null, height: null }, both), 0);
    assert.equal(chooseFit(ideals, { width: null, height: 50 }, both), 0);
    assert.equal(chooseFit(ideals, { width: 200, height: 50 }, both), 2, "the last, which fits neither");
  });

  test("every measured axis must fit", () => {
    const tall = [
      { width: 100, height: 200 },
      { width: 100, height: 60 },
    ];
    assert.equal(chooseFit(tall, { width: 150, height: 100 }, both), 1);
    assert.equal(chooseFit(tall, { width: 150, height: 300 }, both), 0);
  });

  test("a size within a layout unit of the space fits", () => {
    assert.equal(chooseFit([{ width: 300.01, height: 1 }, { width: 10, height: 1 }], { width: 300, height: null }, both), 0);
    assert.equal(chooseFit([{ width: 300.1, height: 1 }, { width: 10, height: 1 }], { width: 300, height: null }, both), 1);
  });

  test("nothing to choose from is -1", () => {
    assert.equal(chooseFit([], { width: 100, height: 100 }, both), -1);
  });
});

describe("parseFitAxes", () => {
  test("names the axes it is given", () => {
    assert.deepEqual(parseFitAxes("horizontal"), across);
    assert.deepEqual(parseFitAxes("vertical"), down);
    assert.deepEqual(parseFitAxes("horizontal vertical"), both);
  });

  test("measures both when it names none", () => {
    assert.deepEqual(parseFitAxes(null), both);
    assert.deepEqual(parseFitAxes(""), both);
    assert.deepEqual(parseFitAxes("sideways"), both);
  });
});
