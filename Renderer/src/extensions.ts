/**
 * Extensions in the browser: isolated plugins, each a Wasm module with its own Spar runtime,
 * rendering into slots an app's frames make. The page is the switchboard: it loads an
 * extension the first time one of its slots appears, opens a session for each slot, forwards
 * the slot's input, and turns the instance's events into DOM events on the slot.
 * `docs/protocol.md` ("Extension slots") states the rules.
 */
import type { SlotObserver, SlotState } from "./apply.ts";
import { FrameHeader } from "./protocol.ts";
import { Renderer } from "./renderer.ts";

/** Where extensions come from, and how the page instantiates a Spar module. */
export interface ExtensionOptions {
  /**
   * The URL of the index, `extensions.json`, on the page's own origin. It maps each extension
   * id to its module's URL, relative to the index, and the module's SHA-256 in hex:
   * `{ "stamps": { "module": "extensions/stamps/Stamps.wasm", "sha256": "…" } }`.
   */
  index: string;
  /**
   * Instantiates a compiled Spar module and runs its `main`, as the `init` PackageToJS
   * generates does when given `{ module }`.
   */
  instantiate: (module: WebAssembly.Module) => Promise<{ instance: WebAssembly.Instance }>;
}

/** What an extension's module says it is, when it starts. */
export interface ExtensionInfo {
  id: string;
  protocol: [number, number];
  elements: string[];
}

/** The page's end of an extension's host object, `globalThis.__sparHost` while it loads. */
interface ExtensionBridge {
  connectExtension(info: string, onMessage: (instance: string, message: string) => void): void;
  receive(instance: string, pointer: number, length: number): void;
}

/**
 * An extension that is running, in a Wasm module or a desktop helper, and the sessions of its
 * instances.
 */
export class LoadedExtension {
  readonly info: ExtensionInfo;
  private readonly deliver: (instance: string, message: string) => void;
  private readonly onOpen: (instance: string) => void;
  private readonly sessions = new Map<string, { renderer: Renderer; onFrame: () => void }>();
  private memory: WebAssembly.Memory | undefined;
  /** Why the extension stopped, once it has crashed. */
  crashed: string | undefined;
  /** Called once, if the extension crashes, with the reason. */
  onCrash: (reason: string) => void = () => {};

  /**
   * @param deliver Sends an instance's message to the extension.
   * @param onOpen Called as each instance's session opens, after its `hello`.
   */
  constructor(
    info: ExtensionInfo,
    deliver: (instance: string, message: string) => void,
    onOpen: (instance: string) => void = () => {},
  ) {
    this.info = info;
    this.deliver = deliver;
    this.onOpen = onOpen;
  }

  /** @internal */
  attach(memory: WebAssembly.Memory): void {
    this.memory = memory;
  }

  /** Applies a frame Swift handed over for an instance, in place in Wasm memory. */
  receive(instance: string, pointer: number, length: number): void {
    if (this.memory !== undefined) {
      this.receiveFrame(instance, new Uint8Array(this.memory.buffer, pointer, length));
    }
  }

  /** Applies a frame for an instance. */
  receiveFrame(instance: string, frame: Uint8Array): void {
    const session = this.sessions.get(instance);
    if (session === undefined) {
      return;
    }
    session.renderer.receive(frame);
    session.onFrame();
  }

  /** Marks the extension crashed, failing every slot that shows it; only the first reason counts. */
  crash(reason: string): void {
    if (this.crashed === undefined) {
      this.crashed = reason;
      this.onCrash(reason);
    }
  }

  /**
   * Opens a session for an instance: a renderer rooted at `root`, whose messages go to the
   * extension. `onFrame` is called after each frame the instance applies.
   */
  open(id: string, element: string, root: Element, emit: (json: string) => void, onFrame: () => void): Renderer {
    const renderer = new Renderer({
      root,
      send: (message) => this.send(id, message),
      instance: { id, element, emit },
    });
    this.sessions.set(id, { renderer, onFrame });
    renderer.start();
    this.onOpen(id);
    return renderer;
  }

  /** Ends an instance's session. */
  close(id: string, renderer: Renderer): void {
    renderer.end();
    this.sessions.delete(id);
  }

  private send(instance: string, message: string): void {
    if (this.crashed !== undefined) {
      return;
    }
    try {
      this.deliver(instance, message);
    } catch (error) {
      // A trap in the module: it can't be trusted to run again.
      this.crash(`extension ${JSON.stringify(this.info.id)} crashed: ${error instanceof Error ? error.message : String(error)}`);
    }
  }
}

/** Why an extension couldn't be used, as the slot's `failed` status gives it. */
export class ExtensionError extends Error {
  override readonly name = "ExtensionError";
}

/**
 * Loads extensions from the page's index, each once: it checks a module's SHA-256 against the
 * index before compiling it, and its id and protocol range after it starts.
 */
export class ExtensionLoader {
  private readonly options: ExtensionOptions;
  private readonly document: Document;
  private index: Promise<Record<string, { module: string; sha256: string }>> | undefined;
  private readonly loads = new Map<string, Promise<LoadedExtension>>();
  /** Modules start one at a time, since each finds its host object in the same global. */
  private queue: Promise<unknown> = Promise.resolve();

  constructor(options: ExtensionOptions, document: Document) {
    this.options = options;
    this.document = document;
  }

  /** The extension, loaded the first time it's asked for. */
  load(id: string): Promise<LoadedExtension> {
    let load = this.loads.get(id);
    if (load === undefined) {
      load = this.fetchAndStart(id);
      this.loads.set(id, load);
    }
    return load;
  }

  private async fetchAndStart(id: string): Promise<LoadedExtension> {
    const name = JSON.stringify(id);
    const origin = this.document.defaultView?.location.origin;
    const indexURL = new URL(this.options.index, this.document.baseURI);
    if (indexURL.origin !== origin) {
      throw new ExtensionError(`the extension index ${indexURL.href} isn't on the page's origin`);
    }
    this.index ??= fetch(indexURL).then(async (response) => {
      if (!response.ok) {
        throw new ExtensionError(`the extension index didn't load: ${response.status}`);
      }
      return (await response.json()) as Record<string, { module: string; sha256: string }>;
    });
    const entry = Object.hasOwn(await this.index, id) ? (await this.index)[id] : undefined;
    if (entry === undefined || typeof entry.module !== "string" || typeof entry.sha256 !== "string") {
      throw new ExtensionError(`extension ${name} isn't in the extension index`);
    }
    const moduleURL = new URL(entry.module, indexURL);
    if (moduleURL.origin !== origin) {
      throw new ExtensionError(`extension ${name}'s module isn't on the page's origin`);
    }
    const response = await fetch(moduleURL);
    if (!response.ok) {
      throw new ExtensionError(`extension ${name}'s module didn't load: ${response.status}`);
    }
    const bytes = await response.arrayBuffer();
    if ((await sha256(bytes)) !== entry.sha256.toLowerCase()) {
      throw new ExtensionError(`extension ${name}'s module doesn't match its SHA-256 in the extension index`);
    }
    const module = await WebAssembly.compile(bytes);
    const start = this.queue.then(() => this.start(id, module));
    this.queue = start.catch(() => {});
    return start;
  }

  /** Instantiates a module with a host object of its own, and checks what it says it is. */
  private async start(id: string, module: WebAssembly.Module): Promise<LoadedExtension> {
    const name = JSON.stringify(id);
    let loaded: LoadedExtension | undefined;
    let info: string | undefined;
    const bridge: ExtensionBridge = {
      connectExtension(text, onMessage) {
        info = text;
        loaded = new LoadedExtension(parseInfo(text), onMessage);
      },
      receive(instance, pointer, length) {
        loaded?.receive(instance, pointer, length);
      },
    };
    const global = globalThis as { __sparHost?: unknown };
    const previous = global.__sparHost;
    global.__sparHost = bridge;
    let instance: WebAssembly.Instance;
    try {
      ({ instance } = await this.options.instantiate(module));
    } catch (error) {
      throw new ExtensionError(`extension ${name} didn't start: ${error instanceof Error ? error.message : String(error)}`);
    } finally {
      global.__sparHost = previous;
    }
    if (loaded === undefined || info === undefined) {
      throw new ExtensionError(`extension ${name}'s module isn't a Spar extension`);
    }
    checkInfo(id, loaded.info, "module");
    const memory = instance.exports["memory"];
    if (!(memory instanceof WebAssembly.Memory)) {
      throw new ExtensionError(`extension ${name}'s module exports no memory`);
    }
    loaded.attach(memory);
    return loaded;
  }
}

/** Checks that an extension is the one asked for, and speaks this protocol. */
export function checkInfo(id: string, info: ExtensionInfo, what: "module" | "helper"): void {
  const name = JSON.stringify(id);
  if (info.id !== id) {
    throw new ExtensionError(`extension ${name}'s ${what} is extension ${JSON.stringify(info.id)}`);
  }
  // The extension and this app need a version in common: v3, v4 and v5 only add to v2, so an
  // extension built for v2 runs in a v5 app.
  const [low, high] = info.protocol;
  const [oldest, newest] = [FrameHeader.oldestVersion, FrameHeader.protocolVersion];
  if (high < oldest || low > newest) {
    throw new ExtensionError(
      `extension ${name} speaks protocol ${low}...${high}, but this app speaks ${oldest}...${newest}`,
    );
  }
}

/** An extension's info from its JSON text, with anything malformed made harmless. */
export function parseInfo(text: string): ExtensionInfo {
  const value = JSON.parse(text) as Partial<ExtensionInfo>;
  return {
    id: typeof value.id === "string" ? value.id : "",
    protocol: Array.isArray(value.protocol) && value.protocol.length === 2 ? value.protocol : [0, 0],
    elements: Array.isArray(value.elements) ? value.elements.filter((element) => typeof element === "string") : [],
  };
}

async function sha256(bytes: ArrayBuffer): Promise<string> {
  // Browsers offer hashing only to secure contexts: HTTPS, or localhost.
  if (globalThis.crypto?.subtle === undefined) {
    throw new ExtensionError("this page isn't a secure context, so it can't check extensions' hashes");
  }
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** Loads an extension by id; the page's `ExtensionLoader`, or a stand-in in tests. */
export interface ExtensionSource {
  load(id: string): Promise<LoadedExtension>;
}

const SLOT_NAME = /^([a-z][a-z0-9-]*)\/([a-z][a-z0-9-]*)$/;

interface Slot {
  /** The instance's id, unique on the page. */
  readonly id: string;
  readonly name: string;
  input: string | null;
  /** The element inside the slot the instance renders into. */
  readonly root: Element;
  extension?: LoadedExtension;
  renderer?: Renderer;
  /** The status the slot last announced. A crash can fail a ready slot; nothing follows a failure. */
  status: "loading" | "ready" | "failed";
  gone: boolean;
}

/**
 * Runs the extension slots of an app's session: an instance for each, in an element of its own
 * inside the slot, with `spar-extension-status` events on the slot (`loading`, then `ready` or
 * `failed: <reason>`) and each event the instance emits as a `spar-extension-event`.
 *
 * Everything it does to the page happens in a microtask after the frame that caused it, so no
 * Swift code is re-entered while it's handing over a frame.
 */
export class Switchboard implements SlotObserver {
  private readonly source: ExtensionSource | undefined;
  private readonly slots = new Map<Element, Slot>();
  private nextID = 1;

  /** With no source, the page loads no extensions, and every slot fails. */
  constructor(source: ExtensionSource | undefined) {
    this.source = source;
  }

  update(states: readonly SlotState[]): void {
    queueMicrotask(() => {
      for (const state of states) {
        this.apply(state);
      }
    });
  }

  private apply(state: SlotState): void {
    const slot = this.slots.get(state.element);
    if (slot !== undefined && slot.name !== state.name) {
      this.remove(state.element, slot);
    }
    if (state.name === null) {
      return;
    }
    if (slot !== undefined && slot.name === state.name) {
      if (slot.input !== state.input) {
        slot.input = state.input;
        if (state.input !== null) {
          slot.renderer?.sendInput(state.input);
        }
      }
      return;
    }
    this.add(state.element, state.name, state.input);
  }

  private add(element: Element, name: string, input: string | null): void {
    const root = element.ownerDocument.createElement("div");
    root.className = "spar-extension-root";
    element.append(root);
    const slot: Slot = { id: `x${this.nextID++}`, name, input, root, status: "loading", gone: false };
    this.slots.set(element, slot);
    status(element, "loading");
    const match = SLOT_NAME.exec(name);
    if (match === null) {
      this.fail(element, slot, `${JSON.stringify(name)} isn't an extension element: it must be <extension id>/<element>`);
      return;
    }
    const [, id = "", elementName = ""] = match;
    if (this.source === undefined) {
      this.fail(element, slot, `this page loads no extensions, so it can't show ${JSON.stringify(name)}`);
      return;
    }
    this.source.load(id).then(
      (extension) => {
        if (slot.gone) {
          return;
        }
        if (extension.crashed !== undefined) {
          this.fail(element, slot, extension.crashed);
          return;
        }
        if (!extension.info.elements.includes(elementName)) {
          this.fail(element, slot, `extension ${JSON.stringify(id)} has no element ${JSON.stringify(elementName)}`);
          return;
        }
        this.watchCrash(extension);
        slot.extension = extension;
        slot.renderer = extension.open(
          slot.id,
          name,
          root,
          (json) => queueMicrotask(() => element.dispatchEvent(new CustomEvent("spar-extension-event", { detail: json }))),
          () => {
            if (slot.status === "loading") {
              slot.status = "ready";
              status(element, "ready");
            }
          },
        );
        if (slot.input !== null) {
          slot.renderer.sendInput(slot.input);
        }
      },
      (error: unknown) => {
        if (!slot.gone) {
          this.fail(element, slot, error instanceof Error ? error.message : String(error));
        }
      },
    );
  }

  /** Once per extension: a crash fails every slot that shows it. */
  private readonly watched = new WeakSet<LoadedExtension>();
  private watchCrash(extension: LoadedExtension): void {
    if (this.watched.has(extension)) {
      return;
    }
    this.watched.add(extension);
    extension.onCrash = (reason) => {
      for (const [element, slot] of this.slots) {
        if (slot.extension === extension) {
          this.fail(element, slot, reason);
        }
      }
    };
  }

  private fail(element: Element, slot: Slot, reason: string): void {
    if (slot.status === "failed") {
      return;
    }
    slot.status = "failed";
    status(element, `failed: ${reason}`);
  }

  private remove(element: Element, slot: Slot): void {
    slot.gone = true;
    this.slots.delete(element);
    if (slot.extension !== undefined && slot.renderer !== undefined) {
      slot.extension.close(slot.id, slot.renderer);
    }
    slot.root.remove();
  }
}

/** Announces a slot's status in a microtask, so statuses keep their order and never re-enter Swift. */
function status(element: Element, value: string): void {
  queueMicrotask(() => element.dispatchEvent(new CustomEvent("spar-extension-status", { detail: value })));
}
