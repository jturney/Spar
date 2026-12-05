import assert from "node:assert/strict";
import { describe, mock, test } from "node:test";

import { type DesktopBridge, ServerExtensionSource, type ServerOptions, type ServerSocket, startServer } from "../src/server.ts";
import type { Value } from "../src/protocol.ts";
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

async function start(options: Partial<ServerOptions> = {}) {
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

  test("a message made before the socket opened goes out when it does, so the server's count and the page's agree", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const desktop: DesktopBridge = { version: 1, platform: "linux", menus: true, windows: true, post: () => {} };
    const { sockets, latest } = await start({ desktop });
    // The desktop app says its window is key before the connection is up.
    desktop.receive?.({ key: true });
    const first = latest();
    first.open();
    first.control({ session: token });
    assert.ok(first.sent.some((message) => message.includes('"key":true')), first.sent.join("|"));
    // The server counted every message that went out; the page counts the same ones.
    const counted = first.sent.length;
    first.drop();
    t.mock.timers.tick(10);
    const second = latest();
    second.open();
    second.control({ resume: { received: counted } });
    assert.deepEqual(second.sent, [], "nothing the server has is sent again");
    assert.equal(sockets.length, 2);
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

  describe("a refusal that names the sign-in page", () => {
    /** Runs `body` with a page location, as a browser's `location` is. */
    async function onPage(body: () => Promise<void>): Promise<void> {
      Object.defineProperty(globalThis, "location", {
        value: { pathname: "/a b", search: "?x=1&y=2" },
        configurable: true,
      });
      try {
        await body();
      } finally {
        Reflect.deleteProperty(globalThis, "location");
      }
    }

    test("the page goes there, with where it was as the return", async () => {
      await onPage(async () => {
        const navigate = mock.fn();
        const { status, latest } = await start({ navigate });
        latest().open();
        latest().control({ refused: "You're not signed in.", signIn: "/sign-in" });
        assert.equal(status.textContent, "You're not signed in.");
        assert.deepEqual(navigate.mock.calls.map((call) => call.arguments), [["/sign-in?return=%2Fa%20b%3Fx%3D1%26y%3D2"]]);
      });
    });

    test("a refusal without one stays put, and so does one that isn't a path on the server's own origin", async () => {
      await onPage(async () => {
        const navigate = mock.fn();
        for (const signIn of [
          undefined,
          "https://evil.example/sign-in",
          "//evil.example/sign-in",
          "/\\evil.example",
          "sign-in",
          "/sign in",
          "javascript:alert(1)",
          "",
        ]) {
          const { status, latest } = await start({ navigate });
          latest().open();
          latest().control(signIn === undefined ? { refused: "No." } : { refused: "No.", signIn });
          assert.equal(status.textContent, "No.", String(signIn));
        }
        assert.equal(navigate.mock.callCount(), 0);
      });
    });
  });

  describe("a session that sends the page to a path", () => {
    test("the page leaves, so the session ends at once, then loads the path in place of itself", async () => {
      const replace = mock.fn();
      const { sockets, latest } = await start({ replace });
      latest().open();
      latest().control({ navigate: "/sign-out?from=app" });
      assert.equal(latest().closedWith, 1000, "it leaves on purpose");
      assert.deepEqual(replace.mock.calls.map((call) => call.arguments), [["/sign-out?from=app"]]);
      latest().drop();
      assert.equal(sockets.length, 1, "it doesn't reconnect");
    });

    test("a desktop app is told the session has gone, so it closes the windows the session opened", async () => {
      const { desktop, posted } = (() => {
        const posted: string[] = [];
        const desktop: DesktopBridge = {
          version: 1,
          platform: "macOS",
          menus: true,
          windows: true,
          post: (message) => posted.push(message),
        };
        return { desktop, posted };
      })();
      const replace = mock.fn();
      const { latest } = await start({ desktop, replace });
      latest().open();
      latest().control({ navigate: "/out" });
      assert.ok(posted.includes(JSON.stringify({ ended: true })), posted.join("|"));
      assert.equal(replace.mock.callCount(), 1);
    });

    test("a path that isn't on the server's own origin is ignored", async () => {
      const replace = mock.fn();
      const { latest } = await start({ replace });
      latest().open();
      for (const path of ["https://evil.example/", "//evil.example", "/\\evil.example", "out", "", "/a b"]) {
        latest().control({ navigate: path });
      }
      assert.equal(replace.mock.callCount(), 0);
      assert.equal(latest().closedWith, undefined, "the connection stays");
    });
  });

  describe("a session that suspends the page", () => {
    /** The frames in the page the test's root sits in. */
    const frames = (context: ReturnType<typeof setup>) =>
      (context.root.parentNode?.childNodes ?? []).filter((node) => (node as { localName?: string }).localName === "iframe");

    /** A page with a session and a paragraph, suspended to `/lock`. */
    async function suspended(options: Partial<ServerOptions> = {}) {
      const started = await start(options);
      const socket = started.latest();
      socket.open();
      socket.control({ session: token });
      socket.frame(paragraph(new FrameBuilder(), 2, "secret"));
      socket.control({ suspend: "/lock" });
      return { ...started, socket };
    }

    test("its hello says it can suspend", async () => {
      const { latest } = await start();
      latest().open();
      assert.equal(JSON.parse(latest().sent[0] ?? "{}").suspend, true);
    });

    test("nothing of the app stays in the page, a frame shows the path, and the connection closes without ending the session", async () => {
      const { context, socket, sockets } = await suspended();
      assert.equal(serialize(context.root), '<main class="spar-root"></>', "no node of the app");
      const [frame] = frames(context);
      assert.equal((frame as unknown as { getAttribute(name: string): string }).getAttribute("src"), "/lock");
      assert.equal(socket.closedWith, 4000, "not 1000 or 1001, which end the session");
      socket.drop();
      assert.equal(sockets.length, 1, "it doesn't reconnect by itself");
    });

    test("a suspend that arrives before any frame hides the page, and the resume brings the first tree", async () => {
      const { context, sockets, latest } = await start();
      const socket = latest();
      socket.open();
      // The session started suspended: its token, then the suspend, and no frame between.
      socket.control({ session: token });
      socket.control({ suspend: "/lock" });
      assert.equal(serialize(context.root), '<main class="spar-root"></>');
      assert.equal(frames(context).length, 1);
      assert.equal(socket.closedWith, 4000);
      assert.equal(JSON.parse(socket.sent[0] ?? "{}").t, "hello", "the hello was sent before the suspend came");
      socket.drop();
      assert.equal(sockets.length, 1, "it doesn't reconnect by itself");
      const session = (globalThis as { sparSession?: { resume(): void } }).sparSession;
      assert.ok(session);
      session.resume();
      const back = sockets[1] as FakeSocket;
      assert.equal(back.url, `ws://spar.test/session?session=${token}&received=0&resume=1`);
      back.open();
      back.control({ resume: { received: 1 } });
      assert.equal(frames(context).length, 1, "the frame stays until the tree is there");
      back.frame(paragraph(new FrameBuilder(), 2, "first"));
      assert.equal(serialize(context.root), '<main class="spar-root"><p>"first"</></>');
      assert.equal(frames(context).length, 0);
    });

    test("a path that isn't on the server's own origin, and a second suspend, change nothing", async () => {
      const { context, socket } = await suspended();
      socket.control({ suspend: "/other" });
      assert.equal(frames(context).length, 1);
      const bad = await start();
      bad.latest().open();
      bad.latest().control({ session: token });
      for (const path of ["https://evil.example/", "//evil.example", "/\\evil.example", "lock", "", "/a b"]) {
        bad.latest().control({ suspend: path });
      }
      assert.equal(frames(bad.context).length, 0);
      assert.equal(bad.latest().closedWith, undefined);
    });

    test("resume() reconnects with the token, what was received and resume=1; the frame goes when the tree arrives", async () => {
      const { context, sockets } = await suspended();
      const session = (globalThis as { sparSession?: { resume(): void } }).sparSession;
      assert.ok(session);
      session.resume();
      assert.equal(sockets.length, 2);
      const back = sockets[1] as FakeSocket;
      assert.equal(back.url, `ws://spar.test/session?session=${token}&received=1&resume=1`);
      back.open();
      back.control({ resume: { received: 1 } });
      assert.equal(frames(context).length, 1, "the frame stays until the tree is there");
      // The page's strings start over, as the tree the session sends again does.
      back.frame(paragraph(new FrameBuilder(), 2, "secret"));
      assert.equal(serialize(context.root), '<main class="spar-root"><p>"secret"</></>');
      assert.equal(frames(context).length, 0);
      // The page is live again: a drop reconnects as for any session.
      back.drop();
    });

    test("a refused resume leaves the page suspended and tells the frame, and it can try again", async () => {
      const { context, sockets } = await suspended();
      const session = (globalThis as { sparSession?: { resume(): void } }).sparSession;
      session?.resume();
      const refused = sockets[1] as FakeSocket;
      refused.open();
      refused.control({ refused: "You're not signed in.", signIn: "/sign-in" });
      refused.drop();
      assert.equal(frames(context).length, 1);
      assert.equal(serialize(context.root), '<main class="spar-root"></>');
      session?.resume();
      assert.equal(sockets.length, 3, "another attempt");
      assert.match((sockets[2] as FakeSocket).url, /resume=1$/);
    });

    test("the old connection's close, arriving after resume() has begun, doesn't undo it", async () => {
      const { context, sockets, socket } = await suspended();
      (globalThis as { sparSession?: { resume(): void } }).sparSession?.resume();
      socket.drop();
      const back = sockets[1] as FakeSocket;
      back.open();
      back.control({ resume: { received: 1 } });
      back.frame(paragraph(new FrameBuilder(), 2, "secret"));
      assert.equal(serialize(context.root), '<main class="spar-root"><p>"secret"</></>');
      assert.equal(frames(context).length, 0);
      assert.equal(sockets.length, 2, "no other connection was made");
    });

    test("a reconnect that was already waiting when the page suspended doesn't make a connection of its own", async (t) => {
      t.mock.timers.enable({ apis: ["setTimeout"] });
      const started = await start();
      const first = started.latest();
      first.open();
      first.control({ session: token });
      first.frame(paragraph(new FrameBuilder(), 2, "secret"));
      // The connection drops, and the page waits to reconnect.
      first.drop();
      assert.equal(started.sockets.length, 1);
      // Before it does, the server's suspend reaches the page on a connection it held on to.
      started.connection["suspend"]("/lock");
      t.mock.timers.tick(1000);
      assert.equal(started.sockets.length, 1, "the page connects only when its lock page says so");
    });

    test("a refused resume followed at once by another resume makes one connection each", async () => {
      const { sockets } = await suspended();
      const session = (globalThis as { sparSession?: { resume(): void } }).sparSession;
      session?.resume();
      session?.resume();
      assert.equal(sockets.length, 2, "a resume under way isn't started again");
      (sockets[1] as FakeSocket).open();
      (sockets[1] as FakeSocket).control({ refused: "No." });
      session?.resume();
      assert.equal(sockets.length, 3);
    });

    test("a session that has ended makes the page start over", async () => {
      const restart = mock.fn();
      const { sockets } = await suspended({ restart });
      (globalThis as { sparSession?: { resume(): void } }).sparSession?.resume();
      (sockets[1] as FakeSocket).open();
      (sockets[1] as FakeSocket).control({ expired: true });
      assert.equal(restart.mock.callCount(), 1);
    });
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

describe("files on a server", () => {
  /** A desktop app's bridge that records what the page posts, and runs its file calls. */
  function bridge() {
    const posted: Record<string, unknown>[] = [];
    const desktop: DesktopBridge = {
      version: 1,
      platform: "macOS",
      menus: false,
      windows: false,
      files: true,
      post: (message) => posted.push(JSON.parse(message) as Record<string, unknown>),
    };
    const files = () => posted.filter((message) => "files" in message).map((message) => message["files"]);
    return { desktop, files, answer: (answer: object) => desktop.receive?.({ fileAnswer: answer }) };
  }

  /** A frame calling a file method on the root. */
  const call = (builder: FrameBuilder, method: string, args: Value[]) =>
    builder.push({ op: "call", node: 1, method: builder.sid(method), args }).frame();
  const int = (value: number): Value => ({ type: "int", value });

  test("a page in a desktop app hands it the app's file calls, with a chunk's bytes as base64", async () => {
    const { desktop, files } = bridge();
    const { latest } = await start({ desktop });
    const socket = latest();
    socket.open();
    socket.control({ session: token });
    const frames = new FrameBuilder();
    socket.frame(call(frames, "chooseFiles", [int(1), frames.str("csv"), { type: "bool", value: false }]));
    socket.frame(call(frames, "writeFile", [int(2), int(9), int(0), { type: "bytes", bytes: new Uint8Array([1, 2, 255]) }]));
    assert.deepEqual(files(), [
      { method: "chooseFiles", args: [1, "csv", false] },
      { method: "writeFile", args: [2, 9, 0, "AQL/"] },
    ]);
  });

  test("a read's answer goes to the server uncounted and isn't kept to send again", async (t) => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const { desktop, answer } = bridge();
    const { latest } = await start({ desktop });
    const first = latest();
    first.open();
    first.control({ session: token });
    const frames = new FrameBuilder();
    first.frame(call(frames, "readFile", [int(5), int(1), int(0), int(4)]));
    answer({ id: 5, bytes: "YWJj" });
    const reads = (socket: FakeSocket) => socket.sent.filter((message) => message.startsWith('{"fileRead":'));
    assert.deepEqual(reads(first), [JSON.stringify({ fileRead: JSON.stringify({ id: 5, bytes: "YWJj" }) })]);

    // Dropped: an answer while the page is away is lost, and the session asks again.
    first.drop();
    first.frame(call(frames, "readFile", [int(6), int(1), int(4), int(4)]));
    answer({ id: 6, bytes: "" });
    t.mock.timers.tick(10);
    const second = latest();
    second.open();
    // The server has both hellos, the desktop app's and the renderer's; the read answers were
    // never among the page's messages.
    second.control({ resume: { received: 2 } });
    assert.deepEqual(second.sent, []);
  });
});


describe("opening a URL on a server", () => {
  /** A desktop app's bridge that records what the page posts. */
  function bridge(openURL: boolean | "absent" = true) {
    const posted: Record<string, unknown>[] = [];
    const desktop: DesktopBridge = {
      version: 1,
      platform: "linux",
      menus: false,
      windows: false,
      ...(openURL === "absent" ? {} : { openURL }),
      post: (message) => posted.push(JSON.parse(message) as Record<string, unknown>),
    };
    const requests = () => posted.filter((message) => "openURL" in message).map((message) => message["openURL"]);
    return { desktop, requests };
  }

  /** A frame listening for the answers on the root, then asking to open `url`. */
  const ask = (builder: FrameBuilder, id: number, url: string) =>
    builder
      .listen(1, "sparopen", 7)
      .push({ op: "call", node: 1, method: builder.sid("openURL"), args: [{ type: "int", value: id }, builder.str(url)] })
      .frame();

  const events = (socket: FakeSocket) =>
    socket.sent.map((message) => JSON.parse(message) as { t: string; kind?: string; value?: string }).filter((message) => message.t === "event");

  test("a page in a desktop app hands the app the address, and tells the session what the app answers", async () => {
    const { desktop, requests } = bridge();
    const { latest } = await start({ desktop });
    const socket = latest();
    socket.open();
    socket.control({ session: token });
    socket.frame(ask(new FrameBuilder(), 4, "https://docs.example/help"));
    assert.deepEqual(requests(), [{ id: 4, url: "https://docs.example/help" }]);
    assert.deepEqual(events(socket), [], "the session waits for the app");
    desktop.receive?.({ urlAnswer: { id: 4, opened: true } });
    await new Promise<void>((resolve) => queueMicrotask(resolve));
    assert.deepEqual(
      events(socket).map((event) => [event.kind, event.value]),
      [["sparopen", JSON.stringify({ id: 4, opened: true })]],
    );
  });

  test("an answer that isn't an id and a boolean is ignored, and a file or custom scheme is refused without asking the app", async () => {
    const { desktop, requests } = bridge();
    const { latest } = await start({ desktop });
    const socket = latest();
    socket.open();
    socket.control({ session: token });
    const frames = new FrameBuilder();
    socket.frame(ask(frames, 1, "file:///etc/hosts"));
    socket.frame(ask(frames, 2, "slack://open"));
    desktop.receive?.({ urlAnswer: { id: "3", opened: true } });
    desktop.receive?.({ urlAnswer: { id: 3, opened: "yes" } });
    await new Promise<void>((resolve) => queueMicrotask(resolve));
    assert.deepEqual(requests(), []);
    assert.deepEqual(
      events(socket).map((event) => event.value),
      [JSON.stringify({ id: 1, opened: false }), JSON.stringify({ id: 2, opened: false })],
    );
  });
  test("a desktop app that doesn't announce openURL is never asked, and the page opens the tab itself", async () => {
    for (const flag of ["absent", false] as const) {
      const { desktop, requests } = bridge(flag);
      const opened: string[] = [];
      const { context, latest } = await start({ desktop });
      const window = context.document.defaultView as unknown as {
        navigator?: { userActivation: { isActive: boolean } };
        open?: (url: string) => void;
      };
      window.navigator = { userActivation: { isActive: true } };
      window.open = (url) => opened.push(url);
      const socket = latest();
      socket.open();
      socket.control({ session: token });
      socket.frame(ask(new FrameBuilder(), 4, "https://docs.example/help"));
      await new Promise<void>((resolve) => queueMicrotask(resolve));
      assert.deepEqual(requests(), [], `flag ${String(flag)}`);
      assert.deepEqual(opened, ["https://docs.example/help"]);
      assert.deepEqual(
        events(socket).map((event) => event.value),
        [JSON.stringify({ id: 4, opened: true })],
      );
    }
  });

  test("a request the app hasn't answered is answered not opened when the page closes, and a late answer is dropped", async () => {
    const { desktop, requests } = bridge();
    const { connection, latest } = await start({ desktop });
    const socket = latest();
    socket.open();
    socket.control({ session: token });
    socket.frame(ask(new FrameBuilder(), 4, "https://docs.example/help"));
    assert.equal(requests().length, 1);
    connection.close();
    await new Promise<void>((resolve) => queueMicrotask(resolve));
    assert.deepEqual(
      events(socket).map((event) => event.value),
      [JSON.stringify({ id: 4, opened: false })],
    );
    desktop.receive?.({ urlAnswer: { id: 4, opened: true } });
    await new Promise<void>((resolve) => queueMicrotask(resolve));
    assert.equal(events(socket).length, 1, "answered once");
  });
});

describe("a merged menu bar in a desktop app on Windows", () => {
  /** A Windows desktop app's bridge that records what the page posts. */
  function bridge(drawsBar?: boolean) {
    const posted: Record<string, unknown>[] = [];
    const desktop: DesktopBridge = {
      version: 1,
      platform: "windows",
      menus: false,
      windows: true,
      ...(drawsBar === undefined ? {} : { drawsBar }),
      post: (message) => posted.push(JSON.parse(message) as Record<string, unknown>),
    };
    return { desktop, posted };
  }

  const hello = (socket: FakeSocket) => JSON.parse(socket.sent[0] as string) as { desktop: { hello: Record<string, unknown> } };

  test("the hello says the desktop app draws the bar, and only when it does", async () => {
    for (const [given, said] of [
      [true, true],
      [undefined, undefined],
      [false, undefined],
    ] as const) {
      const { desktop } = bridge(given);
      const { latest } = await start({ desktop });
      latest().open();
      const fields = hello(latest()).desktop.hello;
      assert.equal(fields["drawsBar"], said, String(given));
      assert.equal(fields["menus"], false, "it draws no native menu bar");
    }
  });

  test("the bar the desktop app merged goes to the session as it came", async () => {
    const { desktop } = bridge(true);
    const { latest } = await start({ desktop });
    latest().open();
    const bar = { version: 3, menus: [{ title: "Tools", items: [{ command: "app:1.0", title: "Go", enabled: true, checked: false }] }] };
    desktop.receive?.({ bar });
    desktop.receive?.({ bar: 5 });
    desktop.receive?.({ bar: null });
    const sent = latest().sent.map((message) => JSON.parse(message) as Record<string, unknown>);
    assert.deepEqual(
      sent.filter((message) => "desktop" in message && "bar" in (message["desktop"] as object)),
      [{ desktop: { bar } }],
    );
  });

  test("an app item chosen in the drawn bar goes to the desktop app", async () => {
    const { desktop, posted } = bridge(true);
    const { latest } = await start({ desktop });
    latest().open();
    latest().control({ desktop: { appCommand: "app:2.3" } });
    assert.deepEqual(
      posted.filter((message) => "appCommand" in message),
      [{ appCommand: "app:2.3" }],
    );
  });
});
