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
import { cpSync, existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { connect, type Socket } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { before, describe, test } from "node:test";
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
async function startServer(args: string[] = []): Promise<{ port: number; process: ChildProcess }> {
  const port = nextPort++;
  const server = spawn(join(bin, "ServerFixture"), ["--port", String(port), ...args], {
    stdio: ["ignore", "ignore", "pipe"],
  });
  servers.push(server);
  await new Promise<void>((resolve, reject) => {
    let output = "";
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
  return { port, process: server };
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
  frames = 0;
  /** Frames for extension instances, marked with their session. */
  instanceFrames = 0;
  closedWith: number | undefined;
  private readonly opened: Promise<void>;
  private readonly closed: Promise<number>;

  constructor(
    port: number,
    options: {
      user?: string;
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
      headers["Cookie"] = `theme=dark; fixture-user=${options.user}`;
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
        this.controls.push(JSON.parse(event.data) as Record<string, unknown>);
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
          }
          break;
        default:
          break;
      }
    }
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

  /** Says the page is in a desktop app that draws its own menus and opens windows. */
  async desktopHello(): Promise<void> {
    await this.opened;
    this.send({ desktop: { hello: { version: 1, platform: "macOS", menus: true, windows: true } } });
  }

  async hello(): Promise<void> {
    await this.opened;
    this.send({ t: "hello", protocol: [2, 5], plugins: [], platform: "other", location: "" });
  }

  send(message: unknown): void {
    this.socket.send(typeof message === "string" ? message : JSON.stringify(message));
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
  options: { origin?: string | null; headers?: Record<string, string> } = {},
): Promise<Client> {
  const client = new Client(port, { user, ...options });
  await client.hello();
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
    const hello = { t: "hello", protocol: [2, 5], plugins: [], platform: "other", instance: "x1", element: "stamps/card" };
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
    const hello = { t: "hello", protocol: [2, 5], plugins: [], platform: "other", instance: "x1", element: "stamps/card" };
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
