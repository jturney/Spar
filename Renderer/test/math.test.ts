import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { MathModel, type MathSurface } from "../src/math/model.ts";

/** A surface that draws by writing a line in a log, and fails for TeX that has a `!`. */
function surface() {
  const log: string[] = [];
  const failures: string[] = [];
  const target: MathSurface = {
    draw(tex, display) {
      if (tex.includes("!")) {
        throw new Error(`bad TeX: ${tex}`);
      }
      log.push(`${display ? "display" : "text"} ${tex}`);
    },
    clear: () => log.push("clear"),
    fail: (message) => failures.push(message),
  };
  return { log, failures, model: new MathModel(target) };
}

describe("a formula's model", () => {
  test("setting the TeX draws it, and changing the TeX or the style draws it again", () => {
    const { model, log } = surface();
    model.setTex("x^2");
    model.setDisplay(false);
    model.setTex("y^2");
    assert.deepEqual(log, ["display x^2", "text x^2", "text y^2"]);
  });

  test("setting a property to the value it has draws nothing", () => {
    const { model, log } = surface();
    model.setTex("x");
    model.setTex("x");
    model.setDisplay(true);
    assert.deepEqual(log, ["display x"]);
  });

  test("TeX that fails shows nothing and is reported once, however often it is set again", () => {
    const { model, log, failures } = surface();
    model.setTex("a!");
    model.setTex("a!");
    model.setDisplay(false);
    assert.deepEqual(log, ["clear", "clear"]);
    assert.deepEqual(failures, ["bad TeX: a!"]);
  });

  test("a new failure after a change is reported again, and so is the same TeX after it drew", () => {
    const { model, failures } = surface();
    model.setTex("a!");
    model.setTex("b!");
    model.setTex("fine");
    model.setTex("b!");
    assert.deepEqual(failures, ["bad TeX: a!", "bad TeX: b!", "bad TeX: b!"]);
  });

  test("empty TeX shows nothing and fails nothing", () => {
    const { model, log, failures } = surface();
    model.setTex("x");
    model.setTex("");
    assert.deepEqual(log, ["display x", "clear"]);
    assert.deepEqual(failures, []);
  });
});
