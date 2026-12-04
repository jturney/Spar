import {
  checkInfo,
  ExtensionError,
  type ExtensionSource,
  LoadedExtension,
  parseInfo,
  Switchboard,
} from "./extensions.ts";
import type { FileHost } from "./files.ts";
import type { URLHost } from "./openurl.ts";
import { Renderer } from "./renderer.ts";

/** The part of a WebSocket the transport uses, so tests can stand in for one. */
export interface ServerSocket {
  binaryType: BinaryType;
  onopen: ((event: Event) => void) | null;
  onmessage: ((event: MessageEvent) => void) | null;
  onclose: ((event: CloseEvent) => void) | null;
  send(data: string): void;
  close(code?: number): void;
}

/**
 * What a desktop app showing a server's app gives its page, as `window.sparDesktop`, before the
 * page's scripts run, and only on the server's own pages (`docs/server.md`, "Desktop apps on a
 * server"). The page tells the session about the desktop app, and passes messages between them.
 */
export interface DesktopBridge {
  /** The bridge's version; this page knows version 1. */
  readonly version: number;
  /** The desktop app's platform, whose menu conventions the session follows. */
  readonly platform: "macOS" | "linux" | "windows";
  /** Whether the desktop app draws a native menu bar from the session's menus. */
  readonly menus: boolean;
  /**
   * Whether the desktop app, on Windows, merges the session's menus with its own and hands the
   * bar back to be drawn in the page, as `{ bar }`; the session then sends it its menus too.
   */
  readonly drawsBar?: boolean;
  /** Whether it opens more windows when the session asks. */
  readonly windows: boolean;
  /** Whether it opens and saves the app's files with its own panels, as `files.ts` describes. */
  readonly files?: boolean;
  /** Whether it opens the URLs the session asks for, and answers each; an older app doesn't, so the page opens them itself. */
  readonly openURL?: boolean;
  /**
   * Signs the user in through the system's authentication session or browser, for the sign-in
   * page the server names; the app's own sign-in page calls it, not this renderer
   * (`docs/server.md`, "Signing in"). An older desktop app doesn't have it.
   */
  readonly signIn?: () => void;
  /** For a window the session opened, the session and window the page joins. */
  readonly join?: { readonly session: string; readonly window: string };
  /** Sends the desktop app a message, as JSON text. */
  post(message: string): void;
  /** The page's handler for the desktop app's messages, which it sets. */
  receive?: (message: unknown) => void;
}

/** What `startServer` needs from the page. */
export interface ServerOptions {
  /** The container element the app renders into. */
  root: Element;
  /** The session's WebSocket URL. Defaults to `/session` on the page's own server. */
  url?: string;
  /** Opens a socket; a parameter so tests can stand in for the server. */
  connect?: (url: string) => ServerSocket;
  /** The module URL of each plugin's renderer, by namespace. By default the server lists them in `/plugins.json`. */
  plugins?: Record<string, string>;
  /** Starts over with a new session, when the server says the page's is gone. Defaults to reloading the page. */
  restart?: () => void;
  /** How long to wait before each attempt to reconnect, in milliseconds; the last repeats. */
  retryDelays?: readonly number[];
  /** How long a dropped connection lasts before the page says it's reconnecting, in milliseconds. */
  statusDelay?: number;
  /** The element that says the page is reconnecting. Defaults to one added to the page's body. */
  status?: HTMLElement;
  /** The desktop app the page is in, if it's in one. Defaults to `window.sparDesktop`. */
  desktop?: DesktopBridge;
  /** Goes to a same-origin address, as the page does when the server names its sign-in page. Defaults to `location.assign`. */
  navigate?: (url: string) => void;
  /** Replaces the page with a same-origin address, as the page does when the session sends it away. Defaults to `location.replace`. */
  replace?: (url: string) => void;
}

/** How many sent messages the page keeps for the server to ask for again after a reconnect. */
const keptMessages = 1000;

/** A control message from the server's supervisor: text, never a frame, and not counted. */
type Control =
  | { session: string }
  | { resume: { received: number } }
  | { expired: true }
  | { refused: string; signIn?: string }
  | { navigate: string }
  | { suspend: string };

/** A text message from the page's session: counted, as its frames are. */
type SessionText =
  | { loaded: { id: string; info: string } }
  | { loadFailed: { id: string; reason: string } }
  | { instanceEnded: { session: string; reason: string } }
  | { desktop: DesktopText };

/** What the session asks of the desktop app the page is in. */
type DesktopText =
  | { menus: unknown }
  | { openWindow: { window: string; group: string; title: string } }
  | { closeWindow: string }
  | { perform: string }
  | { appCommand: string };

const controlKeys = new Set(["session", "resume", "expired", "refused", "navigate", "suspend"]);

/**
 * The close code of a page that hides the app behind another page and keeps its token: not a
 * normal closure, so the server keeps the session instead of ending it.
 */
const suspendCloseCode = 4000;

/**
 * What a suspended page's frame calls on `parent.sparSession`, the top page's, which only a page of
 * the server's own origin can reach.
 */
export interface SparSession {
  /** Asks the server to bring the app back; if its authentication hook refuses, the frame hears `spar-resume-refused`. */
  resume(): void;
}

/**
 * The extensions a Spar server runs for the page, as helper processes beside its session: the
 * page asks for one with `{"load":id}` and gets what it is, or why it can't run; an instance's
 * messages go as `{"instance":session,"message":text}`, and its frames come back as binary
 * messages marked with its session (`docs/protocol.md`, "Transports").
 */
export class ServerExtensionSource implements ExtensionSource {
  private readonly send: (message: string) => void;
  private readonly loads = new Map<
    string,
    { promise: Promise<LoadedExtension>; resolve: (loaded: LoadedExtension) => void; reject: (error: Error) => void }
  >();
  /** Which extension each open instance's session belongs to. */
  private readonly instances = new Map<string, LoadedExtension>();

  constructor(send: (message: string) => void) {
    this.send = send;
  }

  load(id: string): Promise<LoadedExtension> {
    const existing = this.loads.get(id);
    if (existing !== undefined) {
      return existing.promise;
    }
    let resolve: (loaded: LoadedExtension) => void = () => {};
    let reject: (error: Error) => void = () => {};
    const promise = new Promise<LoadedExtension>((onLoad, onFail) => {
      resolve = onLoad;
      reject = onFail;
    });
    this.loads.set(id, { promise, resolve, reject });
    this.send(JSON.stringify({ load: id }));
    return promise;
  }

  /** The server started an extension, which said what it is. */
  loaded(id: string, text: string): void {
    const pending = this.loads.get(id);
    if (pending === undefined) {
      return;
    }
    try {
      const info = parseInfo(text);
      checkInfo(id, info, "helper");
      const extension: LoadedExtension = new LoadedExtension(
        info,
        (instance, message) => this.send(JSON.stringify({ instance, message })),
        (instance) => this.instances.set(instance, extension),
      );
      pending.resolve(extension);
    } catch (error) {
      pending.reject(error instanceof Error ? error : new ExtensionError(String(error)));
    }
  }

  /** The server couldn't run an extension. */
  loadFailed(id: string, reason: string): void {
    this.loads.get(id)?.reject(new ExtensionError(reason));
  }

  /** A frame for an instance. */
  frame(session: string, frame: Uint8Array): void {
    this.instances.get(session)?.receiveFrame(session, frame);
  }

  /** An instance's helper stopped; its extension's slots fail. */
  ended(session: string, reason: string): void {
    this.instances.get(session)?.crash(reason);
  }
}

/**
 * The page's connection to its session on a Spar server, where the app's Swift runs.
 *
 * The page opens a WebSocket to `/session`. Each binary message from the server is one patch
 * frame, and each message the renderer sends goes to the server as one text message; the patch
 * protocol is the same as in the other backends. The server's text messages are control
 * messages: the session's token first, and after a reconnect, how many of the page's messages
 * arrived, or that the session is gone.
 *
 * Extensions run on the server too, as `ServerExtensionSource` describes.
 *
 * When the connection drops, the page reconnects with its token and how many of its session's
 * messages it has, and the server replays the ones it missed; the page sends again the messages the server didn't
 * get, and what the user did meanwhile. After `statusDelay`, the page says it's reconnecting.
 * If the session has ended, the page starts a new one. If the server turns the page away, as when
 * its user isn't signed in or has signed out, the page stops and shows why.
 */
export class ServerConnection {
  private readonly options: ServerOptions;
  private readonly url: string;
  private readonly renderer: Renderer;
  private readonly status: HTMLElement;
  private socket: ServerSocket | undefined;
  private readonly extensions: ServerExtensionSource;
  private token: string | undefined;
  /** How many of its session's messages have arrived: its frames and its own text messages. */
  private received = 0;
  /** The messages sent most recently, which the server may not have, oldest first. */
  private kept: string[] = [];
  /** How many messages the page has sent in all. */
  private messagesSent = 0;
  /** Whether messages go straight to the socket: it's open, and resumed if it's a reconnect. */
  private isLive = false;
  private attempts = 0;
  /** Whether the connection has dropped and the page is reconnecting. */
  private isReconnecting = false;
  private statusTimer: ReturnType<typeof setTimeout> | undefined;
  private isClosed = false;
  /** The desktop app the page is in, if it's in one this page understands. */
  private readonly desktop: DesktopBridge | undefined;
  /** The session's window this page is: the first, or one the session opened. */
  private readonly window: string;
  /** The desktop app's panels and files, when it offers them. */
  private readonly fileHost: FileHost | undefined;
  /** The desktop app, which opens the URLs the session asks for, when the page is in one. */
  private readonly urlHost: URLHost | undefined;
  /** Whether the app is hidden behind the frame the session named, and the socket closed. */
  private isSuspended = false;
  /** The frame that shows the page the session named, while the page is suspended. */
  private frame: HTMLIFrameElement | undefined;
  /** Whether a reconnect to resume is waiting for the server's answer. */
  private isResuming = false;
  /** Whether the server admitted the resume, and the frame stays until the app's tree arrives. */
  private awaitsTree = false;

  constructor(options: ServerOptions & { plugins: Record<string, string> }) {
    this.options = options;
    this.url = options.url ?? sessionURL();
    const desktop = options.desktop ?? (globalThis as { sparDesktop?: DesktopBridge }).sparDesktop;
    this.desktop = desktop?.version === 1 ? desktop : undefined;
    this.window = this.desktop?.join?.window ?? "1";
    this.extensions = new ServerExtensionSource((message) => this.send(message));
    const desktopFiles = this.desktop?.files === true ? this.desktop : undefined;
    this.fileHost =
      desktopFiles === undefined
        ? undefined
        : { call: (method, args) => desktopFiles.post(JSON.stringify({ files: { method, args } })) };
    const desktopURLs = this.desktop?.openURL === true ? this.desktop : undefined;
    this.urlHost =
      desktopURLs === undefined
        ? undefined
        : { open: (id, url) => desktopURLs.post(JSON.stringify({ openURL: { id, url } })) };
    this.renderer = new Renderer({
      root: options.root,
      send: (message) => this.send(message),
      plugins: options.plugins,
      slots: new Switchboard(this.extensions),
      ...(this.urlHost === undefined ? {} : { urls: { host: this.urlHost } }),
      suspends: true,
      files: {
        // A read's answer can be large, and Swift asks again for one lost with the connection, so
        // it isn't kept to send again (docs/server.md, "Files").
        answerRead: (answer) => this.sendUncounted(JSON.stringify({ fileRead: answer })),
        ...(this.fileHost === undefined ? {} : { host: this.fileHost }),
      },
    });
    this.status = options.status ?? statusElement(options.root.ownerDocument);
    this.status.hidden = true;
    (globalThis as { sparSession?: SparSession }).sparSession = { resume: () => this.resumeSuspended() };
    if (this.desktop !== undefined) {
      this.desktop.receive = (message) => this.fromDesktop(message);
      // The desktop app may have news from before the page listened, such as its window being key.
      this.desktop.post(JSON.stringify({ ready: true }));
    }
    const join = this.desktop?.join;
    if (join !== undefined) {
      // A window the session opened: the page joins it as a return with nothing received yet,
      // and its hellos wait for the server's answer.
      this.token = join.session;
      this.start();
    }
    this.open();
  }

  /** Says hello: to the session about the desktop app first, if the page is in one, then the renderer's. */
  private start(): void {
    const desktop = this.desktop;
    if (desktop !== undefined) {
      const hello = {
        version: 1,
        platform: desktop.platform,
        menus: desktop.menus,
        windows: desktop.windows,
        ...(desktop.drawsBar === true ? { drawsBar: true } : {}),
      };
      this.send(JSON.stringify({ desktop: { hello } }));
    }
    this.renderer.start();
  }

  /** Closes the connection for good, as a page that's going away does; the session ends. */
  close(): void {
    this.isClosed = true;
    clearTimeout(this.statusTimer);
    this.renderer.closeURLs();
    this.socket?.close(1000);
  }

  private open(): void {
    const window = this.window === "1" ? "" : `&window=${this.window}`;
    const resume = this.isSuspended ? "&resume=1" : "";
    const query =
      this.token === undefined ? "" : `?session=${this.token}${window}&received=${this.received}${resume}`;
    const socket = (this.options.connect ?? openSocket)(this.url + query);
    this.socket = socket;
    socket.binaryType = "arraybuffer";
    socket.onopen = () => {
      this.attempts = 0;
      if (this.token === undefined) {
        // A new session: its messages go straight out. What was made before the socket opened, as
        // the desktop app saying its window is key, goes first, since the page counted it: the
        // server's count of what it got must be the page's count of what it sent.
        this.isLive = true;
        for (const message of this.kept) {
          socket.send(message);
        }
        this.start();
      }
    };
    socket.onmessage = (event) => {
      if (event.data instanceof ArrayBuffer) {
        this.received += 1;
        this.receive(new Uint8Array(event.data));
      } else if (typeof event.data === "string") {
        const message = JSON.parse(event.data) as Record<string, unknown>;
        if (Object.keys(message).some((key) => controlKeys.has(key))) {
          this.control(message as Control);
        } else {
          this.received += 1;
          this.sessionText(message as SessionText);
        }
      }
    };
    socket.onclose = () => {
      if (this.socket !== socket) {
        return;
      }
      this.socket = undefined;
      this.isLive = false;
      if (this.isSuspended) {
        if (this.isResuming && !this.awaitsTree) {
          // The server closed the connection without an answer.
          this.resumeRefused("The server couldn't be reached.");
        }
        return;
      }
      if (!this.isClosed) {
        this.reconnectLater();
      }
    };
  }

  /** A frame: the app's, or, marked by a zero byte and its session, an extension instance's. */
  private receive(bytes: Uint8Array): void {
    if (bytes[0] !== 0) {
      this.renderer.receive(bytes);
      if (this.awaitsTree) {
        // The app is back in the page: the frame that hid it goes.
        this.endSuspension();
      }
      return;
    }
    const end = bytes.indexOf(0, 1);
    if (end > 1) {
      const session = new TextDecoder().decode(bytes.subarray(1, end));
      this.extensions.frame(session, bytes.subarray(end + 1));
    }
  }

  private sessionText(message: SessionText): void {
    if ("loaded" in message) {
      this.extensions.loaded(message.loaded.id, message.loaded.info);
    } else if ("loadFailed" in message) {
      this.extensions.loadFailed(message.loadFailed.id, message.loadFailed.reason);
    } else if ("instanceEnded" in message) {
      this.extensions.ended(message.instanceEnded.session, message.instanceEnded.reason);
    } else if ("desktop" in message) {
      this.toDesktop(message.desktop);
    }
  }

  /** Passes the session's message to the desktop app; a window to open gets the session to join. */
  private toDesktop(message: DesktopText): void {
    if (this.desktop === undefined) {
      return;
    }
    if ("openWindow" in message) {
      this.desktop.post(JSON.stringify({ openWindow: { ...message.openWindow, session: this.token } }));
    } else {
      this.desktop.post(JSON.stringify(message));
    }
  }

  /** A message from the desktop app: its window became key or stopped being, a menu command, the menu bar it merged, or it's closing the window. */
  private fromDesktop(message: unknown): void {
    if (typeof message !== "object" || message === null) {
      return;
    }
    const fields = message as Record<string, unknown>;
    if (typeof fields["key"] === "boolean") {
      this.send(JSON.stringify({ desktop: { key: fields["key"] } }));
    } else if (typeof fields["command"] === "string") {
      this.send(JSON.stringify({ desktop: { command: fields["command"] } }));
    } else if (typeof fields["bar"] === "object" && fields["bar"] !== null) {
      // The menu bar the desktop app merged, for the session to draw in this page.
      this.send(JSON.stringify({ desktop: { bar: fields["bar"] } }));
    } else if (typeof fields["fileAnswer"] === "object" && fields["fileAnswer"] !== null) {
      this.fileHost?.answer?.(fields["fileAnswer"] as Record<string, unknown>);
    } else if (typeof fields["urlAnswer"] === "object" && fields["urlAnswer"] !== null) {
      const answer = fields["urlAnswer"] as Record<string, unknown>;
      if (typeof answer["id"] === "number" && typeof answer["opened"] === "boolean") {
        this.urlHost?.answer?.({ id: answer["id"], opened: answer["opened"] });
      }
    } else if (fields["leaving"] === true) {
      // The desktop app is closing the window: the page leaves on purpose, so the session lets
      // the window go at once.
      this.close();
    }
  }

  private control(message: Control): void {
    if ("session" in message) {
      this.token = message.session;
    } else if ("resume" in message) {
      this.resume(message.resume.received);
    } else if ("expired" in message) {
      this.restart();
    } else if ("refused" in message) {
      this.refuse(message.refused, message.signIn);
    } else if ("navigate" in message) {
      this.navigate(message.navigate);
    } else if ("suspend" in message) {
      this.suspend(message.suspend);
    }
  }

  /**
   * The session hides this window behind a page of the server's own origin, such as a lock
   * screen: the page removes everything the app rendered and forgets its nodes, shows the page in
   * a frame that fills the window, and closes its connection, keeping the session's token, its
   * window and the count of what it received. A path that isn't on the server's origin is
   * ignored.
   */
  private suspend(path: string): void {
    if (!isSameOriginPath(path) || this.isSuspended || this.isClosed) {
      return;
    }
    this.isSuspended = true;
    this.isResuming = false;
    this.awaitsTree = false;
    this.isLive = false;
    this.isReconnecting = false;
    clearTimeout(this.statusTimer);
    this.status.hidden = true;
    this.renderer.suspend();
    const document = this.options.root.ownerDocument;
    const frame = document.createElement("iframe");
    frame.className = "spar-suspended";
    frame.setAttribute("src", path);
    frame.setAttribute("style", "position:fixed;inset:0;width:100%;height:100%;border:0;background:Canvas;z-index:2147483647");
    frame.addEventListener("load", () => {
      try {
        const title = frame.contentDocument?.title;
        if (title !== undefined) {
          document.title = title;
        }
      } catch {
        // Not the server's own origin after all; the title stays.
      }
      frame.focus();
    });
    (document.body ?? this.options.root.parentNode ?? this.options.root).append(frame);
    this.frame = frame;
    const socket = this.socket;
    this.socket = undefined;
    socket?.close(suspendCloseCode);
  }

  /** The frame's page asks to bring the app back: the page reconnects to the session with its token. */
  private resumeSuspended(): void {
    if (!this.isSuspended || this.isResuming) {
      return;
    }
    this.isResuming = true;
    this.awaitsTree = false;
    this.attempts = 0;
    this.open();
  }

  /** The server turned the resume away, and the session stays suspended: the frame's page hears why. */
  private resumeRefused(reason: string): void {
    this.isResuming = false;
    this.socket = undefined;
    const target = this.frame?.contentWindow;
    if (target !== null && target !== undefined) {
      target.dispatchEvent(new CustomEvent("spar-resume-refused", { detail: { reason } }));
    }
  }

  /** The app's tree is back: the frame goes, and the page is live as before. */
  private endSuspension(): void {
    this.awaitsTree = false;
    this.isSuspended = false;
    this.isResuming = false;
    this.frame?.remove();
    this.frame = undefined;
  }

  /**
   * The session sends this window to a path on the server's own origin, as a sign-out does: the
   * page leaves on purpose, so the session ends at once, and then loads the path in place of
   * itself. A path that isn't on the server's origin is ignored.
   */
  private navigate(path: string): void {
    if (!isSameOriginPath(path)) {
      return;
    }
    this.close();
    // The session has gone, so a desktop app closes the windows it opened for it.
    this.desktop?.post(JSON.stringify({ ended: true }));
    (this.options.replace ?? ((url) => globalThis.location.replace(url)))(path);
  }

  /** The server has the first `received` messages: the page sends the rest, and goes live. */
  private resume(received: number): void {
    const first = this.messagesSent - this.kept.length;
    if (received < first || received > this.messagesSent) {
      // The page no longer has every message the server missed.
      this.restart();
      return;
    }
    this.kept = this.kept.slice(received - first);
    for (const message of this.kept) {
      this.socket?.send(message);
    }
    if (this.isSuspended) {
      // The server admitted the resume; the frame stays until the app's tree arrives.
      this.awaitsTree = true;
    }
    this.isLive = true;
    this.isReconnecting = false;
    clearTimeout(this.statusTimer);
    this.status.hidden = true;
  }

  private send(message: string): void {
    this.kept.push(message);
    this.messagesSent += 1;
    if (this.kept.length > keptMessages) {
      this.kept.shift();
    }
    if (this.isLive) {
      this.socket?.send(message);
    }
  }

  /** Sends a message the server doesn't count, and the page doesn't keep: dropped while the page isn't live. */
  private sendUncounted(message: string): void {
    if (this.isLive) {
      this.socket?.send(message);
    }
  }

  private reconnectLater(): void {
    if (!this.isReconnecting) {
      this.isReconnecting = true;
      this.statusTimer = setTimeout(() => {
        this.status.hidden = false;
      }, this.options.statusDelay ?? 1000);
    }
    const delays = this.options.retryDelays ?? [250, 500, 1000, 2000, 4000];
    const delay = delays[Math.min(this.attempts, delays.length - 1)] ?? 1000;
    this.attempts += 1;
    setTimeout(() => {
      // A page that has hidden the app connects again only when its lock page asks.
      if (!this.isClosed && !this.isSuspended && this.socket === undefined) {
        this.open();
      }
    }, delay);
  }

  /**
   * The server turned the page away: it stops, and says why until the person reloads it. When the
   * server names its sign-in page, as it does for a client that isn't signed in, the page goes
   * there, with the page it was on as `return`; a path that isn't on the server's own origin is
   * ignored.
   */
  private refuse(reason: string, signIn?: string): void {
    if (this.isSuspended && this.isResuming) {
      this.resumeRefused(reason);
      return;
    }
    this.isClosed = true;
    this.isLive = false;
    clearTimeout(this.statusTimer);
    this.status.textContent = reason;
    this.status.hidden = false;
    if (signIn !== undefined && isSameOriginPath(signIn)) {
      const here = globalThis.location as Location | undefined;
      const back = encodeURIComponent(here === undefined ? "/" : `${here.pathname}${here.search}`);
      (this.options.navigate ?? ((url) => globalThis.location.assign(url)))(`${signIn}?return=${back}`);
    }
  }

  private restart(): void {
    this.close();
    if (this.desktop !== undefined) {
      // The session has gone: the desktop app closes the windows it opened for it, this one too
      // if it's one of them.
      this.desktop.post(JSON.stringify({ ended: true }));
      if (this.desktop.join !== undefined) {
        return;
      }
    }
    (this.options.restart ?? (() => globalThis.location.reload()))();
  }
}

/**
 * Runs the renderer against a Spar server, where the app's Swift runs in a session of its own.
 * See `ServerConnection`.
 */
export async function startServer(options: ServerOptions): Promise<ServerConnection> {
  const plugins = options.plugins ?? (await serverPlugins());
  return new ServerConnection({ ...options, plugins });
}

/** The element that says the page is reconnecting, at the end of the page's body. */
function statusElement(document: Document): HTMLElement {
  const status = document.createElement("div");
  status.className = "spar-connection-status";
  status.setAttribute("role", "status");
  status.textContent = "Reconnecting…";
  document.body.append(status);
  return status;
}

/** Whether `path` stays on the page's own origin: it begins with a single `/`, with no backslash or control character. */
export function isSameOriginPath(path: string): boolean {
  return /^\/(?![/\\])[^\\\u0000- \u007f]*$/.test(path);
}

/** The session endpoint on the server that served the page, over TLS when the page was. */
function sessionURL(): string {
  const location = globalThis.location;
  const scheme = location.protocol === "https:" ? "wss:" : "ws:";
  return `${scheme}//${location.host}/session`;
}

function openSocket(url: string): ServerSocket {
  return new WebSocket(url);
}

/** The plugins the server serves; none if it lists none or can't be asked. */
async function serverPlugins(): Promise<Record<string, string>> {
  try {
    const response = await fetch("/plugins.json", { cache: "no-store" });
    return response.ok ? ((await response.json()) as Record<string, string>) : {};
  } catch {
    return {};
  }
}
