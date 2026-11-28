import assert from "node:assert/strict";
import { describe, mock, test } from "node:test";

import { ServerExtensionSource, type ServerSocket, startServer } from "../src/server.ts";
import { FrameBuilder } from "./encode.ts";
import { serialize, setup } from "./fake-dom.ts";

/** A socket the test drives as the server would. */
class FakeSocket implements ServerSocket {
  binaryType: BinaryType = "blob";
  onopen: ((event: Event) => void) | null = null;
  onmessage: ((event: MessageEvent) => void) | null = null;
  onclose: ((event: CloseEvent) => void) | null = null;
  readonly sent: string[] = [];
  closedWith: number | undefined;
  readonly url: string;

  constructor(url: string) {
    this.url = url;
  }

  send(data: string): void {
    this.sent.push(data);
  }

  close(code?: number): void {
    this.closedWith = code;
  }

  open(): void {
    this.onopen?.({} as Event);
  }

  frame(frame: Uint8Array): void {
    this.onmessage?.({ data: frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength) } as MessageEvent);
  }

  control(message: object): void {
    this.onmessage?.({ data: JSON.stringify(message) } as MessageEvent);
  }

  /** The connection drops, as when the network does. */
  drop(): void {
    this.onclose?.({} as CloseEvent);
  }
}

const token = "0123456789abcdef0123456789abcdef";
/** A frame that adds a paragraph at the end of the root; frames for one page share a builder, as they share a string table. */
const paragraph = (builder: FrameBuilder, id: number, text: string, before = 0) =>
  builder.create(id, "p").text(id + 1, text).insert(id, id + 1).insert(1, id, before).frame();

async function start(options: { restart?: () => void } = {}) {
  const context = setup();
  const sockets: FakeSocket[] = [];
  const status = { hidden: false } as HTMLElement;
  const connection = await startServer({
    root: context.root as unknown as Element,
    url: "ws://spar.test/session",
    plugins: {},
    connect: (url) => {
      const socket = new FakeSocket(url);
      sockets.push(socket);
      return socket;
    },
    retryDelays: [10],
    statusDelay: 100,
    status,
    ...options,
  });
  return { context, sockets, status, connection, latest: () => sockets.at(-1) as FakeSocket };
}

const kinds = (socket: FakeSocket) => socket.sent.map((message) => JSON.parse(message).t as string);

describe("server transport", () => {
  test("a new session says hello once the socket opens, and applies each binary message as a frame", async () => {
    const { context, latest } = await start();
    const socket = latest();
    assert.equal(socket.url, "ws://spar.test/session");
    assert.equal(socket.binaryType, "arraybuffer");
    assert.deepEqual(socket.sent, [], "nothing is sent before the socket opens");
    socket.open();
    assert.deepEqual(kinds(socket), ["hello"]);
    socket.control({ session: token });
    socket.frame(paragraph(new FrameBuilder(), 2, "hi"));
    assert.equal(serialize(context.root), '<main class="spar-root"><p>"hi"</></>');
  });

  test("after a drop, it reconnects with its token and frame count, sends what the server missed, and applies the replay", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { context, sockets, status, latest } = await start();
    const frames = new FrameBuilder();
    const first = latest();
    first.open();
    first.control({ session: token });
    first.frame(paragraph(frames, 2, "one"));
    first.drop();
    assert.equal(sockets.length, 1, "it waits before reconnecting");

    t.mock.timers.tick(10);
    const second = latest();
    assert.equal(second.url, `ws://spar.test/session?session=${token}&received=1`);
    second.open();
    assert.deepEqual(second.sent, [], "nothing goes out until the server says what it has");
    // The server got the hello, so nothing is sent again; then the frames the page missed.
    second.control({ resume: { received: 1 } });
    assert.deepEqual(second.sent, []);
    second.frame(paragraph(frames, 4, "two"));
    assert.equal(serialize(context.root), '<main class="spar-root"><p>"one"</><p>"two"</></>');
    t.mock.timers.tick(200);
    assert.equal(status.hidden, true, "a reconnect within the delay says nothing");
  });

  test("messages the server missed go out again after the resume", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { latest } = await start();
    const first = latest();
    first.open();
    first.control({ session: token });
    first.drop();

    t.mock.timers.tick(10);
    const second = latest();
    second.open();
    // The server never got the hello.
    second.control({ resume: { received: 0 } });
    assert.deepEqual(kinds(second), ["hello"]);
  });

  test("a long drop says it's reconnecting, until the session resumes", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { status, latest } = await start();
    const first = latest();
    first.open();
    first.control({ session: token });
    first.drop();
    // Attempts fail for a while.
    for (let attempt = 0; attempt < 12; attempt += 1) {
      t.mock.timers.tick(10);
      latest().drop();
    }
    assert.equal(status.hidden, false);
    t.mock.timers.tick(10);
    const back = latest();
    back.open();
    back.control({ resume: { received: 1 } });
    assert.equal(status.hidden, true);
  });

  test("a session that's gone starts a new one", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const restart = mock.fn();
    const { latest } = await start({ restart });
    const first = latest();
    first.open();
    first.control({ session: token });
    first.drop();
    t.mock.timers.tick(10);
    const second = latest();
    second.open();
    second.control({ expired: true });
    assert.equal(restart.mock.callCount(), 1);
    t.mock.timers.tick(1000);
    assert.equal(second.closedWith, 1000, "the page stops reconnecting");
  });

  test("a server that claims messages the page never sent starts a new session", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const restart = mock.fn();
    const { latest } = await start({ restart });
    const first = latest();
    first.open();
    first.control({ session: token });
    first.drop();
    t.mock.timers.tick(10);
    latest().open();
    latest().control({ resume: { received: 5 } });
    assert.equal(restart.mock.callCount(), 1);
  });

  test("a page the server turns away stops, and says why", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const restart = mock.fn();
    const { sockets, status, latest } = await start({ restart });
    latest().open();
    latest().control({ refused: "You've been signed out." });
    latest().drop();
    t.mock.timers.tick(10_000);
    assert.equal(sockets.length, 1, "it doesn't reconnect");
    assert.equal(restart.mock.callCount(), 0, "it doesn't start over");
    assert.equal(status.hidden, false);
    assert.equal(status.textContent, "You've been signed out.");
  });

  test("closing the connection ends it for good", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { sockets, connection, latest } = await start();
    latest().open();
    connection.close();
    assert.equal(latest().closedWith, 1000);
    latest().drop();
    t.mock.timers.tick(1000);
    assert.equal(sockets.length, 1);
  });
});

describe("extensions on a server", () => {
  const info = JSON.stringify({ id: "stamps", protocol: [2, 2], elements: ["card"] });

  test("loading asks the server once, and gives every caller what it said", async () => {
    const sent: string[] = [];
    const source = new ServerExtensionSource((message) => sent.push(message));
    const first = source.load("stamps");
    const second = source.load("stamps");
    assert.deepEqual(sent, ['{"load":"stamps"}']);
    source.loaded("stamps", info);
    const [one, two] = await Promise.all([first, second]);
    assert.equal(one, two);
    assert.deepEqual(one.info.elements, ["card"]);
  });

  test("a load the server refuses fails with its reason", async () => {
    const source = new ServerExtensionSource(() => {});
    const load = source.load("stamps");
    source.loadFailed("stamps", 'extension "stamps" isn\'t signed by this app\'s publisher');
    await assert.rejects(load, /isn't signed by this app's publisher/);
  });

  test("a helper that says it's something else is refused", async () => {
    const source = new ServerExtensionSource(() => {});
    const load = source.load("stamps");
    source.loaded("stamps", JSON.stringify({ id: "other", protocol: [2, 2], elements: ["card"] }));
    await assert.rejects(load);
  });

  test("an instance's messages go out addressed to it, and its ending crashes its extension", async () => {
    const sent: string[] = [];
    const source = new ServerExtensionSource((message) => sent.push(message));
    const load = source.load("stamps");
    source.loaded("stamps", info);
    const extension = await load;
    const context = setup();
    const crashes: string[] = [];
    extension.onCrash = (reason) => crashes.push(reason);
    extension.open("s1", "stamps/card", context.root as unknown as Element, () => {}, () => {});
    assert.equal(sent.length, 2);
    const addressed = JSON.parse(sent[1] ?? "{}") as { instance: string; message: string };
    assert.equal(addressed.instance, "s1");
    assert.equal(JSON.parse(addressed.message).t, "hello");
    // A frame for it renders; one for a session it doesn't know is dropped.
    source.frame("s1", paragraph(new FrameBuilder(), 2, "stamp"));
    source.frame("s9", paragraph(new FrameBuilder(), 2, "stray"));
    assert.match(serialize(context.root), /"stamp"/);
    source.ended("s1", 'extension "stamps" was killed by signal 9');
    assert.deepEqual(crashes, ['extension "stamps" was killed by signal 9']);
  });

  test("the page routes marked frames and its session's text to the extensions, and counts them for a reconnect", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { latest } = await start();
    const first = latest();
    first.open();
    first.control({ session: token });
    first.frame(paragraph(new FrameBuilder(), 2, "app"));
    // Text from the session counts; the supervisor's own doesn't.
    first.control({ loadFailed: { id: "stamps", reason: "no" } });
    const marked = new Uint8Array([0, ...new TextEncoder().encode("s1"), 0, ...paragraph(new FrameBuilder(), 2, "x")]);
    first.frame(marked);
    first.drop();
    t.mock.timers.tick(10);
    assert.equal(latest().url, `ws://spar.test/session?session=${token}&received=3`);
  });
});
