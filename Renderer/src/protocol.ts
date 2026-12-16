/**
 * Types and constants of the patch protocol. `docs/protocol.md` is the source of truth.
 *
 * Decoded ops have exactly the shape of the shared fixtures' JSON in `Tests/ProtocolFixtures/`,
 * except that a float value also carries its `value` as a number next to its exact `bits`, and a
 * bytes value carries its bytes as a `Uint8Array` where the fixtures write them as `hex`.
 */

/** Fixed values in the header that opens every patch frame. */
export const FrameHeader = {
  /** The two magic bytes that open every frame, `0x55 0x49` ("UI"). */
  magic: [0x55, 0x49] as const,
  /** The patch protocol version this renderer speaks. */
  protocolVersion: 8,
  /** The oldest version it reads: v3 to v8 only add to v2, so a v2 build's frames read the same. */
  oldestVersion: 2,
  /** The frame kind of a patch batch, the only kind in version 1. */
  patchBatchKind: 0x01,
  /** The size of the frame header in bytes. */
  byteCount: 8,
} as const;

/** The one-byte codes that open each op on the wire. */
export const Opcode = {
  defineString: 0x01,
  create: 0x02,
  createText: 0x03,
  setText: 0x04,
  setProp: 0x05,
  setStyle: 0x06,
  setClass: 0x07,
  insert: 0x08,
  remove: 0x09,
  listen: 0x0a,
  unlisten: 0x0b,
  call: 0x0c,
  setInputValue: 0x0d,
  animate: 0x0e,
  leave: 0x0f,
  refuseDrops: 0x10,
} as const;

/** The largest unsigned varint and the largest integer magnitude, `2^53 - 1`. */
export const MAX_UNSIGNED = Number.MAX_SAFE_INTEGER;

/** A typed value carried by `setProp`, `setStyle` and `call`. */
export type Value =
  | { type: "null" }
  | { type: "bool"; value: boolean }
  | { type: "int"; value: number }
  /** `bits` is the IEEE 754 bit pattern as 16 lowercase hex digits. */
  | { type: "float"; value: number; bits: string }
  | { type: "string"; sid: number }
  /** Raw bytes, which only calls take; v3. */
  | { type: "bytes"; bytes: Uint8Array };

/** One decoded op. Ids and sids are plain numbers. */
export type Op =
  | { op: "defineString"; sid: number; value: string }
  | { op: "create"; node: number; kind: number }
  | { op: "createText"; node: number; text: number }
  | { op: "setText"; node: number; text: number }
  | { op: "setProp"; node: number; key: number; value: Value }
  | { op: "setStyle"; node: number; key: number; value: Value }
  | { op: "setClass"; node: number; classes: number }
  | { op: "insert"; parent: number; child: number; before: number }
  | { op: "remove"; node: number }
  | { op: "listen"; node: number; event: number; handler: number }
  | { op: "unlisten"; node: number; event: number }
  | { op: "call"; node: number; method: number; args: Value[] }
  | { op: "setInputValue"; node: number; value: number; seq: number }
  | { op: "animate"; scope: number; duration: Value; bounce: Value }
  | { op: "leave"; node: number }
  /** The drop destinations that refuse the drag in progress, each with its reason, or sid 0 when it takes the drag again; v8. */
  | { op: "refuseDrops"; refusals: { node: number; reason: number }[] };

/** Codes for frames that fail to decode. */
export type DecodeErrorCode =
  | "badMagic"
  | "unsupportedVersion"
  | "unknownFrameKind"
  | "lengthMismatch"
  | "truncated"
  | "unknownOp"
  | "unknownValueTag"
  | "varintOverflow"
  | "overlongVarint"
  | "invalidUTF8";

/** Codes for ops that decode but cannot be applied. */
export type ApplyErrorCode =
  | "unknownNode"
  | "duplicateNode"
  | "unknownString"
  | "stringOutOfOrder"
  | "wrongNodeType"
  | "invalidInsert"
  | "forbiddenKind"
  | "forbiddenProp"
  | "unknownMethod"
  | "invalidValue"
  | "unknownPlugin";

/**
 * A failure that isn't any frame's fault, sent on its own with offset 0: a plugin's renderer
 * that didn't load.
 */
export type AsyncErrorCode = "pluginLoadFailed";

/** Every code the renderer reports in an `error` message. */
export type ErrorCode = DecodeErrorCode | ApplyErrorCode | AsyncErrorCode;

/** A rejected frame or op: what went wrong and the frame-relative byte offset where. */
export class ProtocolError extends Error {
  readonly code: ErrorCode;
  readonly offset: number;

  constructor(code: ErrorCode, offset: number, reason?: string) {
    super(`${reason ?? code} at offset ${offset}`);
    this.name = "ProtocolError";
    this.code = code;
    this.offset = offset;
  }
}
