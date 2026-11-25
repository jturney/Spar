import assert from "node:assert/strict";
import { test } from "node:test";

import { startSpar } from "../src/host.ts";
import { FrameBuilder } from "./encode.ts";
import { serialize, setup } from "./fake-dom.ts";

interface Host {
  connect(onMessage: (message: string) => void): void;
  receive(pointer: number, length: number): void;
}

function host(): Host {
  const found = (globalThis as { __sparHost?: Host }).__sparHost;
  assert.ok(found, "startSpar puts the host on globalThis");
  return found;
}

/** A stand-in for an app's Wasm module: it connects during loading, as Swift's main does. */
function fakeApp(onMessage: (message: string, memory: WebAssembly.Memory) => void) {
  const memory = new WebAssembly.Memory({ initial: 1 });
  const instance = { exports: { memory } } as unknown as WebAssembly.Instance;
  return {
    memory,
    load: async () => {
      host().connect((message) => onMessage(message, memory));
      return { instance };
    },
  };
}

test("the app mounts once the renderer says hello, reading frames in place from memory", async () => {
  const context = setup();
  const messages: string[] = [];
  const app = fakeApp((message, memory) => {
    messages.push(message);
    if (JSON.parse(message).t !== "hello") {
      return;
    }
    // Write a frame at an offset in "Wasm memory" and hand over only its address.
    const frame = new FrameBuilder().create(2, "p").text(3, "hi").insert(2, 3).insert(1, 2).frame();
    new Uint8Array(memory.buffer).set(frame, 1024);
    host().receive(1024, frame.length);
  });
  await startSpar({ root: context.root as unknown as Element, load: app.load });
  assert.deepEqual(messages.map((message) => JSON.parse(message).t), ["hello"]);
  assert.equal(serialize(context.root), '<main class="spar-root"><p>"hi"</></>');
});

test("a module that never connects is reported", async () => {
  const context = setup();
  const memory = new WebAssembly.Memory({ initial: 1 });
  const instance = { exports: { memory } } as unknown as WebAssembly.Instance;
  await assert.rejects(
    startSpar({ root: context.root as unknown as Element, load: async () => ({ instance }) }),
    /didn't connect/,
  );
});

test("a module without exported memory is reported", async () => {
  const context = setup();
  const instance = { exports: {} } as unknown as WebAssembly.Instance;
  await assert.rejects(
    startSpar({
      root: context.root as unknown as Element,
      load: async () => {
        host().connect(() => {});
        return { instance };
      },
    }),
    /exports no memory/,
  );
});
