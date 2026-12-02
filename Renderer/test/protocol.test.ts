import assert from "node:assert/strict";
import { test } from "node:test";

import { FrameHeader } from "../src/protocol.ts";

test("frame header constants match the spec", () => {
  assert.deepEqual(FrameHeader.magic, [0x55, 0x49]);
  assert.equal(FrameHeader.protocolVersion, 5);
  assert.equal(FrameHeader.oldestVersion, 2);
  assert.equal(FrameHeader.byteCount, 8);
});
