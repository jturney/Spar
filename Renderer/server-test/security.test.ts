/**
 * What a client may and may not do on a Spar server: who it admits, what a page that misbehaves
 * gets, and the limits on sessions, run against the fixture server (`Tests/ServerFixture`) over
 * raw WebSockets, as an attacker would talk to it. Build it first with
 * `swift build --product ServerFixture`; `SPAR_SERVER_BIN` names the folder it's in, by default
 * the debug build's.
 */
import assert from "node:assert/strict";
import { type ChildProcess, execFileSync, spawn } from "node:child_process";
import { request as httpRequest } from "node:http";
import { createHash, randomBytes } from "node:crypto";
import {
  cpSync,
  existsSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  symlinkSync,
  unlinkSync,
  mkdirSync,
  writeFileSync,
} from "node:fs";
import { connect, type Socket } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, describe, test } from "node:test";
import { decodeFrame } from "../src/decode.ts";

const bin = process.env["SPAR_SERVER_BIN"] ?? new URL("../../.build/debug", import.meta.url).pathname;
/** Signed extension bundles, as `scripts/server-extensions.sh` makes them, with Stamps. */
const signedExtensions =
  process.env["SPAR_SERVER_EXTENSIONS"] ?? new URL("../../.build/server-extensions", import.meta.url).pathname;
let nextPort = 8790;

/** The fixture servers started, each stopped when the test file's process ends. */
const servers: ChildProcess[] = [];
process.on("exit", () => {
  for (const server of servers) {
    server.kill();
  }
});

/** A fixture server, started with `args`; it doesn't keep the test process alive. */
async function startServer(
  args: string[] = [],
): Promise<{ port: number; process: ChildProcess; log: () => string }> {
  const port = nextPort++;
  const server = spawn(join(bin, "ServerFixture"), ["--port", String(port), ...args], {
    stdio: ["ignore", "ignore", "pipe"],
  });
  servers.push(server);
  let output = "";
  await new Promise<void>((resolve, reject) => {
    server.stderr?.on("data", (chunk: Buffer) => {
      output += chunk.toString();
      if (output.includes("[Spar] serving")) {
        server.unref();
        // A child's pipe is a socket, which can be unreferenced too.
        (server.stderr as Socket | null)?.unref();
        resolve();
      }
    });
    server.on("exit", (code) => reject(new Error(`the fixture server exited (${code}): ${output}`)));
  });
  return { port, process: server, log: () => output };
}

/** A client talking to a server over a WebSocket, keeping what it receives. */
class Client {
  readonly socket: WebSocket;
  readonly controls: Record<string, unknown>[] = [];
  /** The text of every string the frames defined, by id, and the page's nodes. */
  private readonly strings = new Map<number, string>();
  private readonly texts = new Map<number, string>();
  private readonly children = new Map<number, number[]>();
  private readonly clicks = new Map<number, number>();
  private readonly inputs = new Map<number, number>();
  private readonly placeholders = new Map<number, string>();
  frames = 0;
  /** How many frames had arrived when the first suspend control did, or undefined before it. */
  framesAtSuspend: number | undefined;
  /** The session's own text messages, which a page counts among what it received. */
  texts_ = 0;
  /** Frames for extension instances, marked with their session. */
  instanceFrames = 0;
  closedWith: number | undefined;
  private readonly opened: Promise<void>;
  private readonly closed: Promise<number>;

  constructor(
    port: number,
    options: {
      user?: string;
      /** Whether the page's lock has been unlocked, as the fixture's hook asks of a resume. */
      unlocked?: boolean;
      origin?: string | null;
      query?: string;
      userAgent?: string;
      headers?: Record<string, string>;
    } = {},
  ) {
    const headers: Record<string, string> = { ...options.headers };
    if (options.userAgent !== undefined) {
      headers["User-Agent"] = options.userAgent;
    }
    if (options.origin !== null) {
      headers["Origin"] = options.origin ?? `http://127.0.0.1:${port}`;
    }
    if (options.user !== undefined) {
      headers["Cookie"] = `theme=dark; fixture-user=${options.user}${options.unlocked === true ? "; fixture-unlocked=1" : ""}`;
    }
    this.socket = new WebSocket(`ws://127.0.0.1:${port}/session${options.query ?? ""}`, { headers } as never);
    this.socket.binaryType = "arraybuffer";
    this.opened = new Promise((resolve) => this.socket.addEventListener("open", () => resolve()));
    this.closed = new Promise((resolve) =>
      this.socket.addEventListener("close", (event) => {
        this.closedWith = event.code;
        resolve(event.code);
      }),
    );
    this.socket.addEventListener("message", (event) => {
      if (typeof event.data === "string") {
        const control = JSON.parse(event.data) as Record<string, unknown>;
        this.controls.push(control);
        if (!["session", "resume", "expired", "refused", "navigate", "suspend"].some((key) => key in control)) {
          this.texts_ += 1;
        }
        if ("suspend" in control) {
          this.framesAtSuspend ??= this.frames;
          // The page forgets the app's nodes and strings, and is given them again after a resume.
          this.strings.clear();
          this.texts.clear();
          this.children.clear();
          this.clicks.clear();
          this.inputs.clear();
          this.placeholders.clear();
        }
      } else {
        const bytes = new Uint8Array(event.data as ArrayBuffer);
        if (bytes[0] === 0) {
          this.instanceFrames += 1;
        } else {
          this.frames += 1;
          this.read(bytes);
        }
      }
    });
  }

  private read(bytes: Uint8Array): void {
    for (const op of decodeFrame(bytes).ops) {
      switch (op.op) {
        case "defineString":
          this.strings.set(op.sid, op.value);
          break;
        case "createText":
          this.texts.set(op.node, this.strings.get(op.text) ?? "");
          break;
        case "setText":
          this.texts.set(op.node, this.strings.get(op.text) ?? "");
          break;
        case "insert":
          this.children.set(op.parent, [...(this.children.get(op.parent) ?? []), op.child]);
          break;
        case "listen":
          if (this.strings.get(op.event) === "click") {
            this.clicks.set(op.node, op.handler);
          } else if (this.strings.get(op.event) === "input") {
            this.inputs.set(op.node, op.handler);
          }
          break;
        case "setProp":
          if (this.strings.get(op.key) === "placeholder" && op.value.type === "string") {
            this.placeholders.set(op.node, this.strings.get(op.value.sid) ?? "");
          }
          break;
        default:
          break;
      }
    }
  }

  /** How many messages the page has received, as it counts them for a reconnect: frames and the session's own texts. */
  get received(): number {
    return this.frames + this.instanceFrames + this.texts_;
  }

  /** All the text in the page, in no particular order. */
  get text(): string {
    return [...this.texts.values()].join(" | ");
  }

  private textUnder(node: number): string {
    return [this.texts.get(node) ?? "", ...(this.children.get(node) ?? []).map((child) => this.textUnder(child))].join("");
  }

  /** The click handler of the element whose text starts with `label`. */
  handler(label: string): number {
    for (const [node, handler] of this.clicks) {
      if (this.textUnder(node).startsWith(label)) {
        return handler;
      }
    }
    throw new Error(`nothing clickable says ${label}; the page has ${this.text}`);
  }

  /** The input handler of the text field with this placeholder. */
  inputHandler(placeholder: string): number {
    for (const [node, handler] of this.inputs) {
      if (this.placeholders.get(node) === placeholder) {
        return handler;
      }
    }
    throw new Error(`no text field has the placeholder ${placeholder}`);
  }

  /** Types into a text field, as a page reports it. */
  type(placeholder: string, value: string, seq: number): void {
    this.send({ t: "event", h: this.inputHandler(placeholder), kind: "input", value, seq });
  }

  /** Says the page is in a desktop app that draws its own menus and opens windows. */
  async desktopHello(): Promise<void> {
    await this.opened;
    this.send({ desktop: { hello: { version: 1, platform: "macOS", menus: true, windows: true } } });
  }

  /** Says hello; with `suspend`, as a page that can hide the app behind another page does. */
  async hello(options: { suspend?: boolean; timeZone?: unknown } = {}): Promise<void> {
    await this.opened;
    this.send({
      t: "hello",
      protocol: [2, 9],
      plugins: [],
      platform: "other",
      location: "",
      ...(options.suspend === true ? { suspend: true } : {}),
      ...("timeZone" in options ? { timeZone: options.timeZone } : {}),
    });
  }

  /** The text messages sent, in order, as a page keeps them to send again after a reconnect. */
  readonly sent: string[] = [];

  send(message: unknown): void {
    const text = typeof message === "string" ? message : JSON.stringify(message);
    this.sent.push(text);
    this.socket.send(text);
  }

  click(label: string): void {
    this.send({ t: "event", h: this.handler(label), kind: "click" });
  }

  /** Waits until `check` holds, or fails after `timeout` milliseconds. */
  async until(check: () => boolean, what: string, timeout = 5000): Promise<void> {
    const start = Date.now();
    while (!check()) {
      if (Date.now() - start > timeout) {
        throw new Error(`timed out waiting for ${what}; controls ${JSON.stringify(this.controls)}, text ${this.text}`);
      }
      await new Promise((resolve) => setTimeout(resolve, 20));
    }
  }

  async shows(text: string): Promise<void> {
    await this.until(() => this.text.includes(text), `"${text}"`);
  }

  /** Waits for the server to turn the client away, and returns why. */
  async refusal(timeout = 5000): Promise<string> {
    await this.until(() => this.controls.some((control) => "refused" in control), "a refusal", timeout);
    assert.equal(await this.closed, 1008);
    return this.controls.find((control) => "refused" in control)?.["refused"] as string;
  }

  /** The session's text message with `key`, once it arrives. */
  async sessionText(key: string, timeout = 12_000): Promise<Record<string, unknown>> {
    await this.until(
      () => {
        // Waiting for an extension to load ends at once if the server says it can't.
        const failed = this.controls.find((control) => "loadFailed" in control && key === "loaded");
        if (failed !== undefined) {
          throw new Error(`the extension didn't load: ${JSON.stringify(failed)}`);
        }
        return this.controls.some((control) => key in control);
      },
      `"${key}"`,
      timeout,
    );
    return this.controls.find((control) => key in control)?.[key] as Record<string, unknown>;
  }

  get token(): string {
    const control = this.controls.find((control) => "session" in control);
    return control?.["session"] as string;
  }

  close(code = 1000): Promise<number> {
    this.socket.close(code);
    return this.closed;
  }
}

/** A signed-in client whose page has rendered. */
async function signIn(
  port: number,
  user: string,
  options: { origin?: string | null; headers?: Record<string, string>; timeZone?: unknown } = {},
): Promise<Client> {
  const { timeZone, ...connection } = options;
  const client = new Client(port, { user, ...connection });
  await client.hello("timeZone" in options ? { timeZone } : {});
  await client.shows(`Signed in as ${user[0]?.toUpperCase()}${user.slice(1)}`);
  return client;
}

describe("who a Spar server admits", () => {
  let port = 0;
  before(async () => {
    ({ port } = await startServer());
  });

  test("a signed-in user's session knows who they are", async () => {
    const ada = await signIn(port, "ada");
    assert.match(ada.token, /^[0-9a-f]{32}$/);
    await ada.close();
  });

  test("a session knows whether its page is in a browser or a desktop app, by its user agent", async () => {
    const browser = await signIn(port, "ada");
    await browser.shows("Client browser");
    await browser.close();
    const desktop = new Client(port, { user: "ada", userAgent: "Mozilla/5.0 AppleWebKit/605.1.15 SparDesktop/1" });
    await desktop.hello();
    await desktop.shows("Client desktop");
    await desktop.close();
  });

  test("a client nobody signed in is refused", async () => {
    const client = new Client(port);
    await client.hello();
    assert.equal(await client.refusal(), "You're not signed in.");
    assert.equal(client.frames, 0);
  });

  test("a page from another origin is refused, even for a signed-in user", async () => {
    const client = new Client(port, { user: "ada", origin: "https://evil.example" });
    await client.hello();
    assert.equal(await client.refusal(), "This page can't open a session on this server.");
    assert.equal(client.frames, 0);
  });

  test("a client that names no origin isn't a browser, and the authentication hook decides", async () => {
    const ada = await signIn(port, "ada", { origin: null });
    await ada.close();
    const nobody = new Client(port, { origin: null });
    await nobody.hello();
    assert.equal(await nobody.refusal(), "You're not signed in.");
  });

  test("a made-up or malformed token can't reach a session", async () => {
    for (const query of [
      "?session=0123456789abcdef0123456789abcdef&received=0",
      "?session=../../etc/passwd&received=0",
      "?session=0123456789abcdef0123456789abcdef&received=-4",
      "?session=0123456789abcdef0123456789abcdef",
    ]) {
      const client = new Client(port, { user: "ada", query });
      await client.until(() => client.controls.length > 0, "an answer");
      assert.deepEqual(client.controls, [{ expired: true }], query);
      assert.equal(client.frames, 0);
    }
  });

  test("someone else's token is refused, though it's real", async () => {
    const ada = await signIn(port, "ada");
    await ada.close(4000);
    const grace = new Client(port, { user: "grace", query: `?session=${ada.token}&received=0` });
    assert.equal(await grace.refusal(), "You've been signed out.");
    assert.equal(grace.frames, 0);
    // Ada can still come back to it.
    const back = new Client(port, { user: "ada", query: `?session=${ada.token}&received=${ada.frames}` });
    await back.until(() => back.controls.some((control) => "resume" in control), "the resume");
    await back.close();
  });

  test("a page can join only a window its session opened, and only as the session's user", async () => {
    // A desktop app's first window says what it can do, then opens a note.
    const ada = new Client(port, { user: "ada" });
    await ada.desktopHello();
    await ada.hello();
    await ada.shows("Signed in as Ada");
    ada.click("Open note 1");
    await ada.until(
      () => ada.controls.some((control) => "openWindow" in ((control["desktop"] as object | undefined) ?? {})),
      "the window to open",
    );

    // A window it never opened, or that no session could have, isn't there to join.
    for (const window of ["7", "1234567", "x"]) {
      const stray = new Client(port, { user: "ada", query: `?session=${ada.token}&window=${window}&received=0` });
      await stray.until(() => stray.controls.length > 0, "an answer");
      assert.deepEqual(stray.controls, [{ expired: true }], window);
      assert.equal(stray.frames, 0);
    }
    // Someone else can't join the one it opened.
    const grace = new Client(port, { user: "grace", query: `?session=${ada.token}&window=2&received=0` });
    assert.equal(await grace.refusal(), "You've been signed out.");
    assert.equal(grace.frames, 0);

    // Ada's desktop app can, and the window shows the note.
    const note = new Client(port, { user: "ada", query: `?session=${ada.token}&window=2&received=0` });
    await note.until(() => note.controls.some((control) => "resume" in control), "the join");
    await note.desktopHello();
    await note.hello();
    await note.shows("Note 1");
    await note.close();
    await ada.close();
  });

  test("a page that closes normally ends its session at once; a drop leaves it waiting", async () => {
    const left = await signIn(port, "ada");
    await left.close(1000);
    const after = new Client(port, { user: "ada", query: `?session=${left.token}&received=${left.frames}` });
    await after.until(() => after.controls.length > 0, "an answer");
    assert.deepEqual(after.controls, [{ expired: true }]);

    const dropped = await signIn(port, "ada");
    await dropped.close(4000);
    const back = new Client(port, { user: "ada", query: `?session=${dropped.token}&received=${dropped.frames}` });
    await back.until(() => back.controls.length > 0, "an answer");
    assert.ok("resume" in (back.controls[0] ?? {}));
    await back.close();
  });
});

describe("what a misbehaving page gets", () => {
  let port = 0;
  before(async () => {
    ({ port } = await startServer(["--message-size", "65536"]));
  });

  test("messages that aren't the renderer's are ignored, and the session carries on", async () => {
    const ada = await signIn(port, "ada");
    const grace = await signIn(port, "grace");
    for (const message of [
      "not json",
      "{",
      "[]",
      "null",
      JSON.stringify({ t: "event" }),
      JSON.stringify({ t: "event", h: 999_999, kind: "click" }),
      JSON.stringify({ t: "event", h: -1, kind: "click" }),
      JSON.stringify({ t: "event", h: "1", kind: "click" }),
      JSON.stringify({ t: "event", h: ada.handler("Count"), kind: "input", value: 12, seq: "x" }),
      JSON.stringify({ t: "sizes", sizes: [{ h: 999_999, w: -1, height: "tall" }] }),
      JSON.stringify({ t: "hello", protocol: [99, 99], plugins: [], platform: "other" }),
      JSON.stringify({ t: "nonsense", payload: "x".repeat(10_000) }),
      // Answers to reads the session never asked for, and ones that aren't answers.
      JSON.stringify({ fileRead: JSON.stringify({ id: 5, bytes: "YQ==" }) }),
      JSON.stringify({ fileRead: "not json" }),
      JSON.stringify({ fileRead: 5 }),
      JSON.stringify({ fileRead: "{}", extra: true }),
    ]) {
      ada.send(message);
    }
    ada.click("Count");
    await ada.shows("Count 1");
    // Another user's session never saw any of it.
    grace.click("Count");
    await grace.shows("Count 1");
    await ada.close();
    await grace.close();
  });

  test("a binary message or one over the size limit closes the connection", async () => {
    const binary = await signIn(port, "ada");
    binary.socket.send(new Uint8Array([0x55, 0x49, 0, 0]));
    await binary.until(() => binary.closedWith !== undefined, "the connection to close");

    const large = await signIn(port, "ada");
    large.send(JSON.stringify({ t: "event", h: 1, kind: "input", value: "x".repeat(100_000) }));
    await large.until(() => large.closedWith !== undefined, "the connection to close");
    assert.notEqual(large.closedWith, 1000);
  });
});

describe("the viewer's time zone", () => {
  let port = 0;
  before(async () => {
    ({ port } = await startServer());
  });

  /** Waits for the view and the session to show `zone`, which a zone with no offset names UTC or GMT. */
  async function zoneIs(client: Client, zone: string): Promise<void> {
    const pattern = zone === "UTC" ? "(UTC|GMT)" : zone;
    await client.until(
      () => new RegExp(`View zone ${pattern}\\b`).test(client.text) && new RegExp(`Session zone ${pattern}\\b`).test(client.text),
      `the zone ${zone}; the page has ${client.text}`,
    );
  }

  test("the zone in hello reaches the view and the session, and a report changes both", async () => {
    const ada = await signIn(port, "ada", { timeZone: "Asia/Tokyo" });
    await zoneIs(ada, "Asia/Tokyo");
    ada.send({ t: "timeZone", timeZone: "America/New_York" });
    await zoneIs(ada, "America/New_York");
    await ada.close();
  });

  test("a hello with no zone, as an older page sends, is UTC", async () => {
    const ada = await signIn(port, "ada");
    await zoneIs(ada, "UTC");
    await ada.close();
  });

  test("a malformed zone in hello leaves the session alive and at UTC", async () => {
    for (const timeZone of [
      5,
      null,
      ["Asia/Tokyo"],
      { id: "Asia/Tokyo" },
      "",
      "Not/AZone",
      "<script>alert(1)</script>",
      "../../etc/localtime",
      "Asia/Tokyo\n",
      "Europe/Zürich",
      "A".repeat(10_000),
    ]) {
      const ada = await signIn(port, "ada", { timeZone });
      await zoneIs(ada, "UTC");
      assert.equal(ada.text.includes("script"), false, "the page's text is never shown");
      ada.click("Count");
      await ada.shows("Count 1");
      await ada.close();
    }
  });

  test("a malformed zone in a report leaves the session alive and at UTC", async () => {
    const ada = await signIn(port, "ada", { timeZone: "Asia/Tokyo" });
    await zoneIs(ada, "Asia/Tokyo");
    let count = 0;
    for (const report of [
      { t: "timeZone", timeZone: 5 },
      { t: "timeZone", timeZone: null },
      { t: "timeZone" },
      { t: "timeZone", timeZone: "Not/AZone" },
      { t: "timeZone", timeZone: "<img src=x onerror=alert(1)>" },
      { t: "timeZone", timeZone: "A".repeat(10_000) },
    ]) {
      ada.send({ t: "timeZone", timeZone: "Asia/Tokyo" });
      await zoneIs(ada, "Asia/Tokyo");
      ada.send(report);
      await zoneIs(ada, "UTC");
      assert.equal(ada.text.includes("onerror"), false);
      ada.click("Count");
      count += 1;
      await ada.shows(`Count ${count}`);
    }
    await ada.close();
  });
});

describe("the limits on sessions", () => {
  test("a page that sends faster than its rate loses its session", async () => {
    const { port } = await startServer(["--rate", "5", "--burst", "10"]);
    const ada = await signIn(port, "ada");
    for (let index = 0; index < 40; index += 1) {
      ada.click("Count");
    }
    assert.equal(await ada.refusal(), "This page sent too much at once, so its session ended.");
  });

  test("a page that sends far more file bytes than its session asked for loses its session", async () => {
    // A second's worth is a kilobyte: twice that and the largest message is all a page may send
    // at once.
    const { port } = await startServer(["--file-rate", "1000", "--message-size", "100000"]);
    const ada = await signIn(port, "ada");
    const answer = JSON.stringify({ fileRead: JSON.stringify({ id: 1, bytes: "A".repeat(90_000) }) });
    for (let index = 0; index < 3; index += 1) {
      ada.send(answer);
    }
    assert.equal(await ada.refusal(), "This page sent too much at once, so its session ended.");
  });

  test("a user may have so many sessions, and the server so many in all", async () => {
    const { port } = await startServer(["--sessions-per-user", "2", "--sessions", "3"]);
    const first = await signIn(port, "ada");
    const second = await signIn(port, "ada");
    const third = new Client(port, { user: "ada" });
    await third.hello();
    assert.equal(await third.refusal(), "You have too many windows open. Close one and reload this page.");
    const grace = await signIn(port, "grace");
    const linus = new Client(port, { user: "linus" });
    await linus.hello();
    assert.equal(await linus.refusal(), "The server is busy. Try again in a few minutes.");
    // Closing one makes room.
    await first.close();
    await new Promise((resolve) => setTimeout(resolve, 200));
    const again = await signIn(port, "linus");
    for (const client of [second, grace, again]) {
      await client.close();
    }
  });

  test("an idle session ends, and its page starts over", async () => {
    const { port } = await startServer(["--idle", "1"]);
    const ada = await signIn(port, "ada");
    await ada.until(() => ada.controls.some((control) => "expired" in control), "the session to expire", 12_000);
  });

  test("a session over its memory ends, and its page is told why", async () => {
    const { port } = await startServer(["--memory", "1000000"]);
    const ada = await signIn(port, "ada");
    assert.equal(await ada.refusal(12_000), "This session ran out of memory. Reload the page to start again.");
  });
});

describe("the time of a session's last user input", () => {
  /** Waits until the session's code has seen user input, which its page shows as `Input seen`. */
  async function seen(client: Client): Promise<void> {
    await client.shows("Input seen");
  }

  test("a session that only reports sizes and hovers is signed out at the idle limit, and one that clicks isn't", async () => {
    const { port } = await startServer(["--idle-limit", "3", "--reauthenticate", "1"]);
    const start = Date.now();
    const quiet = await signIn(port, "ada");
    const busy = await signIn(port, "grace");
    // Both pages are alive throughout, which the supervisor's own idle time counts; only
    // grace's user does anything.
    const timer = setInterval(() => {
      if (quiet.closedWith === undefined) {
        quiet.send({ t: "sizes", sizes: [] });
        quiet.send({ t: "left", nodes: [] });
        quiet.send({ t: "event", h: quiet.handler("Count"), kind: "pointerenter" });
        quiet.send({ t: "event", h: quiet.handler("Count"), kind: "focus" });
      }
      busy.send({ t: "sizes", sizes: [] });
      if (Date.now() - start < 7000) {
        busy.click("Count");
      }
    }, 300);
    try {
      assert.equal(await quiet.refusal(12_000), "You've been signed out.");
      assert.ok(Date.now() - start >= 3000, "she was signed out before the limit");
      assert.ok(!quiet.text.includes("Input seen"));
      await busy.until(() => Date.now() - start > 6000, "the limit to pass");
      assert.equal(busy.closedWith, undefined);
      await seen(busy);
    } finally {
      clearInterval(timer);
    }
    await busy.close();
  });

  test("a session's code sees input of the kinds that count, from any handler, and of none of the others", async () => {
    const { port } = await startServer();
    const counted = [
      "click",
      "dblclick",
      "contextmenu",
      "pointerdown",
      "keydown",
      "input",
      "beforeinput",
      "change",
      "submit",
      "paste",
      "cut",
      "wheel",
      "spar-dragstart",
      "spar-drop",
    ];
    for (const kind of counted) {
      const page = await signIn(port, "ada");
      assert.ok(page.text.includes("Input none"));
      // A handler the session doesn't know still counts: the page is the user's own.
      page.send({ t: "event", h: 999_999, kind });
      await seen(page);
      await page.close();
    }
    const uncounted = [
      "scroll",
      "pointerenter",
      "pointerleave",
      "pointermove",
      "focus",
      "blur",
      "keyup",
      "popstate",
      "spar-dragenter",
      "spar-dragleave",
      "spar-dragend",
      "clicks",
      "",
    ];
    const page = await signIn(port, "ada");
    for (const kind of uncounted) {
      page.send({ t: "event", h: page.handler("Count"), kind });
    }
    page.send({ t: "sizes", sizes: [] });
    page.send({ t: "left", nodes: [] });
    // A kind that isn't plainly the second field, or is escaped, isn't read as one that counts.
    page.send('{"t":"event","h":1,"kind":"cl\\u0069ck"}');
    page.send('{"t":"event","kind":"click","h":1}');
    page.send('{"kind":"click","t":"event","h":1}');
    page.send('{"t":"event","h":1,"value":"\\",\\"kind\\":\\"click\\"","kind":"focus"}');
    await new Promise((resolve) => setTimeout(resolve, 500));
    assert.ok(page.text.includes("Input none"), page.text);
    // The session handles messages in order, so a later click shows the earlier ones didn't count.
    page.click("Count");
    await seen(page);
    await page.close();
  });

  test("a desktop app's menu command counts, and its window becoming key doesn't", async () => {
    const { port } = await startServer();
    const page = new Client(port, { user: "ada", userAgent: "Mozilla/5.0 AppleWebKit/605.1.15 SparDesktop/1" });
    await page.desktopHello();
    await page.hello();
    await page.shows("Signed in as Ada");
    page.send({ desktop: { key: true } });
    await new Promise((resolve) => setTimeout(resolve, 300));
    assert.ok(page.text.includes("Input none"));
    page.send({ desktop: { command: "no-such-command" } });
    await seen(page);
    await page.close();
  });
});

describe("signing out", () => {
  test("a session can end all of its user's sessions, and no one else's", async () => {
    const { port } = await startServer();
    const ada = await signIn(port, "ada");
    const adaAgain = await signIn(port, "ada");
    const grace = await signIn(port, "grace");
    ada.click("Sign out");
    assert.equal(await ada.refusal(), "You've been signed out.");
    assert.equal(await adaAgain.refusal(), "You've been signed out.");
    grace.click("Count");
    await grace.shows("Count 1");
    await grace.close();
  });

  test("reauthenticating ends the sessions of someone the hook no longer admits", async () => {
    const folder = mkdtempSync(join(tmpdir(), "spar-server-test-"));
    const signedOut = join(folder, "signed-out");
    writeFileSync(signedOut, "");
    const { port } = await startServer(["--reauthenticate", "1", "--signed-out", signedOut]);
    const ada = await signIn(port, "ada");
    const grace = await signIn(port, "grace");
    writeFileSync(signedOut, "ada\n");
    assert.equal(await ada.refusal(), "You've been signed out.");
    const back = new Client(port, { user: "ada" });
    await back.hello();
    assert.equal(await back.refusal(), "You're not signed in.");
    grace.click("Count");
    await grace.shows("Count 1");
    await grace.close();
  });

  test("without an authentication hook, everyone is anonymous, and only browsers are admitted", async () => {
    const { port } = await startServer(["--open", "--sessions-per-user", "1"]);
    // Anonymous clients are each someone of their own: the per-user limit doesn't apply.
    const first = new Client(port);
    await first.hello();
    await first.shows("Signed in as anonymous");
    const page = new Client(port);
    await page.hello();
    await page.shows("Signed in as anonymous");
    await page.close();
    await first.close();
    const script = new Client(port, { origin: null });
    await script.hello();
    assert.equal(await script.refusal(), "This page can't open a session on this server.");
  });
});

describe("a desktop app's secret", () => {
  const secret = "5ec2e7".padEnd(64, "a");

  /** A client of `port` that presents `cookie`, and says hello. */
  async function present(port: number, cookie: string | undefined): Promise<Client> {
    const client = new Client(port, cookie === undefined ? {} : { headers: { Cookie: cookie } });
    await client.hello();
    return client;
  }

  test("only a client with the secret is admitted, however close a guess, and nothing presented is logged", async () => {
    const server = await startServer(["--open", "--desktop-secret", secret]);
    let errors = "";
    server.process.stderr?.on("data", (chunk: Buffer) => {
      errors += chunk.toString();
    });
    const guesses = [
      undefined,
      "spar-desktop=",
      `spar-desktop=${secret.slice(0, -1)}`,
      `spar-desktop=${secret.slice(0, -1)}b`,
      `spar-desktop=${secret}a`,
      `other=${secret}`,
      `spar-desktop=${"0".repeat(64)}`,
    ];
    for (const cookie of guesses) {
      const client = await present(server.port, cookie);
      assert.equal(await client.refusal(), "You're not signed in.", cookie);
      assert.equal(client.frames, 0);
    }
    const app = await present(server.port, `theme=dark; spar-desktop=${secret}`);
    await app.shows("Signed in as anonymous");

    // A reconnect must present it too.
    await app.close(4000);
    const query = `?session=${app.token}&received=${app.frames}`;
    const without = new Client(server.port, { query });
    assert.equal(await without.refusal(), "You're not signed in.");
    const back = new Client(server.port, { query, headers: { Cookie: `spar-desktop=${secret}` } });
    await back.until(() => back.controls.length > 0, "an answer");
    assert.ok("resume" in (back.controls[0] ?? {}), JSON.stringify(back.controls));
    await back.close();

    assert.ok(!errors.includes(secret.slice(0, -1)), errors);
    assert.ok(!errors.includes("0".repeat(64)), errors);
  });

  test("with an authentication hook, the secret comes first and then the hook decides", async () => {
    const { port } = await startServer(["--desktop-secret", secret]);
    const nobody = await present(port, `spar-desktop=${secret}`);
    assert.equal(await nobody.refusal(), "You're not signed in.");
    const guessed = await present(port, `fixture-user=ada; spar-desktop=${secret.slice(0, -1)}b`);
    assert.equal(await guessed.refusal(), "You're not signed in.");
    const ada = await present(port, `fixture-user=ada; spar-desktop=${secret}`);
    await ada.shows("Signed in as Ada");
    await ada.close();
  });

  test("reauthenticating checks the secret again, with the request the connection opened with", async () => {
    const { port } = await startServer(["--open", "--desktop-secret", secret, "--reauthenticate", "1"]);
    const app = await present(port, `spar-desktop=${secret}`);
    await app.shows("Signed in as anonymous");
    await new Promise((resolve) => setTimeout(resolve, 2500));
    app.click("Count");
    await app.shows("Count 1");
    await app.close();
  });

  test("an empty secret stops the server at startup", async () => {
    await assert.rejects(startServer(["--open", "--desktop-secret", ""]), /the desktop secret is empty/);
  });
});

describe("a server a desktop app started", () => {
  test("with exitWithParent, the server exits when its standard input closes, and its sessions with it", async () => {
    const port = nextPort++;
    const server = spawn(join(bin, "ServerFixture"), ["--port", String(port), "--open", "--exit-with-parent"], {
      stdio: ["pipe", "ignore", "pipe"],
    });
    servers.push(server);
    const exited = new Promise<number | null>((resolve) => server.on("exit", (code) => resolve(code)));
    await new Promise<void>((resolve, reject) => {
      let output = "";
      server.stderr?.on("data", (chunk: Buffer) => {
        output += chunk.toString();
        if (output.includes("[Spar] serving")) {
          resolve();
        }
      });
      server.on("exit", (code) => reject(new Error(`the fixture server exited (${code}): ${output}`)));
    });
    // What the app writes is ignored, and the server keeps running.
    server.stdin?.write("anything\n");
    const client = new Client(port);
    await client.hello();
    await client.shows("Signed in as anonymous");
    server.stdin?.end();
    assert.equal(await exited, 0);
    await client.until(() => client.closedWith !== undefined, "the session to end");
  });

  /** Starts the fixture with a pipe on its standard input, collecting what it writes to standard error. */
  async function startWithParent(args: string[]) {
    const port = nextPort++;
    const server = spawn(join(bin, "ServerFixture"), ["--port", String(port), "--open", "--exit-with-parent", ...args], {
      stdio: ["pipe", "ignore", "pipe"],
    });
    servers.push(server);
    const log = { text: "" };
    const exited = new Promise<number | null>((resolve) => server.on("exit", (code) => resolve(code)));
    await new Promise<void>((resolve, reject) => {
      server.stderr?.on("data", (chunk: Buffer) => {
        log.text += chunk.toString();
        if (log.text.includes("[Spar] serving")) {
          resolve();
        }
      });
      server.on("exit", (code) => reject(new Error(`the fixture server exited (${code}): ${log.text}`)));
    });
    return { server, exited, log };
  }

  test("onParentExit runs when the standard input closes, before the server exits", async () => {
    const { server, exited, log } = await startWithParent(["--parent-exit-hook"]);
    server.stdin?.end();
    assert.equal(await exited, 0);
    assert.match(log.text, /hook ran\n/);
  });

  test("an onParentExit that overruns is cut off after 5 seconds, with a warning", async () => {
    const { server, exited, log } = await startWithParent(["--parent-exit-hook-slow"]);
    const started = Date.now();
    server.stdin?.end();
    assert.equal(await exited, 0);
    const took = Date.now() - started;
    assert.ok(took >= 4500 && took < 10000, `the server took ${took} ms to exit`);
    assert.match(log.text, /hook started\n/);
    assert.match(log.text, /\[Spar\] warning: onParentExit overran its 5 seconds\n/);
    assert.doesNotMatch(log.text, /hook finished/);
  });

  test("onParentExit runs when the app ended while the server started, closing every pipe", async () => {
    const port = nextPort++;
    const marker = join(mkdtempSync(join(tmpdir(), "spar-parent-exit-")), "hook");
    const server = spawn(
      join(bin, "ServerFixture"),
      ["--port", String(port), "--open", "--exit-with-parent", "--parent-exit-marker", marker],
      { stdio: ["pipe", "pipe", "pipe"] },
    );
    servers.push(server);
    const exited = new Promise<number | string | null>((resolve) =>
      server.on("exit", (code, signal) => resolve(code ?? signal)),
    );
    // The app is gone before the server says it's serving: nobody reads what it writes.
    server.stdout?.destroy();
    server.stderr?.destroy();
    const listening = await new Promise<boolean>((resolve) => {
      const started = Date.now();
      const attempt = () => {
        if (server.exitCode !== null || server.signalCode !== null) return resolve(false);
        const socket = connect(port, "127.0.0.1");
        socket.on("connect", () => {
          socket.destroy();
          resolve(true);
        });
        socket.on("error", () => {
          socket.destroy();
          if (Date.now() - started > 10000) return resolve(false);
          setTimeout(attempt, 20);
        });
      };
      attempt();
    });
    server.stdin?.end();
    const code = await exited;
    assert.ok(listening, `the server never listened, and ended with ${code}`);
    assert.equal(code, 0);
    assert.equal(readFileSync(marker, "utf8"), "hook ran\n");
  });

  test("onParentExit without exitWithParent stops the server at startup", async () => {
    const port = nextPort++;
    const server = spawn(join(bin, "ServerFixture"), ["--port", String(port), "--open", "--parent-exit-hook"], {
      stdio: ["ignore", "ignore", "pipe"],
    });
    servers.push(server);
    let output = "";
    server.stderr?.on("data", (chunk: Buffer) => (output += chunk.toString()));
    const code = await new Promise<number | null | "running">((resolve) => {
      server.on("exit", (c) => resolve(c));
      setTimeout(() => resolve("running"), 10000);
    });
    assert.equal(code, 1, `the server should have stopped at startup: ${output}`);
    assert.match(output, /onParentExit needs exitWithParent/);
  });
});

describe("extensions on a server", () => {
  let port = 0;
  let folder = "";
  before(async () => {
    // Stamps as built, and a copy whose manifest changed after it was signed.
    folder = mkdtempSync(join(tmpdir(), "spar-server-extensions-"));
    cpSync(signedExtensions, folder, { recursive: true });
    const tampered = join(folder, "tampered.sparextension");
    cpSync(join(folder, "stamps.sparextension"), tampered, { recursive: true });
    const manifest = JSON.parse(readFileSync(join(tampered, "manifest.json"), "utf8")) as { id: string };
    manifest.id = "tampered";
    writeFileSync(join(tampered, "manifest.json"), JSON.stringify(manifest));
    ({ port } = await startServer(["--extensions", folder]));
  });

  test("an extension the publisher signed loads, and its instance renders on the server", async () => {
    const ada = await signIn(port, "ada");
    ada.send({ load: "stamps" });
    const loaded = await ada.sessionText("loaded");
    assert.equal(loaded["id"], "stamps");
    assert.deepEqual(JSON.parse(loaded["info"] as string).elements, ["card"]);
    const hello = { t: "hello", protocol: [2, 9], plugins: [], platform: "other", instance: "x1", element: "stamps/card" };
    ada.send({ instance: "x1", message: JSON.stringify(hello) });
    ada.send({ instance: "x1", message: JSON.stringify({ t: "input", value: JSON.stringify({ city: "Kyoto" }) }) });
    await ada.until(() => ada.instanceFrames > 0, "the instance's frames");
    await ada.close();
  });

  test("an unknown extension, a malformed id and a bundle changed after signing are refused", async () => {
    const ada = await signIn(port, "ada");
    ada.send({ load: "nowhere" });
    ada.send({ load: "../stamps" });
    ada.send({ load: "tampered" });
    await ada.until(() => ada.controls.filter((control) => "loadFailed" in control).length === 3, "three refusals");
    const reasons = Object.fromEntries(
      ada.controls
        .filter((control) => "loadFailed" in control)
        .map((control) => {
          const failed = control["loadFailed"] as { id: string; reason: string };
          return [failed.id, failed.reason];
        }),
    );
    assert.match(reasons["nowhere"] ?? "", /isn't installed/);
    assert.match(reasons["../stamps"] ?? "", /isn't an extension id/);
    assert.match(reasons["tampered"] ?? "", /signature/);
    await ada.close();
  });

  test("a bundle another publisher signed is refused", async () => {
    const other = mkdtempSync(join(tmpdir(), "spar-server-extensions-"));
    cpSync(signedExtensions, other, { recursive: true });
    const keys = mkdtempSync(join(tmpdir(), "spar-other-keys-"));
    const otherKey = execFileSync(join(bin, "spar-sign"), ["keys", keys]).toString().trim().split("\n").at(-1) ?? "";
    writeFileSync(join(other, "extensions.pub"), otherKey);
    const { port: otherPort } = await startServer(["--extensions", other]);
    const ada = await signIn(otherPort, "ada");
    ada.send({ load: "stamps" });
    const failed = await ada.sessionText("loadFailed");
    assert.match(failed["reason"] as string, /publisher/);
    await ada.close();
  });

  test("a server without extensions says so", async () => {
    const { port: plainPort } = await startServer();
    const ada = await signIn(plainPort, "ada");
    ada.send({ load: "stamps" });
    const failed = await ada.sessionText("loadFailed");
    assert.match(failed["reason"] as string, /runs no extensions/);
    await ada.close();
  });

  test("messages for instances that don't exist, or that aren't the transport's, are ignored", async () => {
    const ada = await signIn(port, "ada");
    for (const message of [
      { instance: "x9", message: JSON.stringify({ t: "input", value: "{}" }) },
      { instance: "../x", message: "{}" },
      { instance: "x1", message: 12 },
      { load: 12 },
      { load: "stamps", extra: true },
      { instance: "x1" },
    ]) {
      ada.send(message);
    }
    ada.click("Count");
    await ada.shows("Count 1");
    assert.equal(ada.instanceFrames, 0);
    assert.ok(!ada.controls.some((control) => "loaded" in control));
    await ada.close();
  });

  test("a helper that dies ends its instances, and the session carries on", async () => {
    const ada = await signIn(port, "ada");
    ada.send({ load: "stamps" });
    await ada.sessionText("loaded");
    const hello = { t: "hello", protocol: [2, 9], plugins: [], platform: "other", instance: "x1", element: "stamps/card" };
    ada.send({ instance: "x1", message: JSON.stringify(hello) });
    ada.send({ instance: "x1", message: JSON.stringify({ t: "input", value: JSON.stringify({ city: "Lisbon" }) }) });
    await ada.until(() => ada.instanceFrames > 0, "the instance's frames");
    execFileSync("pkill", ["-9", "-f", join(folder, "stamps.sparextension", "Stamps")]);
    const ended = await ada.sessionText("instanceEnded");
    assert.equal(ended["session"], "x1");
    assert.match(ended["reason"] as string, /extension "stamps"/);
    ada.click("Count");
    await ada.shows("Count 1");
    await ada.close();
  });
});

/** One GET with the path exactly as written, which `fetch` would normalize: `..` stays in it. */
function rawGet(port: number, path: string): Promise<{ status: number; type: string; policy: string; body: Buffer }> {
  return new Promise((resolve, reject) => {
    const request = httpRequest({ host: "127.0.0.1", port, path, method: "GET" }, (response) => {
      const chunks: Buffer[] = [];
      response.on("data", (chunk: Buffer) => chunks.push(chunk));
      response.on("end", () =>
        resolve({
          status: response.statusCode ?? 0,
          type: String(response.headers["content-type"] ?? ""),
          policy: String(response.headers["content-security-policy"] ?? ""),
          body: Buffer.concat(chunks),
        }),
      );
    });
    request.on("error", reject);
    request.end();
  });
}

describe("the app's images on a server", () => {
  let port = 0;
  before(async () => {
    ({ port } = await startServer(["--open"]));
  });

  test("an image in the app's Assets folder is served with its type, apart from the page's policy", async () => {
    const image = await rawGet(port, "/assets/fixture-mark.png");
    assert.equal(image.status, 200);
    assert.equal(image.type, "image/png");
    assert.deepEqual(image.body.subarray(0, 8), Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]));
    assert.match(image.policy, /sandbox/);
    // The page's own policy keeps images to itself and data: URLs, and nothing remote.
    const page = await rawGet(port, "/");
    assert.match(page.policy, /img-src 'self' data:;/);
    assert.doesNotMatch(page.policy, /https?:/);
    // The frames it allows are its own and the blob: URLs a PDF viewer makes from the bytes it was sent.
    assert.match(page.policy, /frame-src 'self' blob:;/);
  });

  test("nothing but the folder's images can be asked for under /assets/", async () => {
    for (const path of [
      "/assets/",
      "/assets/missing.png",
      "/assets/..%2fspar.css",
      "/assets/%2e%2e%2fspar.css",
      "/assets/..%5cspar.css",
      "/assets/fixture-mark.png/",
      "/assets//fixture-mark.png",
      "/assets/fixture-mark.png%00.css",
      "/assets/plugins/charts.js",
      "/assets/Assets/fixture-mark.png",
    ]) {
      assert.equal((await rawGet(port, path)).status, 404, path);
    }
    // A path that climbs out is the page's own file or nothing, never an asset's name read as a path.
    const climbed = await rawGet(port, "/assets/../../../../etc/passwd");
    assert.equal(climbed.status, 404);
  });
});

/** What the server tells a raw WebSocket client first, once it has upgraded, as text. */
function rawUpgrade(port: number, headerLines: string[]): Promise<string> {
  return new Promise((resolve, reject) => {
    const socket = connect(port, "127.0.0.1");
    let received = Buffer.alloc(0);
    const timer = setTimeout(() => {
      socket.destroy();
      reject(new Error(`no answer: ${received.toString("latin1")}`));
    }, 5000);
    socket.on("connect", () => {
      socket.write(
        [
          "GET /session HTTP/1.1",
          `Host: 127.0.0.1:${port}`,
          `Origin: http://127.0.0.1:${port}`,
          "Upgrade: websocket",
          "Connection: Upgrade",
          "Sec-WebSocket-Version: 13",
          "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
          "Cookie: fixture-user=ada",
          ...headerLines,
          "",
          "",
        ].join("\r\n"),
      );
    });
    socket.on("data", (chunk: Buffer) => {
      received = Buffer.concat([received, chunk]);
      const text = received.toString("latin1");
      // The session's token, or the refusal, is the first text message.
      if (text.includes('"session"') || text.includes('"refused"')) {
        clearTimeout(timer);
        socket.destroy();
        resolve(text);
      }
    });
    socket.on("error", reject);
  });
}

describe("the client's address behind a trusted proxy", () => {
  let trusting = 0;
  let notTrusting = 0;
  let forwarded = 0;
  let requiring = 0;
  before(async () => {
    // Every test client connects from 127.0.0.1, so a server that trusts it treats the client
    // as the proxy, and the headers it sends as what a proxy wrote.
    ({ port: trusting } = await startServer(["--trusted-proxy", "127.0.0.1", "--trusted-proxy", "::1"]));
    ({ port: notTrusting } = await startServer(["--trusted-proxy", "10.0.0.0/8"]));
    ({ port: forwarded } = await startServer(["--trusted-proxy", "127.0.0.1", "--forwarded-header", "Forwarded"]));
    ({ port: requiring } = await startServer(["--trusted-proxy", "127.0.0.1", "--require-address", "203.0.113.7"]));
  });

  test("without a proxy header, the address is the connection's", async () => {
    const ada = await signIn(trusting, "ada");
    await ada.shows("Address 127.0.0.1");
    await ada.close();
  });

  test("a trusted proxy's header is the client's address", async () => {
    const ada = await signIn(trusting, "ada", { headers: { "X-Forwarded-For": "203.0.113.7" } });
    await ada.shows("Address 203.0.113.7");
    await ada.close();
    const v6 = await signIn(trusting, "ada", { headers: { "X-Forwarded-For": "[2001:DB8::7]:5000" } });
    await v6.shows("Address 2001:db8::7");
    await v6.close();
  });

  test("a header from anyone else is ignored", async () => {
    const ada = await signIn(notTrusting, "ada", { headers: { "X-Forwarded-For": "203.0.113.7" } });
    await ada.shows("Address 127.0.0.1");
    await ada.close();
  });

  test("a client can't write the left of the chain", async () => {
    const ada = await signIn(trusting, "ada", { headers: { "X-Forwarded-For": "198.51.100.1, 203.0.113.7" } });
    await ada.shows("Address 203.0.113.7");
    await ada.close();
  });

  test("only the configured header is read", async () => {
    const xff = await signIn(forwarded, "ada", { headers: { "X-Forwarded-For": "198.51.100.1" } });
    await xff.shows("Address 127.0.0.1");
    await xff.close();
    const both = await signIn(forwarded, "ada", {
      headers: { "X-Forwarded-For": "198.51.100.1", Forwarded: "for=203.0.113.7;proto=https" },
    });
    await both.shows("Address 203.0.113.7");
    await both.close();
    const other = await signIn(trusting, "ada", { headers: { Forwarded: "for=198.51.100.1" } });
    await other.shows("Address 127.0.0.1");
    await other.close();
  });

  test("a page sees its address change when it comes back from another one", async () => {
    const ada = await signIn(trusting, "ada", { headers: { "X-Forwarded-For": "203.0.113.7" } });
    await ada.shows("Address 203.0.113.7");
    // The page's first frame is followed by a second, which names the frontmost window. Counting
    // before it arrives would leave it to be replayed.
    await ada.shows("Frontmost: Main");
    const frames = ada.frames;
    await ada.close(4000);

    // From the same address, nothing changes, so nothing is sent.
    const same = new Client(trusting, {
      user: "ada",
      query: `?session=${ada.token}&received=${frames}`,
      headers: { "X-Forwarded-For": "203.0.113.7" },
    });
    await same.until(() => same.controls.some((control) => "resume" in control), "the resume");
    await new Promise((resolve) => setTimeout(resolve, 400));
    assert.equal(same.frames, 0);
    await same.close(4000);

    // From another, the next frame shows it, with no click.
    const moved = new Client(trusting, {
      user: "ada",
      query: `?session=${ada.token}&received=${frames}`,
      headers: { "X-Forwarded-For": "198.51.100.2" },
    });
    await moved.shows("Address 198.51.100.2");
    await moved.close();
  });

  test("the authentication hook sees the same address", async () => {
    const admitted = await signIn(requiring, "ada", { headers: { "X-Forwarded-For": "203.0.113.7" } });
    await admitted.shows("Address 203.0.113.7");
    for (const headers of [{ "X-Forwarded-For": "198.51.100.1" }, {}, { "X-Forwarded-For": "garbage" }]) {
      const refused = new Client(requiring, { user: "ada", headers });
      await refused.hello();
      assert.equal(await refused.refusal(), "You're not signed in.", JSON.stringify(headers));
    }
    // A reconnect is checked too, with its own address.
    await admitted.close(4000);
    const moved = new Client(requiring, {
      user: "ada",
      query: `?session=${admitted.token}&received=${admitted.frames}`,
      headers: { "X-Forwarded-For": "198.51.100.1" },
    });
    assert.equal(await moved.refusal(), "You're not signed in.");
  });

  test("hostile headers don't disturb the session", async () => {
    const hostile = [
      "garbage",
      "unknown",
      ",,,,",
      "203.0.113.7:99999",
      "1.2.3.4%eth0",
      "x".repeat(8000),
      "9.9.9.9, ".repeat(1000) + "not-an-address",
      Array.from({ length: 200 }, (_, index) => String.fromCharCode(33 + (index % 90))).join(""),
      "[::1",
    ];
    for (const value of hostile) {
      const ada = await signIn(trusting, "ada", { headers: { "X-Forwarded-For": value } });
      await ada.shows("Address 127.0.0.1");
      ada.click("Count");
      await ada.shows("Count 1");
      await ada.close();
    }
  });

  test("lines of the header are one chain, in order", async () => {
    // The hook refuses any address but 203.0.113.7: the first request's last line names it,
    // the second's doesn't.
    const admitted = await rawUpgrade(requiring, ["X-Forwarded-For: 198.51.100.1", "X-Forwarded-For: 203.0.113.7"]);
    assert.ok(admitted.includes('"session"'), admitted);
    const refused = await rawUpgrade(requiring, ["X-Forwarded-For: 203.0.113.7", "X-Forwarded-For: 198.51.100.1"]);
    assert.ok(refused.includes('"refused"'), refused);
  });
});

describe("a server's trusted proxies are checked when it starts", () => {
  test("an entry that isn't an address or a range, or that covers every address, stops it", async () => {
    for (const entry of ["localhost", "10.0.0.0/33", "0.0.0.0/0", "::/0"]) {
      await assert.rejects(
        startServer(["--trusted-proxy", entry]),
        (error: Error) => error.message.includes("trustedProxies entry") && error.message.includes("(1)"),
        entry,
      );
    }
  });
});

describe("settings a session keeps with AppStorage", () => {
  /** A fresh settings folder for a server, inside a folder of the test's own. */
  function settingsFolder(): { root: string; folder: string } {
    const root = mkdtempSync(join(tmpdir(), "spar-settings-"));
    return { root, folder: join(root, "settings") };
  }

  test("a signed-in user has their own settings, which outlast their session and no one else sees", async () => {
    const { root, folder } = settingsFolder();
    try {
      const { port } = await startServer(["--settings-directory", folder]);
      const ada = await signIn(port, "ada");
      await ada.shows("Remembered nothing");
      ada.click("Remember apple");
      await ada.shows("Remembered apple");
      await ada.close();

      const grace = await signIn(port, "grace");
      await grace.shows("Remembered nothing");
      grace.click("Remember pear");
      await grace.shows("Remembered pear");
      await grace.close();

      // Their next sessions, as on another device: each has its own word.
      const adaAgain = await signIn(port, "ada");
      await adaAgain.shows("Remembered apple");
      await adaAgain.close();
      const graceAgain = await signIn(port, "grace");
      await graceAgain.shows("Remembered pear");
      await graceAgain.close();
      assert.deepEqual(readdirSync(folder).sort(), ["user-ada.json", "user-grace.json"]);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("a user's settings outlast the server", async () => {
    const { root, folder } = settingsFolder();
    try {
      const first = await startServer(["--settings-directory", folder]);
      const ada = await signIn(first.port, "ada");
      ada.click("Remember pear");
      await ada.shows("Remembered pear");
      await ada.close();
      first.process.kill();

      const second = await startServer(["--settings-directory", folder]);
      const again = await signIn(second.port, "ada");
      await again.shows("Remembered pear");
      await again.close();
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("anonymous users keep nothing, and share nothing, though the server has a folder", async () => {
    const { root, folder } = settingsFolder();
    try {
      const { port } = await startServer(["--open", "--settings-directory", folder]);
      const first = new Client(port);
      await first.hello();
      await first.shows("Remembered nothing");
      first.click("Remember apple");
      await first.shows("Remembered apple");
      // Someone else anonymous, while the first is still here.
      const second = new Client(port);
      await second.hello();
      await second.shows("Remembered nothing");
      await first.close();
      await second.close();
      const later = new Client(port);
      await later.hello();
      await later.shows("Remembered nothing");
      await later.close();
      assert.equal(existsSync(folder), false);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("without a folder, a signed-in user's settings last only as long as their session", async () => {
    const { port } = await startServer();
    const ada = await signIn(port, "ada");
    ada.click("Remember apple");
    await ada.shows("Remembered apple");
    await ada.close();
    const again = await signIn(port, "ada");
    await again.shows("Remembered nothing");
    await again.close();
  });

  test("no user id can name a file outside the folder", async () => {
    const { root, folder } = settingsFolder();
    try {
      const { port } = await startServer(["--settings-directory", folder]);
      for (const id of ["../escape", "x/../../escape", "..", "a%2f..%2f..%2fb", "a.json"]) {
        const client = new Client(port, { user: id });
        await client.hello();
        await client.shows("Remembered nothing");
        client.click("Remember apple");
        await client.shows("Remembered apple");
        await client.close();
      }
      assert.deepEqual(readdirSync(root), ["settings"]);
      const names = readdirSync(folder);
      assert.equal(names.length, 5);
      for (const name of names) {
        assert.match(name, /^user-[a-z0-9_%A-F-]+\.json$/);
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });
});

// MARK: The app's own HTTP routes

/** A reply to a raw request, with every `Set-Cookie` apart. */
interface Reply {
  status: number;
  headers: Record<string, string>;
  cookies: string[];
  body: Buffer;
  text: string;
}

/** What a raw exchange read, and whether the server closes the connection. */
interface Exchange {
  replies: Reply[];
  /** Whether the server closes the connection within `milliseconds`. */
  closes(milliseconds: number): Promise<boolean>;
  socket: Socket;
}

const sockets: Socket[] = [];
after(() => {
  for (const socket of sockets) {
    socket.destroy();
  }
});

/** Reads one reply from the front of `buffer`, once it's all there. */
function readReply(buffer: Buffer, hasBody: boolean): { reply: Reply; length: number } | undefined {
  const end = buffer.indexOf("\r\n\r\n");
  if (end < 0) {
    return undefined;
  }
  const lines = buffer.subarray(0, end).toString("latin1").split("\r\n");
  const status = Number(/^HTTP\/1\.[01] (\d+)/.exec(lines[0] ?? "")?.[1]);
  const headers: Record<string, string> = {};
  const cookies: string[] = [];
  for (const line of lines.slice(1)) {
    const colon = line.indexOf(":");
    const name = line.slice(0, colon).toLowerCase();
    const value = line.slice(colon + 1).trim();
    if (name === "set-cookie") {
      cookies.push(value);
    }
    headers[name] = value;
  }
  const length = hasBody && status !== 304 && status !== 204 ? Number(headers["content-length"] ?? 0) : 0;
  if (buffer.length < end + 4 + length) {
    return undefined;
  }
  const body = buffer.subarray(end + 4, end + 4 + length);
  return { reply: { status, headers, cookies, body, text: body.toString("utf8") }, length: end + 4 + length };
}

/**
 * Writes `parts` to a server as they are, a pause apart, and reads `count` replies. The path in a
 * request line stays exactly as written, which `fetch` would normalize.
 */
function exchange(
  port: number,
  parts: (string | Buffer)[],
  options: { count?: number; pause?: number; head?: boolean } = {},
): Promise<Exchange> {
  return new Promise((resolve, reject) => {
    const socket = connect(port, "127.0.0.1");
    sockets.push(socket);
    let received: Buffer = Buffer.alloc(0);
    const replies: Reply[] = [];
    let closed = false;
    const closedEvent = new Promise<void>((done) =>
      socket.on("close", () => {
        closed = true;
        done();
      }),
    );
    const finish = (): void => {
      clearTimeout(timer);
      resolve({
        replies,
        socket,
        closes: async (milliseconds) =>
          closed ||
          (await Promise.race([closedEvent.then(() => true), new Promise<boolean>((r) => setTimeout(() => r(false), milliseconds))])),
      });
    };
    const timer = setTimeout(() => reject(new Error(`no reply: ${received.toString("latin1")}`)), 10000);
    socket.on("data", (chunk: Buffer) => {
      received = Buffer.concat([received, chunk]);
      for (;;) {
        const next = readReply(received, options.head !== true);
        if (next === undefined) {
          break;
        }
        replies.push(next.reply);
        received = received.subarray(next.length);
      }
      if (replies.length >= (options.count ?? 1)) {
        finish();
      }
    });
    socket.on("close", () => {
      if (replies.length > 0) {
        finish();
      } else {
        clearTimeout(timer);
        reject(new Error(`closed without a reply: ${received.toString("latin1")}`));
      }
    });
    socket.on("error", () => {});
    socket.on("connect", () => {
      void (async () => {
        for (const part of parts) {
          socket.write(part);
          if (options.pause !== undefined) {
            await new Promise((r) => setTimeout(r, options.pause));
          }
        }
      })();
    });
  });
}

interface RequestOptions {
  headers?: Record<string, string>;
  body?: string | Buffer;
  /** A same-origin `Origin` header, as a browser sends for a `POST`. */
  sameOrigin?: boolean;
}

/** The text of a request, with a `Host` header for the server: its head, and its body if any. */
function requestText(port: number, method: string, path: string, options: RequestOptions = {}): string[] {
  const headers: Record<string, string> = { Host: `127.0.0.1:${port}`, ...options.headers };
  if (options.sameOrigin === true) {
    headers["Origin"] = `http://127.0.0.1:${port}`;
  }
  if (options.body !== undefined && headers["Content-Length"] === undefined && headers["Transfer-Encoding"] === undefined) {
    headers["Content-Length"] = String(Buffer.byteLength(options.body));
  }
  const head = [`${method} ${path} HTTP/1.1`, ...Object.entries(headers).map(([name, value]) => `${name}: ${value}`), "", ""];
  return [head.join("\r\n"), ...(options.body === undefined ? [] : [options.body.toString("latin1")])];
}

/** One request and its reply, on a connection the server may keep open. */
async function send(port: number, method: string, path: string, options: RequestOptions = {}): Promise<Reply> {
  const { replies } = await exchange(port, requestText(port, method, path, options), { head: method === "HEAD" });
  const reply = replies[0];
  assert.ok(reply, `${method} ${path} had no reply`);
  return reply;
}

function json(reply: Reply): Record<string, unknown> {
  return JSON.parse(reply.text) as Record<string, unknown>;
}

const defaultPolicy = "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'";

/** A folder of static files, with links in and out of it, and a secret beside it. */
function staticFolder(): { root: string; folder: string; big: Buffer } {
  const root = mkdtempSync(join(tmpdir(), "spar-routes-"));
  const folder = join(root, "site");
  mkdirSync(join(folder, "sub", "deeper"), { recursive: true });
  mkdirSync(join(root, "outside"));
  writeFileSync(join(root, "secret.txt"), "TOP-SECRET");
  writeFileSync(join(root, "outside", "leak.json"), '{"leak":true}');
  writeFileSync(join(folder, "index.html"), "<!doctype html><script src=/static/app.js></script>");
  writeFileSync(join(folder, "app.js"), "console.log('app');\n");
  writeFileSync(join(folder, "swap.js"), "console.log('swap');\n");
  writeFileSync(join(folder, "gone.js"), "console.log('gone');\n");
  writeFileSync(join(folder, ".hidden"), "hidden");
  writeFileSync(join(folder, "sp ace.txt"), "space");
  writeFileSync(join(folder, "sub", "deep.json"), '{"deep":true}');
  writeFileSync(join(folder, "sub", "deeper", "x.css"), "body{}");
  writeFileSync(join(folder, "data.bin"), "unknown type");
  symlinkSync("app.js", join(folder, "link-in.js"));
  symlinkSync(join(root, "secret.txt"), join(folder, "link-out.txt"));
  symlinkSync("sub", join(folder, "linkdir"));
  symlinkSync(join(root, "outside"), join(folder, "outdir"));
  symlinkSync("../..", join(folder, "sub", "deeper", "up"));
  const big = Buffer.alloc(24 << 20);
  for (let index = 0; index < big.length; index += 1) {
    big[index] = (index * 31 + (index >> 8)) & 0xff;
  }
  writeFileSync(join(folder, "big.bin"), big);
  return { root, folder, big };
}

describe("the app's routes on a server", () => {
  const files = staticFolder();
  let port = 0;
  let log = (): string => "";
  before(async () => {
    ({ port, log } = await startServer([
      "--routes",
      "--route-body-limit",
      "100",
      "--allowed-origin",
      "https://app.example",
      "--static-folder",
      files.folder,
    ]));
  });
  after(() => rmSync(files.root, { recursive: true, force: true }));

  async function calls(): Promise<{ handled: number; authenticated: number }> {
    return json(await send(port, "GET", "/api/calls")) as unknown as { handled: number; authenticated: number };
  }

  test("a GET carries its cookies, query and address in, and the server's headers out", async () => {
    const reply = await send(port, "GET", "/api/echo?a=1&b=x%20y", {
      headers: { Cookie: "theme=dark; k=v", "X-Marker": "m1" },
    });
    assert.equal(reply.status, 200);
    const echo = json(reply);
    assert.equal(echo["method"], "get");
    assert.equal(echo["path"], "/api/echo");
    assert.deepEqual(echo["query"], { a: "1", b: "x y" });
    assert.deepEqual(echo["cookies"], { theme: "dark", k: "v" });
    assert.equal(echo["marker"], "m1");
    assert.equal(echo["remote"], "127.0.0.1");
    assert.equal(echo["peer"], "127.0.0.1");
    assert.equal(echo["uri"], "/api/echo?a=1&b=x%20y");
    assert.equal(reply.headers["content-type"], "application/json");
    assert.equal(reply.headers["cache-control"], "no-store");
    assert.equal(reply.headers["x-content-type-options"], "nosniff");
    assert.equal(reply.headers["referrer-policy"], "no-referrer");
    assert.equal(reply.headers["content-security-policy"], defaultPolicy);
  });

  test("a POST's body reaches the handler, up to the limit", async () => {
    const body = "x".repeat(100);
    const reply = await send(port, "POST", "/api/echo", { body, sameOrigin: true });
    assert.equal(reply.status, 200);
    assert.equal(json(reply)["body"], body);
  });

  test("a sign-in sets a __Host- cookie and an HttpOnly Secure SameSite=Lax one, and a sign-out removes it", async () => {
    const reply = await send(port, "POST", "/api/sign-in", { sameOrigin: true, body: "" });
    assert.equal(reply.status, 200);
    assert.deepEqual(reply.cookies, [
      "__Host-session=abc123; Path=/; Max-Age=3600; Secure; HttpOnly; SameSite=Lax",
      "plain=1; Path=/api; Secure; HttpOnly; SameSite=Lax",
    ]);
    const out = await send(port, "POST", "/api/sign-out", { sameOrigin: true, body: "" });
    assert.deepEqual(out.cookies, ["__Host-session=; Path=/; Max-Age=0; Secure; HttpOnly; SameSite=Lax"]);
  });

  test("a body over the limit is a 413 and the connection closes, for Content-Length and chunked", async () => {
    // The head alone says it: the body is never read.
    const declared = await exchange(
      port,
      requestText(port, "POST", "/api/echo", { sameOrigin: true, headers: { "Content-Length": "101" } }),
    );
    assert.equal(declared.replies[0]?.status, 413);
    assert.equal(await declared.closes(2000), true);
    // Chunked: counted as it arrives, and answered at the first byte over.
    const chunk = (text: string): string => `${text.length.toString(16)}\r\n${text}\r\n`;
    const chunked = await exchange(
      port,
      [
        ...requestText(port, "POST", "/api/echo", { sameOrigin: true, headers: { "Transfer-Encoding": "chunked" } }),
        chunk("a".repeat(60)),
        chunk("b".repeat(60)),
      ],
      { pause: 100 },
    );
    assert.equal(chunked.replies[0]?.status, 413);
    assert.equal(await chunked.closes(2000), true);
    // Within the limit, chunked works.
    const fine = await exchange(port, [
      ...requestText(port, "POST", "/api/echo", { sameOrigin: true, headers: { "Transfer-Encoding": "chunked" } }),
      chunk("a".repeat(60)),
      "0\r\n\r\n",
    ]);
    assert.equal(fine.replies[0]?.status, 200);
    assert.equal(json(fine.replies[0] as Reply)["body"], "a".repeat(60));
  });

  test("a cross-origin POST is a 403 that never reaches the handler; a same-origin one, or an allowed one, is not", async () => {
    const handledBefore = (await calls()).handled;
    for (const origin of ["https://evil.example", "null", "http://127.0.0.1:1", "https://app.example.evil.example"]) {
      const refused = await send(port, "POST", "/api/echo", { headers: { Origin: origin }, body: "hi" });
      assert.equal(refused.status, 403, origin);
      assert.equal(refused.body.length, 0);
    }
    assert.equal((await calls()).handled, handledBefore, "the handler ran for a refused request");
    for (const origin of [`http://127.0.0.1:${port}`, "https://app.example"]) {
      const admitted = await send(port, "POST", "/api/echo", { headers: { Origin: origin }, body: "hi" });
      assert.equal(admitted.status, 200, origin);
    }
    // No Origin is a client that isn't a browser; a GET is never checked; a route can opt out.
    assert.equal((await send(port, "POST", "/api/echo", { body: "hi" })).status, 200);
    assert.equal((await send(port, "GET", "/api/echo", { headers: { Origin: "https://evil.example" } })).status, 200);
    assert.equal(
      (await send(port, "POST", "/api/unchecked", { headers: { Origin: "https://evil.example" }, body: "hi" })).status,
      200,
    );
    assert.equal((await calls()).handled, handledBefore + 5);
  });

  test("a body sent with a refusal isn't read: the answer comes first and the connection closes", async () => {
    const refused = await exchange(
      port,
      requestText(port, "POST", "/api/echo", { headers: { Origin: "https://evil.example" }, body: "x".repeat(50) }),
    );
    assert.equal(refused.replies[0]?.status, 403);
    assert.equal(await refused.closes(2000), true);
  });

  test("a path with an encoded separator, a dot segment, an empty segment or a trailing slash matches no route", async () => {
    for (const path of [
      "/api/echo/",
      "/api/echo%2f",
      "/api/%2e%2e/echo",
      "/api/./echo",
      "//api/echo",
      "/api//echo",
      "/api/ec%68o",
      "/api/echo%00",
      "/api\\echo",
      "/api/echo#x",
      "/api/filesystem",
      "/api/files/",
      "/api/files/a//b",
      "/api/files/..%2fx",
      "/api/files/%2E%2E/x",
      "/api/files/%2e%2e",
      "/api/files/%5c",
      "/api/files/%5C",
      "/api/files/%00",
      "/api/files/%2F",
    ]) {
      assert.equal((await send(port, "GET", path)).status, 404, path);
    }
    // An absolute-form target isn't a path a route answers.
    const absolute = await exchange(port, [
      `GET http://127.0.0.1:${port}/api/echo HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\n\r\n`,
    ]);
    assert.equal(absolute.replies[0]?.status, 404);
  });

  test("a prefix route gets the rest of the path, each segment decoded, at segment boundaries", async () => {
    assert.deepEqual(json(await send(port, "GET", "/api/files"))["components"], []);
    const reply = json(await send(port, "GET", "/api/files/a%20b/c.txt/%C3%A9?x=1"));
    assert.deepEqual(reply["components"], ["a b", "c.txt", "é"]);
    assert.equal(reply["path"], "/api/files/a b/c.txt/é");
  });

  test("HEAD of a GET route has no body and the length; OPTIONS and other methods are 405 with Allow", async () => {
    const head = await send(port, "HEAD", "/api/echo");
    assert.equal(head.status, 200);
    assert.equal(head.body.length, 0);
    assert.ok(Number(head.headers["content-length"]) > 10);
    for (const method of ["OPTIONS", "DELETE", "PUT"]) {
      const reply = await send(port, method, "/api/echo");
      assert.equal(reply.status, 405, method);
      assert.equal(reply.headers["allow"], "GET, HEAD, POST");
    }
    // A path no route has is the page's: a GET is a 404, and any other method keeps its 405.
    assert.equal((await send(port, "GET", "/api/nothing")).status, 404);
    for (const path of ["/api/nothing", "/"]) {
      const page = await send(port, "POST", path);
      assert.equal(page.status, 405);
      assert.equal(page.headers["allow"], "GET, HEAD");
    }
  });

  test("a body sent to a GET route is not given to the handler", async () => {
    const reply = await send(port, "GET", "/api/echo", { body: "hello" });
    assert.equal(reply.status, 200);
    assert.equal(json(reply)["body"], "");
  });

  test("a handler that throws is a 500 with a fixed body, and the log holds nothing of the request", async () => {
    const reply = await send(port, "GET", "/api/fail?q=MARKER-query", {
      headers: { Cookie: "c=MARKER-cookie", "X-Marker": "MARKER-header" },
    });
    assert.equal(reply.status, 500);
    assert.equal(reply.text, "Internal Server Error");
    await send(port, "POST", "/api/echo", { body: "MARKER-body", sameOrigin: true });
    await send(port, "GET", "/api/MARKER-path");
    await new Promise((resolve) => setTimeout(resolve, 200));
    assert.match(log(), /\[Spar\] route \/api\/fail failed \(FixtureFailure\)/);
    assert.doesNotMatch(log(), /MARKER/);
  });

  test("a handler's own headers win, the server's own can't be set, and a bad one makes a 500", async () => {
    const policy = await send(port, "GET", "/api/policy");
    assert.equal(policy.status, 200);
    assert.equal(policy.headers["content-security-policy"], "default-src 'self'");
    assert.equal(policy.headers["cache-control"], "max-age=5");
    assert.equal(policy.headers["content-length"], "5");
    assert.equal(policy.headers["content-type"], "text/plain");
    assert.equal(policy.cookies.length, 0);
    assert.equal(policy.text, "hello");
    const bad = await send(port, "GET", "/api/bad-header");
    assert.equal(bad.status, 500);
    assert.equal(bad.headers["x-evil"], undefined);
    assert.equal(bad.cookies.length, 0);
    assert.equal(bad.text, "Internal Server Error");
    assert.equal((await send(port, "GET", "/api/untyped")).headers["content-type"], "application/octet-stream");
  });

  test("the authentication hook doesn't run for a route, and a client with no session reaches one", async () => {
    const { authenticated } = await calls();
    await send(port, "GET", "/api/echo");
    await send(port, "POST", "/api/sign-in", { sameOrigin: true, body: "" });
    await send(port, "GET", "/static/app.js");
    assert.equal((await calls()).authenticated, authenticated);
  });

  test("a session still opens and works while routes are registered", async () => {
    const ada = await signIn(port, "ada");
    ada.click("Count");
    await ada.shows("Count 1");
    await ada.close();
    assert.ok((await calls()).authenticated > 0);
  });

  test("requests pipelined on one connection are answered in order", async () => {
    const text = [
      ...requestText(port, "GET", "/api/echo?n=1"),
      ...requestText(port, "POST", "/api/echo?n=2", { sameOrigin: true, body: "two" }),
      ...requestText(port, "GET", "/api/echo?n=3"),
    ].join("");
    const { replies } = await exchange(port, [text], { count: 3 });
    assert.deepEqual(
      replies.map((reply) => (json(reply)["query"] as Record<string, string>)["n"]),
      ["1", "2", "3"],
    );
  });

  // MARK: The static folder

  test("the static folder serves its plain files, with their types and the folder's policy", async () => {
    const app = await send(port, "GET", "/static/app.js");
    assert.equal(app.status, 200);
    assert.equal(app.text, "console.log('app');\n");
    assert.equal(app.headers["content-type"], "text/javascript; charset=utf-8");
    assert.equal(app.headers["x-content-type-options"], "nosniff");
    assert.equal(app.headers["cache-control"], "no-cache");
    assert.equal(
      app.headers["content-security-policy"],
      "default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'",
    );
    assert.match(app.headers["etag"] ?? "", /^W\/"[0-9a-f]+-[0-9a-f]+-[0-9a-f]+-[0-9a-f]+"$/);
    assert.equal((await send(port, "GET", "/static/sub/deep.json")).headers["content-type"], "application/json");
    assert.equal((await send(port, "GET", "/static/sub/deeper/x.css")).text, "body{}");
    assert.equal((await send(port, "GET", "/static/data.bin")).headers["content-type"], "application/octet-stream");
  });

  test("a link that stays inside the folder is served, to a file or a folder", async () => {
    assert.equal((await send(port, "GET", "/static/link-in.js")).text, "console.log('app');\n");
    assert.equal((await send(port, "GET", "/static/linkdir/deep.json")).status, 200);
  });

  test("the index serves the prefix, with and without a slash", async () => {
    for (const path of ["/static", "/static/"]) {
      const reply = await send(port, "GET", path);
      assert.equal(reply.status, 200, path);
      assert.equal(reply.headers["content-type"], "text/html; charset=utf-8");
      assert.match(reply.text, /<script src=\/static\/app\.js>/);
    }
  });

  test("the static folder refuses traversal, encoded separators, dotfiles, links out and anything not there", async () => {
    for (const path of [
      "/static/../app.js",
      "/static/..%2fapp.js",
      "/static/%2e%2e%2fapp.js",
      "/static/%2E%2E/app.js",
      "/static/./app.js",
      "/static/sub/../app.js",
      "/static/sub%2fdeep.json",
      "/static/sub%5cdeep.json",
      "/static/app.js%00.css",
      "/static/app.js%00",
      "/static/app.js/",
      "/static//app.js",
      "/static/sub//deep.json",
      "/static/.hidden",
      "/static/sp%20ace.txt",
      "/static/sp+ace.txt",
      "/static/link-out.txt",
      "/static/outdir/leak.json",
      "/static/sub/deeper/up/app.js",
      "/static/sub/deeper/up/site/app.js",
      "/static/sub",
      "/static/sub/",
      "/static/sub/deeper",
      "/static/missing.js",
      "/static/App.js",
      "/static/..",
      "/static/%2e%2e",
      "/staticx/app.js",
    ]) {
      const reply = await send(port, "GET", path);
      assert.equal(reply.status, 404, path);
      assert.doesNotMatch(reply.text, /TOP-SECRET|leak/, path);
    }
  });

  test("a file swapped for a link, or removed, after the folder was listed is not served", async () => {
    assert.equal((await send(port, "GET", "/static/swap.js")).status, 200);
    unlinkSync(join(files.folder, "swap.js"));
    symlinkSync(join(files.root, "secret.txt"), join(files.folder, "swap.js"));
    const swapped = await send(port, "GET", "/static/swap.js");
    assert.equal(swapped.status, 404);
    assert.doesNotMatch(swapped.text, /TOP-SECRET/);
    unlinkSync(join(files.folder, "gone.js"));
    assert.equal((await send(port, "GET", "/static/gone.js")).status, 404);
  });

  test("a file of any size is streamed whole", async () => {
    const reply = await exchange(port, requestText(port, "GET", "/static/big.bin"));
    const big = reply.replies[0] as Reply;
    assert.equal(big.status, 200);
    assert.equal(big.body.length, files.big.length);
    assert.equal(
      createHash("sha256").update(big.body).digest("hex"),
      createHash("sha256").update(files.big).digest("hex"),
    );
  });

  test("a client that stops reading a large file leaves the server serving others", async () => {
    const slow = connect(port, "127.0.0.1");
    sockets.push(slow);
    slow.pause();
    slow.write(requestText(port, "GET", "/static/big.bin").join(""));
    await new Promise((resolve) => setTimeout(resolve, 300));
    assert.equal((await send(port, "GET", "/static/app.js")).status, 200);
    slow.destroy();
    assert.equal((await send(port, "GET", "/static/app.js")).status, 200);
  });

  test("an unchanged file answers 304 to its ETag, and a changed one is sent again", async () => {
    const first = await send(port, "GET", "/static/app.js");
    const etag = first.headers["etag"] ?? "";
    const same = await send(port, "GET", "/static/app.js", { headers: { "If-None-Match": etag } });
    assert.equal(same.status, 304);
    assert.equal(same.body.length, 0);
    assert.equal(same.headers["etag"], etag);
    assert.equal(same.headers["cache-control"], "no-cache");
    assert.equal((await send(port, "GET", "/static/app.js", { headers: { "If-None-Match": `"other", ${etag}` } })).status, 304);
    assert.equal((await send(port, "GET", "/static/app.js", { headers: { "If-None-Match": '"other"' } })).status, 200);
    writeFileSync(join(files.folder, "app.js"), "console.log('changed, and longer');\n");
    const changed = await send(port, "GET", "/static/app.js", { headers: { "If-None-Match": etag } });
    assert.equal(changed.status, 200);
    assert.match(changed.text, /changed/);
    assert.notEqual(changed.headers["etag"], etag);
  });

  test("HEAD has the headers and no body, other methods are 405, and a Range gets the whole file", async () => {
    const head = await send(port, "HEAD", "/static/sub/deep.json");
    assert.equal(head.status, 200);
    assert.equal(head.headers["content-length"], "13");
    assert.equal(head.body.length, 0);
    const post = await send(port, "POST", "/static/app.js", { sameOrigin: true, body: "x" });
    assert.equal(post.status, 405);
    assert.equal(post.headers["allow"], "GET, HEAD");
    const range = await send(port, "GET", "/static/sub/deep.json", { headers: { Range: "bytes=0-3" } });
    assert.equal(range.status, 200);
    assert.equal(range.text, '{"deep":true}');
  });
});

describe("what a server with routes refuses to start with", () => {
  const refused: [string[], RegExp][] = [
    [["--bad-route", "/session"], /route "\/session" overlaps the server's own \/session/],
    [["--bad-route", "/session/x"], /route "\/session\/x" overlaps the server's own \/session/],
    [["--bad-route-prefix", "/session"], /overlaps the server's own \/session/],
    [["--bad-route", "/assets/x"], /route "\/assets\/x" overlaps the server's own \/assets/],
    [["--bad-route-prefix", "/assets"], /overlaps the server's own \/assets/],
    [["--bad-route", "/spar/sign-in"], /route "\/spar\/sign-in" overlaps the server's own \/spar\/sign-in/],
    [["--bad-route-prefix", "/spar"], /overlaps the server's own \/spar\/sign-in/],
    [["--bad-route", "/plugins.json"], /route "\/plugins\.json" overlaps the server's own \/plugins\.json/],
    [["--bad-route", "/plugins/x.js"], /overlaps the server's own \/plugins/],
    [["--bad-route", "/spar-server.js"], /route "\/spar-server\.js" overlaps the server's own \/spar-server\.js/],
    [["--bad-route", "/spar.css"], /overlaps the server's own \/spar\.css/],
    [["--bad-route", "/twice", "--bad-route", "/twice"], /routes "\/twice" and "\/twice" overlap/],
    [["--bad-route-prefix", "/over", "--bad-route", "/over/under"], /routes "\/over\/under" and "\/over" overlap/],
    [["--bad-route-prefix", "/a", "--bad-route-prefix", "/a/b"], /routes "\/a" and "\/a\/b" overlap/],
    [["--bad-route", "/"], /route "\/" is not a valid path/],
    [["--bad-route-prefix", "/"], /route "\/" is not a valid path/],
    [["--bad-route", "/trailing/"], /is not a valid path/],
    [["--bad-route", "no-slash"], /is not a valid path/],
    [["--bad-route", "/a/../b"], /is not a valid path/],
    [["--bad-route", "/a/./b"], /is not a valid path/],
    [["--bad-route", "/a//b"], /is not a valid path/],
    [["--bad-route", "/a%2fb"], /is not a valid path/],
    [["--bad-route", "/sp ace"], /is not a valid path/],
  ];
  for (const [args, message] of refused) {
    test(`${args.join(" ")} stops the server at startup`, async () => {
      await assert.rejects(startServer(["--open", ...args]), message);
    });
  }

  test("a static folder whose prefix shadows /assets or /session does too, and so does a folder that isn't one", async () => {
    const { root, folder } = staticFolder();
    try {
      await assert.rejects(
        startServer(["--open", "--static-folder", folder, "--static-at", "/assets"]),
        /overlaps the server's own \/assets/,
      );
      await assert.rejects(
        startServer(["--open", "--static-folder", folder, "--static-at", "/session"]),
        /overlaps the server's own \/session/,
      );
      await assert.rejects(startServer(["--open", "--static-folder", join(root, "nothing")]), /isn't a folder/);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("a route elsewhere starts", async () => {
    const { port } = await startServer(["--open", "--bad-route", "/elsewhere"]);
    assert.equal((await send(port, "GET", "/elsewhere")).text, "bad");
  });
});

describe("routes and the desktop secret", () => {
  const files = staticFolder();
  let port = 0;
  before(async () => {
    ({ port } = await startServer(["--open", "--routes", "--desktop-secret", "s3cret", "--static-folder", files.folder]));
  });
  after(() => rmSync(files.root, { recursive: true, force: true }));

  test("a route needs the secret's cookie by default, before its body is read", async () => {
    assert.equal((await send(port, "GET", "/api/echo")).status, 403);
    assert.equal((await send(port, "GET", "/api/echo", { headers: { Cookie: "spar-desktop=wrong" } })).status, 403);
    assert.equal((await send(port, "GET", "/api/echo", { headers: { Cookie: "x=1; spar-desktop=s3cret" } })).status, 200);
    const refused = await exchange(
      port,
      requestText(port, "POST", "/api/echo", { sameOrigin: true, body: "x".repeat(50) }),
    );
    assert.equal(refused.replies[0]?.status, 403);
    assert.equal(await refused.closes(2000), true);
  });

  test("a route that opts out, and the page itself, don't need it", async () => {
    assert.equal((await send(port, "GET", "/api/open")).text, "open");
    assert.equal((await send(port, "GET", "/")).status, 200);
  });

  test("the static folder follows the same default", async () => {
    assert.equal((await send(port, "GET", "/static/app.js")).status, 403);
    assert.equal((await send(port, "GET", "/static/app.js", { headers: { Cookie: "spar-desktop=s3cret" } })).status, 200);
  });
});

/** A PKCE verifier and its S256 challenge, as a desktop app makes them. */
function pkce(): { verifier: string; challenge: string } {
  const verifier = randomBytes(32).toString("base64url");
  return { verifier, challenge: createHash("sha256").update(verifier).digest("base64url") };
}

/** What a desktop app's authentication session asks the sign-in page for. */
function signInStart(challenge: string, state = "state-1", redirect = "http://127.0.0.1:5000/spar-callback"): string {
  const query = new URLSearchParams({
    redirect_uri: redirect,
    state,
    code_challenge: challenge,
    code_challenge_method: "S256",
  });
  return `/sign-in?${query.toString()}`;
}

/** The code in the callback a sign-in page sent the user back to. */
function callbackCode(reply: Reply): { code: string; state: string } {
  assert.equal(reply.status, 303);
  const url = new URL(reply.headers["location"] ?? "");
  return { code: url.searchParams.get("code") ?? "", state: url.searchParams.get("state") ?? "" };
}

describe("signing in on a server", () => {
  let port = 0;
  let log = (): string => "";
  before(async () => {
    ({ port, log } = await startServer(["--sign-in"]));
  });

  async function calls(): Promise<Record<string, number>> {
    return json(await send(port, "GET", "/api/calls")) as unknown as Record<string, number>;
  }

  test("the page's own request runs the hook, and sends a client it refuses to the sign-in page", async () => {
    const refused = await send(port, "GET", "/");
    assert.equal(refused.status, 303);
    assert.equal(refused.headers["location"], "/sign-in?return=%2F");
    const withQuery = await send(port, "GET", "/?a=b&c=d");
    assert.equal(withQuery.headers["location"], "/sign-in?return=%2F%3Fa%3Db%26c%3Dd");
    const head = await send(port, "HEAD", "/");
    assert.equal(head.status, 303);
    const admitted = await send(port, "GET", "/", { headers: { Cookie: "fixture-user=ada" } });
    assert.equal(admitted.status, 200);
    assert.match(admitted.headers["content-type"] ?? "", /text\/html/);
  });

  test("only the page is checked, and the hook is told it is for the page", async () => {
    const before = await calls();
    assert.equal((await send(port, "GET", "/spar.css")).status, 200);
    assert.equal((await send(port, "GET", "/plugins.json")).status, 200);
    assert.equal((await send(port, "GET", "/sign-in")).status, 200);
    assert.equal((await calls())["authenticated"], before["authenticated"]);
    await send(port, "GET", "/");
    const after = await calls();
    assert.equal(after["pages"], (before["pages"] ?? 0) + 1);
    assert.equal(after["authenticated"], (before["authenticated"] ?? 0) + 1);
    // A session's connection is the hook's other purpose.
    const client = new Client(port);
    await client.hello();
    await client.refusal();
    const last = await calls();
    assert.equal(last["pages"], after["pages"]);
    assert.equal(last["authenticated"], (after["authenticated"] ?? 0) + 1);
  });

  test("a session refused as not signed in names the sign-in page", async () => {
    const client = new Client(port);
    await client.hello();
    assert.equal(await client.refusal(), "You're not signed in.");
    assert.deepEqual(client.controls.find((control) => "refused" in control), {
      refused: "You're not signed in.",
      signIn: "/sign-in",
    });
  });

  test("a refusal that isn't about signing in doesn't", async () => {
    const client = new Client(port, { user: "ada", origin: "https://evil.example" });
    await client.hello();
    assert.equal(await client.refusal(), "This page can't open a session on this server.");
    assert.deepEqual(client.controls.find((control) => "refused" in control), {
      refused: "This page can't open a session on this server.",
    });
  });

  test("a session ended by its own sign-out names the sign-in page too", async () => {
    const ada = await signIn(port, "ada");
    ada.click("Sign out");
    assert.equal(await ada.refusal(), "You've been signed out.");
    assert.equal(ada.controls.find((control) => "refused" in control)?.["signIn"], "/sign-in");
  });

  test("a session the hook stops admitting, at a reauthentication, names the sign-in page", async () => {
    const folder = mkdtempSync(join(tmpdir(), "spar-server-test-"));
    const signedOut = join(folder, "signed-out");
    writeFileSync(signedOut, "");
    const { port: checking } = await startServer(["--sign-in", "--reauthenticate", "1", "--signed-out", signedOut]);
    const ada = await signIn(checking, "ada");
    writeFileSync(signedOut, "ada\n");
    assert.equal(await ada.refusal(), "You've been signed out.");
    assert.deepEqual(ada.controls.find((control) => "refused" in control), {
      refused: "You've been signed out.",
      signIn: "/sign-in",
    });
    rmSync(folder, { recursive: true, force: true });
  });

  test("a session sends its first window's page, and no other, to a path of the server's own", async () => {
    const ada = new Client(port, { user: "ada" });
    await ada.desktopHello();
    await ada.hello();
    await ada.shows("Signed in as Ada");
    ada.click("Open note 1");
    await ada.until(
      () => ada.controls.some((control) => "openWindow" in ((control["desktop"] as object | undefined) ?? {})),
      "the window to open",
    );
    const note = new Client(port, { user: "ada", query: `?session=${ada.token}&window=2&received=0` });
    await note.until(() => note.controls.some((control) => "resume" in control), "the join");
    await note.desktopHello();
    await note.hello();
    await note.shows("Note 1");

    // A path that isn't on the server's own origin is refused: nothing reaches either page.
    ada.click("Leave for a bad path");
    await new Promise((resolve) => setTimeout(resolve, 400));
    assert.ok(!ada.controls.some((control) => "navigate" in control), "the bad path was sent");
    assert.ok(!note.controls.some((control) => "navigate" in control), "the bad path was sent");

    ada.click("Leave for sign-out");
    await ada.until(() => ada.controls.some((control) => "navigate" in control), "the navigation");
    assert.deepEqual(
      ada.controls.filter((control) => "navigate" in control),
      [{ navigate: "/sign-in/out?from=app" }],
    );
    await new Promise((resolve) => setTimeout(resolve, 300));
    assert.ok(!note.controls.some((control) => "navigate" in control), "the other window was sent");
    await note.close();
    await ada.close();
  });

  test("a server without a sign-in serves the page to everyone and names no page", async () => {
    const { port: plain } = await startServer();
    assert.equal((await send(plain, "GET", "/")).status, 200);
    const client = new Client(plain);
    await client.hello();
    await client.refusal();
    assert.deepEqual(client.controls.find((control) => "refused" in control), { refused: "You're not signed in." });
  });

  test("the sign-in page signs a browser tab in and sends it back to a same-origin return", async () => {
    const back = await send(port, "GET", "/sign-in/browser?return=%2Fa%3Fb%3Dc");
    assert.equal(back.status, 303);
    assert.equal(back.headers["location"], "/a?b=c");
    assert.match(back.cookies[0] ?? "", /^fixture-user=ada;/);
    for (const bad of ["https://evil.example/", "//evil.example", "/\\evil.example", "evil", ""]) {
      const refused = await send(port, "GET", `/sign-in/browser?return=${encodeURIComponent(bad)}`);
      assert.equal(refused.headers["location"], "/", bad);
    }
  });

  test("a code from the sign-in page, with its verifier, signs the window in once", async () => {
    const { verifier, challenge } = pkce();
    const sent = callbackCode(await send(port, "GET", signInStart(challenge, "abc-123")));
    assert.equal(sent.state, "abc-123");
    assert.match(sent.code, /^[0-9a-f]{32}$/);
    const done = await send(port, "GET", `/spar/sign-in?code=${sent.code}&code_verifier=${verifier}`);
    assert.equal(done.status, 303);
    assert.equal(done.headers["location"], "/");
    assert.match(done.cookies[0] ?? "", /^fixture-user=ada;/);
    assert.equal(done.headers["cache-control"], "no-store");
    assert.equal(done.headers["referrer-policy"], "no-referrer");
    // The cookie it set admits the window's page.
    const page = await send(port, "GET", "/", { headers: { Cookie: "fixture-user=ada" } });
    assert.equal(page.status, 200);
  });

  test("a repeated code is refused without calling the app's hook", async () => {
    const { verifier, challenge } = pkce();
    const { code } = callbackCode(await send(port, "GET", signInStart(challenge)));
    const uri = `/spar/sign-in?code=${code}&code_verifier=${verifier}`;
    const first = await send(port, "GET", uri);
    assert.equal(first.status, 303);
    const exchanged = (await calls())["exchanged"];
    for (let attempt = 0; attempt < 3; attempt += 1) {
      const again = await send(port, "GET", uri);
      assert.equal(again.status, 400);
      assert.equal(again.cookies.length, 0);
      assert.match(again.text, /expired or was already used/);
      assert.match(again.text, /href="\/sign-in"/);
    }
    assert.equal((await calls())["exchanged"], exchanged);
  });

  test("a code with the wrong verifier, or none, doesn't sign anyone in", async () => {
    const { challenge } = pkce();
    const wrong = callbackCode(await send(port, "GET", signInStart(challenge)));
    const refused = await send(port, "GET", `/spar/sign-in?code=${wrong.code}&code_verifier=${pkce().verifier}`);
    assert.equal(refused.status, 400);
    assert.equal(refused.cookies.length, 0);
    const none = callbackCode(await send(port, "GET", signInStart(challenge)));
    const without = await send(port, "GET", `/spar/sign-in?code=${none.code}`);
    assert.equal(without.status, 400);
    assert.equal(without.cookies.length, 0);
    assert.equal((await send(port, "GET", "/spar/sign-in")).status, 400);
  });

  test("the sign-in page refuses a redirect that isn't the desktop app's", async () => {
    const { challenge } = pkce();
    for (const redirect of ["https://evil.example/spar-callback", "http://localhost:5000/spar-callback", "http://127.0.0.1:5000/other"]) {
      assert.equal((await send(port, "GET", signInStart(challenge, "s", redirect))).status, 400, redirect);
    }
    const plain = signInStart(challenge).replace("code_challenge_method=S256", "code_challenge_method=plain");
    assert.equal((await send(port, "GET", plain)).status, 400);
  });

  test("a code and its verifier never reach the server's output", async () => {
    const { verifier, challenge } = pkce();
    const { code } = callbackCode(await send(port, "GET", signInStart(challenge, "state-in-log")));
    await send(port, "GET", `/spar/sign-in?code=${code}&code_verifier=${verifier}`);
    await send(port, "GET", `/spar/sign-in?code=${code}&code_verifier=${verifier}`);
    assert.ok(!log().includes(code), "the code was written to the log");
    assert.ok(!log().includes(verifier), "the verifier was written to the log");
    assert.ok(!log().includes("state-in-log"), "the state was written to the log");
  });

  test("the completion route only answers GET", async () => {
    const reply = await send(port, "POST", "/spar/sign-in?code=a", { sameOrigin: true, body: "" });
    assert.equal(reply.status, 405);
  });
});

describe("the completion route and the desktop secret", () => {
  let port = 0;
  before(async () => {
    ({ port } = await startServer(["--sign-in", "--desktop-secret", "s3cret"]));
  });

  test("it needs the secret's cookie, as the app's own window has it", async () => {
    const { verifier, challenge } = pkce();
    // The app's sign-in routes opt out, as the system's browser doesn't have the cookie.
    const { code } = callbackCode(await send(port, "GET", signInStart(challenge)));
    const uri = `/spar/sign-in?code=${code}&code_verifier=${verifier}`;
    assert.equal((await send(port, "GET", uri)).status, 403);
    assert.equal((await send(port, "GET", uri, { headers: { Cookie: "spar-desktop=wrong" } })).status, 403);
    // The code wasn't used up by the refusals.
    const done = await send(port, "GET", uri, { headers: { Cookie: "spar-desktop=s3cret" } });
    assert.equal(done.status, 303);
    assert.match(done.cookies[0] ?? "", /^fixture-user=ada;/);
  });

  test("the page without the secret is sent to the sign-in page", async () => {
    assert.equal((await send(port, "GET", "/")).status, 303);
    const admitted = await send(port, "GET", "/", { headers: { Cookie: "spar-desktop=s3cret; fixture-user=ada" } });
    assert.equal(admitted.status, 200);
  });
});

describe("routes' deadlines and the cap on handlers", () => {
  test("a request whose body never arrives, and a handler that never answers, are a 503", async () => {
    const { port, log } = await startServer(["--open", "--routes", "--route-timeout", "1"]);
    const stalled = await exchange(
      port,
      requestText(port, "POST", "/api/echo", { sameOrigin: true, headers: { "Content-Length": "10" } }),
    );
    assert.equal(stalled.replies[0]?.status, 503);
    assert.equal(await stalled.closes(2000), true);
    const hung = await send(port, "GET", "/api/hang");
    assert.equal(hung.status, 503);
    assert.equal(hung.text, "Service Unavailable");
    assert.equal((await send(port, "GET", "/api/echo")).status, 200);
    assert.match(log(), /\[Spar\] route \/api\/hang timed out/);
  });

  test("a handler over the cap is a 503 until one finishes", async () => {
    const { port } = await startServer(["--open", "--routes", "--route-requests", "1", "--route-timeout", "3"]);
    const first = send(port, "GET", "/api/hang");
    await new Promise((resolve) => setTimeout(resolve, 300));
    assert.equal((await send(port, "GET", "/api/echo")).status, 503);
    assert.equal((await first).status, 503);
    assert.equal((await send(port, "GET", "/api/echo")).status, 200);
  });
});

describe("suspending a session", () => {
  let port = 0;
  let folder = "";
  const signedOut = () => join(folder, "signed-out");
  before(async () => {
    folder = mkdtempSync(join(tmpdir(), "spar-suspend-"));
    writeFileSync(signedOut(), "");
    ({ port } = await startServer(["--lock", "--signed-out", signedOut(), "--reauthenticate", "1"]));
  });
  after(() => rmSync(folder, { recursive: true, force: true }));

  /** A page that can suspend, signed in as `user`, whose first window has rendered. */
  async function page(user: string, options: { desktop?: boolean } = {}): Promise<Client> {
    const client = new Client(port, { user });
    if (options.desktop === true) {
      await client.desktopHello();
    }
    await client.hello({ suspend: true });
    await client.shows(`Signed in as ${user[0]?.toUpperCase()}${user.slice(1)}`);
    return client;
  }

  /** What a page does to come back: reconnects to its window with the token, `resume=1`, and what it received. */
  function comesBack(
    user: string,
    client: Client,
    options: { unlocked?: boolean; window?: string; of?: Client } = {},
  ): Client {
    const window = options.window === undefined ? "" : `&window=${options.window}`;
    return new Client(port, {
      user,
      ...(options.unlocked === undefined ? {} : { unlocked: options.unlocked }),
      query: `?session=${(options.of ?? client).token}${window}&received=${client.received}&resume=1`,
    });
  }

  const quiet = (ms = 500) => new Promise((resolve) => setTimeout(resolve, ms));
  const suspended = (client: Client) => client.controls.some((control) => "suspend" in control);

  test("every window's page is told, the app stops sending, and a window opened meanwhile starts suspended", async () => {
    const ada = await page("ada", { desktop: true });
    ada.click("Open note 1");
    await ada.until(
      () => ada.controls.some((control) => "desktop" in control && "openWindow" in (control["desktop"] as object)),
      "the window to open",
    );
    const note = new Client(port, { user: "ada", query: `?session=${ada.token}&window=2&received=0` });
    await note.until(() => note.controls.some((control) => "resume" in control), "the join");
    await note.desktopHello();
    await note.hello({ suspend: true });
    await note.shows("Note 1");

    ada.click("Lock and tick");
    await ada.until(() => suspended(ada), "the first window's suspend");
    await note.until(() => suspended(note), "the note's suspend");
    assert.deepEqual(ada.controls.filter((control) => "suspend" in control), [{ suspend: "/lock" }]);
    assert.deepEqual(note.controls.filter((control) => "suspend" in control), [{ suspend: "/lock" }]);

    // The session goes on running, and the count changes, but nothing is sent while it's suspended.
    const frames = ada.frames;
    const noteFrames = note.frames;
    await quiet(900);
    assert.equal(ada.frames, frames);
    assert.equal(note.frames, noteFrames);
    await note.close(4000);
    await ada.close(4000);
  });

  test("a suspended window's events don't reach the session", async () => {
    const ada = await page("ada");
    const count = ada.handler("Count 0");
    const draft = ada.inputHandler("Draft");
    ada.click("Lock");
    await ada.until(() => suspended(ada), "the suspension");
    // A page that doesn't hide the app, as an attacker's wouldn't, can still send events.
    ada.send({ t: "event", h: count, kind: "click" });
    ada.send({ t: "event", h: draft, kind: "input", value: "sneaky", seq: 1 });
    await quiet();
    // Frames before the suspend control can be late renders of the first window (it becoming the
    // frontmost one); none may follow it.
    assert.equal(ada.frames, ada.framesAtSuspend);
    const back = comesBack("ada", ada, { unlocked: true });
    await back.until(() => back.controls.some((control) => "resume" in control), "the resume");
    await back.shows("Count 0");
    await back.shows("Suspended no");
    assert.ok(!back.text.includes("sneaky"));
    await back.close();
    await ada.close(4000);
  });

  test("a resume the hook refuses leaves the session suspended, and another try after unlocking brings it back", async () => {
    const ada = await page("ada");
    ada.type("Draft", "unsaved words", 1);
    await ada.shows("Draft is unsaved words");
    ada.click("Count 0");
    await ada.shows("Count 1");
    ada.click("Lock");
    await ada.until(() => suspended(ada), "the suspension");
    await ada.close(4000);

    // The hook wants an unlock first: the reconnect alone is refused, and only it.
    const locked = comesBack("ada", ada);
    assert.equal(await locked.refusal(), "You're not signed in.");
    assert.equal(locked.frames, 0);
    // Another user's token is refused too.
    const grace = new Client(port, {
      user: "grace",
      unlocked: true,
      query: `?session=${ada.token}&received=${ada.received}&resume=1`,
    });
    assert.equal(await grace.refusal(), "You've been signed out.");
    assert.equal(grace.frames, 0);
    // A reconnect that doesn't say it's a resume is told to hide the app again, and gets no frames.
    const plain = new Client(port, { user: "ada", unlocked: true, query: `?session=${ada.token}&received=${ada.received}` });
    await plain.until(() => suspended(plain), "the suspend");
    assert.ok(!plain.controls.some((control) => "resume" in control));
    assert.equal(plain.frames, 0);
    await plain.close(4000);

    // Still suspended: unlocking brings the whole tree back, with what was typed and counted.
    const back = comesBack("ada", ada, { unlocked: true });
    await back.until(() => back.controls.some((control) => "resume" in control), "the resume");
    await back.shows("Count 1");
    await back.shows("Draft is unsaved words");
    await back.shows("Suspended no");
    // The window works again.
    back.click("Count 1");
    await back.shows("Count 2");
    await back.close();
  });

  test("the first window to resume ends the suspension, and each other window comes back on its own", async () => {
    const ada = await page("ada", { desktop: true });
    ada.click("Open note 1");
    await ada.until(
      () => ada.controls.some((control) => "desktop" in control && "openWindow" in (control["desktop"] as object)),
      "the window to open",
    );
    const note = new Client(port, { user: "ada", query: `?session=${ada.token}&window=2&received=0` });
    await note.until(() => note.controls.some((control) => "resume" in control), "the join");
    await note.desktopHello();
    await note.hello({ suspend: true });
    await note.shows("Note 1");
    ada.click("Lock");
    await ada.until(() => suspended(ada) && suspended(note), "both suspensions");
    await ada.close(4000);
    await note.close(4000);

    const first = comesBack("ada", ada, { unlocked: true });
    await first.until(() => first.controls.some((control) => "resume" in control), "the first resume");
    await first.shows("Suspended no");
    // The note is still suspended: its page is held, and its events go nowhere.
    const held = new Client(port, { user: "ada", query: `?session=${ada.token}&window=2&received=${note.received}` });
    await held.until(() => suspended(held), "the note told to stay suspended");
    assert.equal(held.frames, 0);
    await held.close(4000);
    const second = comesBack("ada", note, { unlocked: true, window: "2", of: ada });
    await second.until(() => second.controls.some((control) => "resume" in control), "the second resume");
    await second.shows("Note 1");
    await second.close();
    await first.close();
  });

  test("a window the session opens while suspended starts suspended", async () => {
    const ada = await page("ada", { desktop: true });
    ada.click("Lock and open note");
    await ada.until(() => suspended(ada), "the suspension");
    const note = new Client(port, { user: "ada", query: `?session=${ada.token}&window=2&received=0` });
    await note.until(() => suspended(note), "the note's suspend");
    assert.ok(!note.controls.some((control) => "resume" in control));
    assert.equal(note.frames, 0);
    await note.close(4000);
    await ada.close(4000);
  });

  test("what a page sent after the session suspended, before it heard so, is dropped and not sent again after a resume", async () => {
    const ada = await page("ada");
    const lock = ada.handler("Lock");
    ada.click("Lock");
    await ada.until(() => suspended(ada), "the suspension");
    // The page clicked again before it saw the suspend: the server drops it.
    ada.send({ t: "event", h: lock, kind: "click" });
    await quiet();
    // The page comes back, and sends the messages after the count the server says it has,
    // as a page does.
    const back = comesBack("ada", ada, { unlocked: true });
    await back.until(() => back.controls.some((control) => "resume" in control), "the resume");
    const received = (back.controls.find((control) => "resume" in control)?.["resume"] as { received: number }).received;
    for (const message of ada.sent.slice(received)) {
      back.send(message);
    }
    await quiet(800);
    assert.ok(!suspended(back), "the session suspended again");
    await back.shows("Suspended no");
    await back.close();
    await ada.close(4000);
  });

  test("a path that isn't on the server's own origin suspends nothing", async () => {
    const ada = await page("ada");
    ada.click("Lock to a bad path");
    await quiet();
    assert.ok(!suspended(ada));
    ada.click("Count 0");
    await ada.shows("Count 1");
    await ada.close();
  });

  test("a page that can't suspend has its session ended, rather than keep showing the app", async () => {
    const old = new Client(port, { user: "ada" });
    await old.hello();
    await old.shows("Signed in as Ada");
    old.click("Lock");
    assert.equal(await old.refusal(), "This page is out of date, so it can't be locked. Reload it.");
    assert.ok(!suspended(old));
  });

  test("ending a user's sessions ends a suspended one", async () => {
    const grace = await page("grace");
    grace.click("Lock");
    await grace.until(() => suspended(grace), "the suspension");
    writeFileSync(signedOut(), "grace\n");
    // The reauthentication pass runs each second: the page, still attached, hears why.
    assert.equal(await grace.refusal(8000), "You've been signed out.");
    writeFileSync(signedOut(), "");
  });

  test("a resume without a real token, or of a session that isn't suspended, gets no tree", async () => {
    const nothing = new Client(port, {
      user: "ada",
      unlocked: true,
      query: "?session=0123456789abcdef0123456789abcdef&received=0&resume=1",
    });
    await nothing.until(() => nothing.controls.length > 0, "an answer");
    assert.deepEqual(nothing.controls, [{ expired: true }]);
    assert.equal(nothing.frames, 0);
    // A session that was never suspended treats the reconnect as any other.
    const ada = await page("ada");
    await ada.close(4000);
    const back = comesBack("ada", ada, { unlocked: true });
    await back.until(() => back.controls.some((control) => "resume" in control), "the reconnect");
    assert.ok(!suspended(back));
    await back.close();
  });
});

describe("how long a suspended session is kept", () => {
  test("idle time and the reconnect window don't end it, and the suspend time does", async () => {
    // The sessions are checked every 5 seconds: a 2 second idle time would end an ordinary one
    // by the second check, and the suspend time ends the other at the first check after 6 seconds.
    const [kept, ended] = await Promise.all([
      startServer(["--lock", "--idle", "2", "--reconnect-window", "1", "--suspend-time", "3600"]),
      startServer(["--lock", "--idle", "2", "--reconnect-window", "1", "--suspend-time", "6"]),
    ]);
    const open = async (port: number): Promise<Client> => {
      const client = new Client(port, { user: "ada" });
      await client.hello({ suspend: true });
      await client.shows("Signed in as Ada");
      client.click("Lock");
      await client.until(() => client.controls.some((control) => "suspend" in control), "the suspension");
      // The page closes its connection, as a page that has hidden the app does.
      await client.close(4000);
      return client;
    };
    const [one, other] = await Promise.all([open(kept.port), open(ended.port)]);
    await new Promise((resolve) => setTimeout(resolve, 13_000));

    const back = new Client(kept.port, {
      user: "ada",
      unlocked: true,
      query: `?session=${one.token}&received=${one.received}&resume=1`,
    });
    await back.until(() => back.controls.some((control) => "resume" in control), "the resume of the kept session");
    await back.shows("Count 0");
    await back.close();

    const gone = new Client(ended.port, {
      user: "ada",
      unlocked: true,
      query: `?session=${other.token}&received=${other.received}&resume=1`,
    });
    await gone.until(() => gone.controls.length > 0, "an answer");
    assert.deepEqual(gone.controls, [{ expired: true }]);
  });
});

describe("a lock the server holds", () => {
  let port = 0;
  let folder = "";
  const lockFile = () => join(folder, "locked");
  const lock = () => writeFileSync(lockFile(), "");
  const unlock = () => rmSync(lockFile(), { force: true });
  before(async () => {
    folder = mkdtempSync(join(tmpdir(), "spar-lock-"));
    ({ port } = await startServer(["--lock", "--lock-file", lockFile(), "--reauthenticate", "1"]));
  });
  after(() => rmSync(folder, { recursive: true, force: true }));

  const quiet = (ms = 500) => new Promise((resolve) => setTimeout(resolve, ms));
  const suspended = (client: Client) => client.controls.some((control) => "suspend" in control);
  const resumed = (client: Client) => client.controls.some((control) => "resume" in control);

  /** A page that can suspend, whose first window has rendered. */
  async function page(user: string): Promise<Client> {
    const client = new Client(port, { user });
    await client.hello({ suspend: true });
    await client.shows(`Signed in as ${user[0]?.toUpperCase()}${user.slice(1)}`);
    return client;
  }

  /** What a page does to come back: reconnects to its window with the token and `resume=1`. */
  const comesBack = (user: string, client: Client) =>
    new Client(port, {
      user,
      unlocked: true,
      query: `?session=${client.token}&received=${client.received}&resume=1`,
    });

  test("a new connection while locked starts suspended, is sent no frame, and comes back once unlocked", async () => {
    lock();
    const ada = new Client(port, { user: "ada" });
    await ada.hello({ suspend: true });
    await ada.until(() => suspended(ada), "the suspend");
    assert.deepEqual(
      ada.controls.map((control) => Object.keys(control)[0]),
      ["session", "suspend"],
      "the suspend is the first thing after the token",
    );
    assert.deepEqual(ada.controls[1], { suspend: "/lock" });
    // Its app runs, but nothing of it reaches the page, however long it waits.
    await quiet(1500);
    assert.equal(ada.frames, 0);
    await ada.close(4000);

    // Locked, the resume is refused, though the lock page was unlocked; the session stays.
    const refused = comesBack("ada", ada);
    assert.equal(await refused.refusal(), "This session is locked.");
    assert.equal(refused.frames, 0);

    unlock();
    const back = comesBack("ada", ada);
    await back.until(() => resumed(back), "the resume");
    await back.shows("Signed in as Ada");
    await back.shows("Suspended no");
    // The app can suspend itself again, which it couldn't if it still thought it was suspended.
    back.click("Lock");
    await back.until(() => suspended(back), "the app's own suspend");
    await back.close(4000);
  });

  test("a pass suspends a running session, doesn't end it while suspended, and a resume after unlocking restores it", async () => {
    unlock();
    const ada = await page("ada");
    ada.click("Count 0");
    await ada.shows("Count 1");
    lock();
    await ada.until(() => suspended(ada), "the pass's suspend", 8000);
    assert.deepEqual(
      ada.controls.filter((control) => "suspend" in control),
      [{ suspend: "/lock" }],
    );
    const frames = ada.frames;
    // Several passes go by while locked, and then while unlocked but not yet resumed.
    await quiet(3500);
    unlock();
    await quiet(2500);
    assert.equal(ada.frames, frames);
    await ada.close(4000);

    const back = comesBack("ada", ada);
    await back.until(() => resumed(back), "the resume");
    await back.shows("Count 1");
    await back.shows("Suspended no");
    await back.close();
  });

  test("a page that can't suspend is ended when the hook asks for a lock", async () => {
    lock();
    const old = new Client(port, { user: "ada" });
    await old.hello();
    assert.equal(await old.refusal(), "This page is out of date, so it can't be locked. Reload it.");
    assert.equal(old.frames, 0);
    unlock();
  });
});
