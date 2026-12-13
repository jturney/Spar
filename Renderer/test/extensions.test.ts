import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { describe, test } from "node:test";

import { DesktopExtensionSource } from "../src/desktop.ts";
import { ExtensionLoader, type ExtensionInfo, LoadedExtension, Switchboard } from "../src/extensions.ts";
import { Renderer } from "../src/renderer.ts";
import { FrameBuilder } from "./encode.ts";
import { type FakeElement, serialize, setup } from "./fake-dom.ts";

/** Lets every queued microtask and settled promise run. */
async function settle(): Promise<void> {
  for (let round = 0; round < 10; round += 1) {
    await new Promise((resolve) => setTimeout(resolve, 0));
  }
}

/** A stand-in for a running extension module: it records what it's sent, and sends frames. */
class FakeModule {
  readonly messages: { instance: string; message: { t: string; [key: string]: unknown } }[] = [];
  readonly memory = new WebAssembly.Memory({ initial: 1 });
  readonly extension: LoadedExtension;
  crashing = false;

  constructor(info: ExtensionInfo = { id: "stamps", protocol: [2, 2], elements: ["card"] }) {
    this.extension = new LoadedExtension(info, (instance, message) => {
      if (this.crashing) {
        throw new Error("unreachable executed");
      }
      this.messages.push({ instance, message: JSON.parse(message) });
    });
    this.extension.attach(this.memory);
  }

  /** Hands the page a frame for an instance, as Swift does: bytes in its memory. */
  send(instance: string, frame: Uint8Array): void {
    new Uint8Array(this.memory.buffer).set(frame, 64);
    this.extension.receive(instance, 64, frame.length);
  }

  kinds(instance: string): string[] {
    return this.messages.filter((each) => each.instance === instance).map((each) => each.message.t);
  }
}

/** An app's renderer with a switchboard whose extensions come from `load`. */
function withSwitchboard(load?: (id: string) => Promise<LoadedExtension>) {
  const context = setup();
  const loads: string[] = [];
  const switchboard = new Switchboard(
    load === undefined
      ? undefined
      : {
        load: (id) => {
          loads.push(id);
          return load(id);
        },
      },
  );
  const app = new Renderer({ root: context.root as unknown as Element, send: context.send, slots: switchboard });
  const builder = new FrameBuilder();
  /** Adds a slot, listening for its status and events with handlers `10 * node` and `+1`. */
  const addSlot = (node: number, name: string, input: string | null) => {
    builder.create(node, "div").prop(node, "data-spar-extension", builder.str(name));
    if (input !== null) {
      builder.prop(node, "data-spar-input", builder.str(input));
    }
    builder.listen(node, "spar-extension-status", node * 10).listen(node, "spar-extension-event", node * 10 + 1).insert(1, node);
    assert.deepEqual(app.receive(builder.frame()), []);
    return context.root.childNodes.at(-1) as FakeElement;
  };
  const events = (handler: number) =>
    (context.messages as { t: string; h: number; value?: string }[])
      .filter((message) => message.t === "event" && message.h === handler)
      .map((message) => message.value);
  return { ...context, app, builder, addSlot, events, loads };
}

describe("extension slots", () => {
  test("a slot loads its extension, opens an instance with its input, and is ready after its first frame", async () => {
    const module = new FakeModule();
    const { addSlot, events } = withSwitchboard(async () => module.extension);
    const slot = addSlot(2, "stamps/card", '{"city":"Kyoto"}');
    await settle();
    assert.deepEqual(events(20), ["loading"]);
    assert.deepEqual(module.messages, [
      { instance: "x1", message: { t: "hello", protocol: [2, 6], plugins: [], platform: "apple", instance: "x1", element: "stamps/card", timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone } },
      { instance: "x1", message: { t: "input", value: '{"city":"Kyoto"}' } },
    ]);
    const frame = new FrameBuilder().create(2, "p").text(3, "Passport: Kyoto").insert(2, 3).insert(1, 2).frame();
    module.send("x1", frame);
    await settle();
    assert.deepEqual(events(20), ["loading", "ready"]);
    assert.equal(slot.childNodes.length, 1);
    assert.equal(serialize(slot.childNodes[0] as FakeElement), '<div class="spar-extension-root spar-root"><p>"Passport: Kyoto"</></>');
  });

  test("an extension loads once for all its slots, and each slot is its own instance", async () => {
    const module = new FakeModule();
    const { addSlot, loads } = withSwitchboard(async () => module.extension);
    addSlot(2, "stamps/card", '{"city":"Kyoto"}');
    addSlot(3, "stamps/card", '{"city":"Quito"}');
    await settle();
    // The switchboard asks for the extension per slot; the loader loads it once (below).
    assert.deepEqual(loads, ["stamps", "stamps"]);
    assert.deepEqual(module.kinds("x1"), ["hello", "input"]);
    assert.deepEqual(module.kinds("x2"), ["hello", "input"]);
  });

  test("a new input goes to the instance; removing the slot ends it", async () => {
    const module = new FakeModule();
    const { addSlot, app, builder } = withSwitchboard(async () => module.extension);
    const slot = addSlot(2, "stamps/card", '{"city":"Kyoto"}');
    await settle();
    app.receive(builder.prop(2, "data-spar-input", builder.str('{"city":"Lisbon"}')).frame());
    await settle();
    assert.deepEqual(module.messages.at(-1), { instance: "x1", message: { t: "input", value: '{"city":"Lisbon"}' } });
    app.receive(builder.push({ op: "remove", node: 2 }).frame());
    await settle();
    assert.deepEqual(module.kinds("x1"), ["hello", "input", "input", "end"]);
    assert.equal(slot.childNodes.length, 0);
  });

  test("removing a slot's ancestor ends its instance too", async () => {
    const module = new FakeModule();
    const { app, builder } = withSwitchboard(async () => module.extension);
    app.receive(
      builder.create(2, "section").create(3, "div").prop(3, "data-spar-extension", builder.str("stamps/card"))
        .prop(3, "data-spar-input", builder.str("{}")).insert(2, 3).insert(1, 2).frame(),
    );
    await settle();
    app.receive(builder.push({ op: "remove", node: 2 }).frame());
    await settle();
    assert.deepEqual(module.kinds("x1"), ["hello", "input", "end"]);
  });

  test("an instance's events reach the app as spar-extension-event, with their JSON", async () => {
    const module = new FakeModule();
    const { addSlot, events } = withSwitchboard(async () => module.extension);
    addSlot(2, "stamps/card", "{}");
    await settle();
    const emit = new FrameBuilder();
    module.send("x1", emit.push({ op: "call", node: 1, method: emit.sid("emitEvent"), args: [emit.str('{"stamped":{"city":"Kyoto"}}')] }).frame());
    await settle();
    assert.deepEqual(events(21), ['{"stamped":{"city":"Kyoto"}}']);
  });

  test("a slot that is removed before its extension loads never opens an instance", async () => {
    const module = new FakeModule();
    let resolve: (extension: LoadedExtension) => void = () => {};
    const { addSlot, app, builder } = withSwitchboard(() => new Promise((done) => (resolve = done)));
    addSlot(2, "stamps/card", "{}");
    await settle();
    app.receive(builder.push({ op: "remove", node: 2 }).frame());
    await settle();
    resolve(module.extension);
    await settle();
    assert.deepEqual(module.messages, []);
  });

  test("failures name the reason: a bad name, no such element, a load error, no extensions at all", async () => {
    const module = new FakeModule();
    const { addSlot, events } = withSwitchboard(async (id) => {
      if (id === "broken") {
        throw new Error(`extension "broken" isn't in the extension index`);
      }
      return module.extension;
    });
    addSlot(2, "Stamps", "{}");
    addSlot(3, "stamps/map", "{}");
    addSlot(4, "broken/card", "{}");
    await settle();
    assert.deepEqual(events(20), ["loading", `failed: "Stamps" isn't an extension element: it must be <extension id>/<element>`]);
    assert.deepEqual(events(30), ["loading", `failed: extension "stamps" has no element "map"`]);
    assert.deepEqual(events(40), ["loading", `failed: extension "broken" isn't in the extension index`]);
    assert.deepEqual(module.messages, []);

    const none = withSwitchboard();
    none.addSlot(2, "stamps/card", "{}");
    await settle();
    assert.deepEqual(none.events(20), ["loading", `failed: this page loads no extensions, so it can't show "stamps/card"`]);
  });

  test("a crash fails every slot of that extension, and the app keeps working", async () => {
    const module = new FakeModule();
    const { addSlot, events, app, builder, messages } = withSwitchboard(async () => module.extension);
    addSlot(2, "stamps/card", "{}");
    addSlot(3, "stamps/card", "{}");
    await settle();
    module.send("x1", new FrameBuilder().create(2, "p").insert(1, 2).frame());
    await settle();
    module.crashing = true;
    app.receive(builder.prop(2, "data-spar-input", builder.str('{"city":"Quito"}')).frame());
    await settle();
    const reason = 'failed: extension "stamps" crashed: unreachable executed';
    assert.deepEqual(events(20), ["loading", "ready", reason]);
    assert.deepEqual(events(30), ["loading", reason]);
    // A new slot for it fails at once; the app's own frames still apply.
    addSlot(4, "stamps/card", "{}");
    await settle();
    assert.deepEqual(events(40), ["loading", reason]);
    assert.deepEqual(app.receive(builder.create(5, "p").insert(1, 5).frame()), []);
    assert.equal(messages.filter((message) => (message as { t: string }).t === "error").length, 0);
  });
});

describe("the extension loader", () => {
  const info = (id: string, protocol: [number, number] = [2, 2]) => JSON.stringify({ id, protocol, elements: ["card"] });
  const bytes = new Uint8Array([0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00]);
  const hash = createHash("sha256").update(bytes).digest("hex");

  /** A loader over a fake server, whose modules start as `starts` says. */
  function withLoader(options: { index?: unknown; module?: Uint8Array; starts?: (bridge: { connectExtension(info: string, onMessage: unknown): void }) => void }) {
    const { document } = setup();
    const fetched: string[] = [];
    const original = globalThis.fetch;
    globalThis.fetch = (async (input: URL | string) => {
      const url = String(input);
      fetched.push(url);
      if (url.endsWith("/extensions.json")) {
        return new Response(JSON.stringify(options.index ?? { stamps: { module: "extensions/stamps/Stamps.wasm", sha256: hash } }));
      }
      if (url.endsWith("Stamps.wasm")) {
        return new Response((options.module ?? bytes) as BodyInit);
      }
      return new Response("", { status: 404 });
    }) as typeof fetch;
    const starts: number[] = [];
    const loader = new ExtensionLoader(
      {
        index: "extensions.json",
        instantiate: async () => {
          const bridge = (globalThis as { __sparHost?: { connectExtension(info: string, onMessage: unknown): void } }).__sparHost;
          assert.ok(bridge !== undefined);
          starts.push(starts.length + 1);
          (options.starts ?? ((each) => each.connectExtension(info("stamps"), () => {})))(bridge);
          return { instance: { exports: { memory: new WebAssembly.Memory({ initial: 1 }) } } as unknown as WebAssembly.Instance };
        },
      },
      document as unknown as Document,
    );
    return { loader, fetched, starts, restore: () => (globalThis.fetch = original) };
  }

  test("loads a module from the index once, checking its hash, id and protocol", async () => {
    const { loader, fetched, starts, restore } = withLoader({});
    try {
      const [first, second] = await Promise.all([loader.load("stamps"), loader.load("stamps")]);
      assert.equal(first, second);
      assert.deepEqual(first.info, { id: "stamps", protocol: [2, 2], elements: ["card"] });
      assert.deepEqual(fetched, ["https://spar.test/app/extensions.json", "https://spar.test/app/extensions/stamps/Stamps.wasm"]);
      assert.deepEqual(starts, [1]);
      assert.equal((globalThis as { __sparHost?: unknown }).__sparHost, undefined, "the host object is put back");
    } finally {
      restore();
    }
  });

  const refusals: [string, Parameters<typeof withLoader>[0], RegExp][] = [
    ["an extension the index doesn't list", { index: {} }, /^extension "stamps" isn't in the extension index$/],
    ["a module on another origin", { index: { stamps: { module: "https://elsewhere.test/Stamps.wasm", sha256: hash } } }, /^extension "stamps"'s module isn't on the page's origin$/],
    ["a module whose hash doesn't match", { module: new Uint8Array([...bytes, 0]) }, /^extension "stamps"'s module doesn't match its SHA-256 in the extension index$/],
    ["a module that isn't an extension", { starts: () => {} }, /^extension "stamps"'s module isn't a Spar extension$/],
    ["a module that is another extension", { starts: (bridge) => bridge.connectExtension(info("maps"), () => {}) }, /^extension "stamps"'s module is extension "maps"$/],
    ["a module that speaks another protocol", { starts: (bridge) => bridge.connectExtension(info("stamps", [1, 1]), () => {}) }, /^extension "stamps" speaks protocol 1\.\.\.1, but this app speaks 2\.\.\.6$/],
  ];
  for (const [name, options, reason] of refusals) {
    test(`refuses ${name}, saying why`, async () => {
      const { loader, restore } = withLoader(options);
      try {
        await assert.rejects(loader.load("stamps"), { name: "ExtensionError", message: reason });
      } finally {
        restore();
      }
    });
  }
});

describe("desktop extensions", () => {
  /** A desktop source over a fake host, which answers each URL from `answers` in turn. */
  function withHost(answers: Record<string, (() => Response)[]>) {
    const posted: { session: string; message: { t: string } }[] = [];
    const fetched: string[] = [];
    const source = new DesktopExtensionSource({
      post: (session, message) => posted.push({ session, message: JSON.parse(message) }),
      fetch: async (url) => {
        fetched.push(url);
        const next = answers[url]?.shift();
        // An open fetch the host hasn't answered yet.
        return next?.() ?? new Promise<Response>(() => {});
      },
    });
    return { source, posted, fetched };
  }
  const info = JSON.stringify({ id: "stamps", protocol: [2, 2], elements: ["card"] });

  test("asks the host for the extension, then relays each instance over its own session", async () => {
    const frame = new FrameBuilder().create(2, "p").text(3, "Passport: Kyoto").insert(2, 3).insert(1, 2).frame();
    const { source, posted, fetched } = withHost({
      "app://spar/extensions/stamps.json": [() => new Response(info)],
      "app://spar/frames/x1": [() => new Response(frame as BodyInit), () => new Response(new Uint8Array() as BodyInit)],
    });
    const { addSlot, events } = withSwitchboard((id) => source.load(id));
    const slot = addSlot(2, "stamps/card", '{"city":"Kyoto"}');
    await settle();
    assert.deepEqual(posted.map((each) => [each.session, each.message.t]), [["x1", "hello"], ["x1", "input"]]);
    assert.deepEqual(fetched, ["app://spar/extensions/stamps.json", "app://spar/frames/x1", "app://spar/frames/x1"]);
    assert.equal(serialize(slot.childNodes[0] as FakeElement), '<div class="spar-extension-root spar-root"><p>"Passport: Kyoto"</></>');
    assert.deepEqual(events(20), ["loading", "ready"]);
  });

  test("a refusal fails the slot with the host's reason", async () => {
    const reason = `extension "stamps"'s helper isn't signed by this app's team`;
    const { source } = withHost({ "app://spar/extensions/stamps.json": [() => new Response(reason, { status: 403 })] });
    const { addSlot, events } = withSwitchboard((id) => source.load(id));
    addSlot(2, "stamps/card", "{}");
    await settle();
    assert.deepEqual(events(20), ["loading", `failed: ${reason}`]);
  });

  test("a helper that answers as another extension, or speaks another protocol, is refused", async () => {
    for (const [answer, reason] of [
      [JSON.stringify({ id: "maps", protocol: [2, 2], elements: [] }), `extension "stamps"'s helper is extension "maps"`],
      [JSON.stringify({ id: "stamps", protocol: [1, 1], elements: [] }), `extension "stamps" speaks protocol 1...1, but this app speaks 2...6`],
    ]) {
      const { source } = withHost({ "app://spar/extensions/stamps.json": [() => new Response(answer)] });
      await assert.rejects(source.load("stamps"), { message: reason });
    }
  });

  test("a stream that ends with a failure fails every slot of the extension", async () => {
    const reason = `extension "stamps" was killed by signal 9`;
    const { source } = withHost({
      "app://spar/extensions/stamps.json": [() => new Response(info)],
      "app://spar/frames/x1": [() => new Response(new FrameBuilder().create(2, "p").insert(1, 2).frame() as BodyInit), () => new Response(reason, { status: 500 })],
    });
    const { addSlot, events } = withSwitchboard((id) => source.load(id));
    addSlot(2, "stamps/card", "{}");
    addSlot(3, "stamps/card", "{}");
    await settle();
    assert.deepEqual(events(20), ["loading", "ready", `failed: ${reason}`]);
    assert.deepEqual(events(30), ["loading", `failed: ${reason}`]);
  });
});
