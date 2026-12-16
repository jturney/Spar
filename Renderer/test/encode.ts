/**
 * A test-only encoder, so tests can build frames from ops. `encode.test.ts` checks it against
 * every shared fixture, so it matches the Swift encoder byte for byte.
 */
import { FrameHeader, Opcode, type Op, type Value } from "../src/protocol.ts";

export function encodeFrame(ops: readonly Op[]): Uint8Array {
  const payload: number[] = [];
  const varint = (value: number) => {
    let remaining = value;
    while (remaining >= 0x80) {
      payload.push((remaining % 128) | 0x80);
      remaining = Math.floor(remaining / 128);
    }
    payload.push(remaining);
  };
  const signed = (value: number) => {
    // zigzag: 2n for n >= 0, -2n - 1 for n < 0, written as the low bit plus raw >> 1.
    const negative = value < 0;
    const half = negative ? -value - 1 : value;
    const low = (half % 64) * 2 + (negative ? 1 : 0);
    const rest = Math.floor(half / 64);
    if (rest === 0) {
      payload.push(low);
    } else {
      payload.push(low | 0x80);
      varint(rest);
    }
  };
  const value = (value: Value) => {
    switch (value.type) {
      case "null":
        payload.push(0);
        return;
      case "bool":
        payload.push(value.value ? 2 : 1);
        return;
      case "int":
        payload.push(3);
        signed(value.value);
        return;
      case "float": {
        payload.push(4);
        const bits = BigInt("0x" + value.bits);
        for (let index = 0n; index < 8n; index++) {
          payload.push(Number((bits >> (8n * index)) & 0xffn));
        }
        return;
      }
      case "string":
        payload.push(5);
        varint(value.sid);
        return;
      case "bytes":
        payload.push(6);
        varint(value.bytes.length);
        payload.push(...value.bytes);
        return;
    }
  };
  for (const op of ops) {
    payload.push(Opcode[op.op]);
    switch (op.op) {
      case "defineString": {
        varint(op.sid);
        const bytes = new TextEncoder().encode(op.value);
        varint(bytes.length);
        payload.push(...bytes);
        break;
      }
      case "create": varint(op.node); varint(op.kind); break;
      case "createText": varint(op.node); varint(op.text); break;
      case "setText": varint(op.node); varint(op.text); break;
      case "setProp": varint(op.node); varint(op.key); value(op.value); break;
      case "setStyle": varint(op.node); varint(op.key); value(op.value); break;
      case "setClass": varint(op.node); varint(op.classes); break;
      case "insert": varint(op.parent); varint(op.child); varint(op.before); break;
      case "remove": varint(op.node); break;
      case "listen": varint(op.node); varint(op.event); varint(op.handler); break;
      case "unlisten": varint(op.node); varint(op.event); break;
      case "call": varint(op.node); varint(op.method); varint(op.args.length); op.args.forEach(value); break;
      case "setInputValue": varint(op.node); varint(op.value); varint(op.seq); break;
      case "animate": varint(op.scope); value(op.duration); value(op.bounce); break;
      case "leave": varint(op.node); break;
      case "refuseDrops": varint(op.refusals.length); op.refusals.forEach((refusal) => { varint(refusal.node); varint(refusal.reason); }); break;
    }
  }
  const header = [0x55, 0x49, FrameHeader.protocolVersion, 0x01, ...[0, 8, 16, 24].map((shift) => (payload.length >>> shift) & 0xff)];
  return new Uint8Array([...header, ...payload]);
}

/** Builds a frame from plain strings, managing sids across frames like the Swift builder. */
export class FrameBuilder {
  private readonly sids = new Map<string, number>();
  private ops: Op[] = [];

  sid(text: string): number {
    let sid = this.sids.get(text);
    if (sid === undefined) {
      sid = this.sids.size + 1;
      this.sids.set(text, sid);
      this.ops.push({ op: "defineString", sid, value: text });
    }
    return sid;
  }

  str(text: string): Value {
    return { type: "string", sid: this.sid(text) };
  }

  push(op: Op): this {
    this.ops.push(op);
    return this;
  }

  create(node: number, kind: string): this {
    return this.push({ op: "create", node, kind: this.sid(kind) });
  }

  text(node: number, text: string): this {
    return this.push({ op: "createText", node, text: this.sid(text) });
  }

  insert(parent: number, child: number, before = 0): this {
    return this.push({ op: "insert", parent, child, before });
  }

  prop(node: number, key: string, value: Value): this {
    return this.push({ op: "setProp", node, key: this.sid(key), value });
  }

  listen(node: number, event: string, handler: number): this {
    return this.push({ op: "listen", node, event: this.sid(event), handler });
  }

  /** Returns the frame and starts the next one; sids carry over. */
  frame(): Uint8Array {
    const bytes = encodeFrame(this.ops);
    this.ops = [];
    return bytes;
  }
}
