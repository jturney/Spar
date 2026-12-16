import { FrameHeader, MAX_UNSIGNED, Opcode, type Op, ProtocolError, type Value } from "./protocol.ts";

/** A decoded frame: its ops in order, and the frame-relative offset of each op's first byte. */
export interface DecodedFrame {
  ops: Op[];
  offsets: number[];
}

const utf8 = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

/**
 * Decodes exactly one frame, checking the wire format only.
 *
 * Checks run in the order `docs/protocol.md` fixes, so this reports the same error as the Swift
 * decoder for the same bytes.
 *
 * @throws {ProtocolError} naming the first malformed field and its offset.
 */
export function decodeFrame(bytes: Uint8Array): DecodedFrame {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (bytes.length < FrameHeader.byteCount) {
    throw new ProtocolError("truncated", bytes.length);
  }
  if (view.getUint8(0) !== FrameHeader.magic[0] || view.getUint8(1) !== FrameHeader.magic[1]) {
    throw new ProtocolError("badMagic", 0);
  }
  const version = view.getUint8(2);
  if (version < FrameHeader.oldestVersion || version > FrameHeader.protocolVersion) {
    throw new ProtocolError("unsupportedVersion", 2, `unsupported version ${view.getUint8(2)}`);
  }
  if (view.getUint8(3) !== FrameHeader.patchBatchKind) {
    throw new ProtocolError("unknownFrameKind", 3, `unknown frame kind ${hexByte(view.getUint8(3))}`);
  }
  const end = FrameHeader.byteCount + view.getUint32(4, true);
  if (bytes.length < end) {
    throw new ProtocolError("truncated", bytes.length);
  }
  if (bytes.length > end) {
    throw new ProtocolError("lengthMismatch", end);
  }

  const reader = new Reader(bytes, view, FrameHeader.byteCount, end);
  const ops: Op[] = [];
  const offsets: number[] = [];
  while (reader.offset < end) {
    offsets.push(reader.offset);
    ops.push(reader.op());
  }
  return { ops, offsets };
}

class Reader {
  offset: number;
  private readonly bytes: Uint8Array;
  private readonly view: DataView;
  private readonly end: number;

  constructor(bytes: Uint8Array, view: DataView, offset: number, end: number) {
    this.bytes = bytes;
    this.view = view;
    this.offset = offset;
    this.end = end;
  }

  op(): Op {
    const start = this.offset;
    const code = this.byte();
    switch (code) {
      case Opcode.defineString:
        return { op: "defineString", sid: this.varint(), value: this.string() };
      case Opcode.create:
        return { op: "create", node: this.varint(), kind: this.varint() };
      case Opcode.createText:
        return { op: "createText", node: this.varint(), text: this.varint() };
      case Opcode.setText:
        return { op: "setText", node: this.varint(), text: this.varint() };
      case Opcode.setProp:
        return { op: "setProp", node: this.varint(), key: this.varint(), value: this.value() };
      case Opcode.setStyle:
        return { op: "setStyle", node: this.varint(), key: this.varint(), value: this.value() };
      case Opcode.setClass:
        return { op: "setClass", node: this.varint(), classes: this.varint() };
      case Opcode.insert:
        return { op: "insert", parent: this.varint(), child: this.varint(), before: this.varint() };
      case Opcode.remove:
        return { op: "remove", node: this.varint() };
      case Opcode.listen:
        return { op: "listen", node: this.varint(), event: this.varint(), handler: this.varint() };
      case Opcode.unlisten:
        return { op: "unlisten", node: this.varint(), event: this.varint() };
      case Opcode.call: {
        const node = this.varint();
        const method = this.varint();
        const count = this.varint();
        const args: Value[] = [];
        for (let index = 0; index < count; index++) {
          args.push(this.value());
        }
        return { op: "call", node, method, args };
      }
      case Opcode.setInputValue:
        return { op: "setInputValue", node: this.varint(), value: this.varint(), seq: this.varint() };
      case Opcode.animate:
        return { op: "animate", scope: this.varint(), duration: this.value(), bounce: this.value() };
      case Opcode.leave:
        return { op: "leave", node: this.varint() };
      case Opcode.refuseDrops: {
        const count = this.varint();
        const refusals: { node: number; reason: number }[] = [];
        for (let index = 0; index < count; index++) {
          refusals.push({ node: this.varint(), reason: this.varint() });
        }
        return { op: "refuseDrops", refusals };
      }
      default:
        throw new ProtocolError("unknownOp", start, `unknown op ${hexByte(code)}`);
    }
  }

  value(): Value {
    const start = this.offset;
    const tag = this.byte();
    switch (tag) {
      case 0:
        return { type: "null" };
      case 1:
        return { type: "bool", value: false };
      case 2:
        return { type: "bool", value: true };
      case 3:
        return { type: "int", value: this.signedVarint() };
      case 4:
        return this.float64();
      case 5:
        return { type: "string", sid: this.varint() };
      case 6: {
        const length = this.varint();
        if (length > this.end - this.offset) {
          throw new ProtocolError("truncated", this.end);
        }
        const bytes = this.bytes.slice(this.offset, this.offset + length);
        this.offset += length;
        return { type: "bytes", bytes };
      }
      default:
        throw new ProtocolError("unknownValueTag", start, `unknown value tag ${tag}`);
    }
  }

  byte(): number {
    if (this.offset >= this.end) {
      throw new ProtocolError("truncated", this.end);
    }
    return this.view.getUint8(this.offset++);
  }

  /** Reads a shortest-form unsigned varint no larger than `2^53 - 1`. */
  varint(): number {
    const start = this.offset;
    let value = 0;
    let scale = 1;
    let count = 0;
    for (;;) {
      // Eight groups of seven bits hold every allowed value; a ninth byte never fits.
      if (count === 8) {
        throw new ProtocolError("varintOverflow", start);
      }
      const byte = this.byte();
      count++;
      // Values past 2^53 lose precision here, but they still compare above the limit.
      value += (byte & 0x7f) * scale;
      scale *= 128;
      if ((byte & 0x80) === 0) {
        if (count > 1 && byte === 0) {
          throw new ProtocolError("overlongVarint", start);
        }
        break;
      }
    }
    if (value > MAX_UNSIGNED) {
      throw new ProtocolError("varintOverflow", start);
    }
    return value;
  }

  /**
   * Reads a zigzag varint within `±(2^53 - 1)`.
   *
   * The zigzag form needs up to 54 bits, more than a `Number` holds exactly, so this
   * accumulates `raw >> 1` and the sign bit separately; each fits exactly.
   */
  signedVarint(): number {
    const start = this.offset;
    let half = 0;
    let negative = false;
    let scale = 1;
    let count = 0;
    for (;;) {
      if (count === 8) {
        throw new ProtocolError("varintOverflow", start);
      }
      const byte = this.byte();
      const group = byte & 0x7f;
      if (count === 0) {
        negative = (group & 1) === 1;
        half = group >>> 1;
        scale = 64;
      } else {
        half += group * scale;
        scale *= 128;
      }
      count++;
      if ((byte & 0x80) === 0) {
        if (count > 1 && byte === 0) {
          throw new ProtocolError("overlongVarint", start);
        }
        break;
      }
    }
    // The raw form may be at most 2^54 - 2: half 2^53 - 1 with the sign bit clear.
    if (half > MAX_UNSIGNED || (half === MAX_UNSIGNED && negative)) {
      throw new ProtocolError("varintOverflow", start);
    }
    return negative ? -half - 1 : half;
  }

  float64(): Value {
    if (this.end - this.offset < 8) {
      throw new ProtocolError("truncated", this.end);
    }
    const low = this.view.getUint32(this.offset, true);
    const high = this.view.getUint32(this.offset + 4, true);
    const value = this.view.getFloat64(this.offset, true);
    this.offset += 8;
    return { type: "float", value, bits: hex32(high) + hex32(low) };
  }

  string(): string {
    const length = this.varint();
    if (length > this.end - this.offset) {
      throw new ProtocolError("truncated", this.end);
    }
    const start = this.offset;
    let slice = this.bytes.subarray(start, start + length);
    // TextDecoder refuses views of shared memory, which Wasm with threads may hand us.
    if (typeof SharedArrayBuffer !== "undefined" && slice.buffer instanceof SharedArrayBuffer) {
      slice = slice.slice();
    }
    let value: string;
    try {
      value = utf8.decode(slice);
    } catch {
      throw new ProtocolError("invalidUTF8", start);
    }
    this.offset += length;
    return value;
  }
}

function hexByte(byte: number): string {
  return "0x" + byte.toString(16).toUpperCase().padStart(2, "0");
}

function hex32(word: number): string {
  return word.toString(16).padStart(8, "0");
}
