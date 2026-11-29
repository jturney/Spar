import assert from "node:assert/strict";
import { test } from "node:test";

import { decodeFrame } from "../src/decode.ts";
import { ProtocolError } from "../src/protocol.ts";
import { encodeFrame } from "./encode.ts";
import { fixtures } from "./fixtures.ts";

/**
 * Drops the number a float value carries next to its bits, after checking the two agree, and
 * writes a bytes value's bytes as hex, as the fixtures do.
 */
function withoutFloatNumbers(value: unknown): unknown {
  if (value instanceof Uint8Array) {
    return value;
  }
  if (Array.isArray(value)) {
    return value.map(withoutFloatNumbers);
  }
  if (value && typeof value === "object") {
    const object = value as Record<string, unknown>;
    if (object.type === "bytes" && object.bytes instanceof Uint8Array) {
      return { type: "bytes", hex: [...object.bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("") };
    }
    if (object.type === "float") {
      const view = new DataView(new ArrayBuffer(8));
      view.setBigUint64(0, BigInt("0x" + String(object.bits)));
      assert.ok(Object.is(object.value, view.getFloat64(0)), `float ${object.bits} decoded as ${object.value}`);
      return { type: "float", bits: object.bits };
    }
    return Object.fromEntries(Object.entries(object).map(([key, field]) => [key, withoutFloatNumbers(field)]));
  }
  return value;
}

test("the shared fixtures are present", () => {
  assert.ok(fixtures.length >= 30, `found ${fixtures.length} fixtures`);
});

for (const fixture of fixtures) {
  test(`fixture ${fixture.name}`, () => {
    const { ops: expectedOps, error } = fixture.expected;
    if (expectedOps) {
      const decoded = decodeFrame(fixture.bytes);
      assert.deepEqual(withoutFloatNumbers(decoded.ops), expectedOps);
      assert.equal(decoded.offsets.length, decoded.ops.length);
      assert.ok(decoded.offsets.every((offset, index) => index === 0 ? offset === 8 : offset > (decoded.offsets[index - 1] ?? 0)));
    } else {
      assert.ok(error, "a fixture has ops or an error");
      assert.throws(() => decodeFrame(fixture.bytes), (thrown: unknown) => {
        assert.ok(thrown instanceof ProtocolError);
        assert.deepEqual({ code: thrown.code, offset: thrown.offset }, error);
        return true;
      });
    }
  });
}

test("the test encoder reproduces every valid fixture byte for byte", () => {
  for (const fixture of fixtures.filter((fixture) => fixture.expected.ops)) {
    const ops = decodeFrame(fixture.bytes).ops;
    assert.deepEqual(encodeFrame(ops), fixture.bytes, fixture.name);
  }
});

test("decodes from a view into a larger buffer", () => {
  const frame = encodeFrame([{ op: "remove", node: 5 }]);
  const buffer = new Uint8Array(frame.length + 6);
  buffer.set(frame, 3);
  assert.deepEqual(decodeFrame(buffer.subarray(3, 3 + frame.length)).ops, [{ op: "remove", node: 5 }]);
});

test("decodes strings from shared memory", () => {
  const frame = encodeFrame([{ op: "defineString", sid: 1, value: "héllo" }]);
  const shared = new Uint8Array(new SharedArrayBuffer(frame.length));
  shared.set(frame);
  assert.deepEqual(decodeFrame(shared).ops, [{ op: "defineString", sid: 1, value: "héllo" }]);
});

test("keeps a leading byte order mark", () => {
  const frame = encodeFrame([{ op: "defineString", sid: 1, value: "\uFEFFx" }]);
  assert.deepEqual(decodeFrame(frame).ops, [{ op: "defineString", sid: 1, value: "\uFEFFx" }]);
});

test("integers at the range ends round-trip", () => {
  for (const value of [0, -1, 1, -64, 64, 2 ** 53 - 1, -(2 ** 53 - 1), 2 ** 52 + 1, -(2 ** 52) - 1]) {
    const op = { op: "setProp", node: 2, key: 1, value: { type: "int", value } } as const;
    assert.deepEqual(decodeFrame(encodeFrame([op])).ops, [op], String(value));
  }
});

test("every strict prefix of a frame is truncated at its length", () => {
  const bytes = fixtures.find((fixture) => fixture.name === "counter-mount")?.bytes;
  assert.ok(bytes);
  for (let length = 0; length < bytes.length; length++) {
    assert.throws(() => decodeFrame(bytes.subarray(0, length)), { code: "truncated", offset: length });
  }
});
