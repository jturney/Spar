import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { customSections, debugSections } from "../scripts/wasm-sections.ts";

/** A module with the given sections: id, then contents. */
function module(...sections: [number, number[]][]): Uint8Array {
  const bytes = [0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00];
  for (const [id, contents] of sections) {
    bytes.push(id, ...leb128(contents.length), ...contents);
  }
  return new Uint8Array(bytes);
}

function leb128(value: number): number[] {
  const bytes: number[] = [];
  do {
    let byte = value & 0x7f;
    value >>>= 7;
    if (value !== 0) {
      byte |= 0x80;
    }
    bytes.push(byte);
  } while (value !== 0);
  return bytes;
}

function custom(name: string, size: number): [number, number[]] {
  const encoded = [...new TextEncoder().encode(name)];
  return [0, [...leb128(encoded.length), ...encoded, ...new Array<number>(size).fill(7)]];
}

describe("a release module's sections", () => {
  test("custom sections are named in order, past other sections and long sizes", () => {
    const parsed = module([1, [0x60, 0x00, 0x00]], custom("name", 3), custom(".debug_info", 300), [10, [0, 0]], custom(".debug_str", 1));
    assert.deepEqual(customSections(parsed), ["name", ".debug_info", ".debug_str"]);
  });

  test("debug sections are found, and the name section isn't one", () => {
    assert.deepEqual(debugSections(module(custom("name", 3), custom(".debug_line", 200))), [".debug_line"]);
    assert.deepEqual(debugSections(module(custom("name", 3), [10, [0]])), []);
  });

  test("a module that isn't one, or is cut short, is refused rather than passed", () => {
    assert.throws(() => customSections(new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8])), /not a Wasm module/);
    const whole = module(custom(".debug_info", 40));
    assert.throws(() => customSections(whole.subarray(0, whole.length - 5)), /past the module's end/);
  });
});
