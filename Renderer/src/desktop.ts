import {
  checkInfo,
  ExtensionError,
  type ExtensionSource,
  LoadedExtension,
  parseInfo,
  Switchboard,
} from "./extensions.ts";
import { isEditableText } from "./contextmenus.ts";
import { Renderer } from "./renderer.ts";

/**
 * The message channel the host's web view gives the page: WebKit's handler named `spar`, on
 * macOS and Linux, or WebView2's `chrome.webview`, on Windows. The app's session posts each
 * message as is; an extension instance's session posts it with its session id, as
 * `{ session, message }`.
 */
interface NativeChannel {
  postMessage(message: string | { session: string; message: string }): void;
}

function nativeChannel(): NativeChannel | undefined {
  const scope = globalThis as {
    webkit?: { messageHandlers?: { spar?: NativeChannel } };
    chrome?: { webview?: NativeChannel };
  };
  return scope.webkit?.messageHandlers?.spar ?? scope.chrome?.webview;
}

/** What `startDesktop` needs from the page and the host. */
export interface DesktopOptions {
  /** The container element the app renders into. */
  root: Element;
  /** Delivers a message to Swift. Defaults to the web view's channel to the host. */
  send?: (message: string) => void;
  /** Where the next frames are fetched from. Defaults to the host's `app://spar/frames`. */
  framesURL?: string;
  /** Fetches the next frames; a parameter so tests can stand in for the host. */
  fetchFrames?: (url: string) => Promise<Uint8Array>;
  /**
   * The module URL of each plugin's renderer, by namespace. By default the host lists them in
   * `app://spar/plugins.json`.
   */
  plugins?: Record<string, string>;
  /** Delivers an extension instance's message to Swift. Defaults to the web view's channel. */
  post?: (session: string, message: string) => void;
  /** Fetches an extension's info and its instances' frames; a parameter so tests can stand in. */
  fetch?: (url: string) => Promise<Response>;
}

/**
 * Runs the renderer in the desktop host's web view.
 *
 * Messages go to Swift through the web view's message channel. Frames come back over a fetch the
 * renderer keeps open: the host answers it when frames are ready, with one or more whole frames
 * back to back, and the renderer applies them and asks for more. The bytes stay binary the whole
 * way.
 *
 * Resolves when the host closes the frame stream.
 */
export async function startDesktop(options: DesktopOptions): Promise<void> {
  const channel = nativeChannel();
  const send = options.send ?? (channel === undefined ? undefined : (message: string) => channel.postMessage(message));
  if (send === undefined) {
    throw new Error("no Spar host: this page must be loaded by the desktop host");
  }
  suppressWebViewMenu(options.root.ownerDocument);
  const plugins = options.plugins ?? (await hostPlugins());
  const post = options.post ??
    (channel === undefined ? () => {} : (session: string, message: string) => channel.postMessage({ session, message }));
  const extensions = new DesktopExtensionSource({ post, ...(options.fetch === undefined ? {} : { fetch: options.fetch }) });
  const renderer = new Renderer({ root: options.root, send, plugins, slots: new Switchboard(extensions) });
  renderer.start();
  await receiveFrames(renderer, options.framesURL ?? "app://spar/frames", options.fetchFrames ?? defaultFetch);
}

/**
 * Keeps the web view's own context menu (Reload, Back, Save As) out of a Spar window: a
 * `contextmenu` that nothing else handled is prevented, except on editable text, which keeps the
 * editing menu, and in a debug build, which keeps Inspect Element (the host marks it with
 * `data-spar-debug` on the root element). A `.contextMenu` area has already prevented its own.
 */
export function suppressWebViewMenu(document: Document): void {
  document.addEventListener("contextmenu", (event) => {
    if (event.defaultPrevented || document.documentElement.hasAttribute("data-spar-debug")) {
      return;
    }
    if (!isEditableText(event.target)) {
      event.preventDefault();
    }
  });
}

/**
 * The desktop host's extensions: the host checks and launches each one's helper when the page
 * asks for `app://spar/extensions/<id>.json`, and answers with what the helper said it is, or
 * with why it can't run. Each instance's messages go to the host tagged with its session, and
 * its frames come from its own held fetch, `app://spar/frames/<session>`, so the host relays
 * them without reading them. A stream that ends with status 500 carries the reason its
 * extension failed.
 */
export class DesktopExtensionSource implements ExtensionSource {
  private readonly post: (session: string, message: string) => void;
  private readonly fetchFrames: (url: string) => Promise<Response>;
  private readonly fetchInfo: (url: string) => Promise<Response>;
  /** Each extension is asked for once, so all its slots share it, and a crash fails them all. */
  private readonly loads = new Map<string, Promise<LoadedExtension>>();

  constructor(options: {
    post: (session: string, message: string) => void;
    fetch?: (url: string) => Promise<Response>;
  }) {
    this.post = options.post;
    const fetcher = options.fetch ?? ((url: string) => fetch(url, { cache: "no-store" }));
    this.fetchFrames = fetcher;
    this.fetchInfo = fetcher;
  }

  load(id: string): Promise<LoadedExtension> {
    let load = this.loads.get(id);
    if (load === undefined) {
      load = this.start(id);
      this.loads.set(id, load);
    }
    return load;
  }

  private async start(id: string): Promise<LoadedExtension> {
    const response = await this.fetchInfo(`app://spar/extensions/${encodeURIComponent(id)}.json`);
    const text = await response.text();
    if (!response.ok) {
      throw new ExtensionError(text || `extension ${JSON.stringify(id)} didn't start: ${response.status}`);
    }
    const info = parseInfo(text);
    checkInfo(id, info, "helper");
    const extension: LoadedExtension = new LoadedExtension(
      info,
      (instance, message) => this.post(instance, message),
      (instance) => void this.receive(extension, instance),
    );
    return extension;
  }

  /** Applies an instance's frames until its stream ends, failing the extension if it says so. */
  private async receive(extension: LoadedExtension, instance: string): Promise<void> {
    for (;;) {
      let response: Response;
      try {
        response = await this.fetchFrames(`app://spar/frames/${instance}`);
      } catch {
        return;
      }
      if (!response.ok) {
        extension.crash(await response.text());
        return;
      }
      const bytes = new Uint8Array(await response.arrayBuffer());
      if (bytes.length === 0) {
        return;
      }
      for (const frame of splitFrames(bytes)) {
        extension.receiveFrame(instance, frame);
      }
    }
  }
}

/** Applies frames from a held fetch until the stream ends: an error, or an empty answer. */
async function receiveFrames(
  renderer: Renderer,
  url: string,
  fetchFrames: (url: string) => Promise<Uint8Array>,
): Promise<void> {
  for (;;) {
    let bytes: Uint8Array;
    try {
      bytes = await fetchFrames(url);
    } catch {
      return;
    }
    if (bytes.length === 0) {
      return;
    }
    for (const frame of splitFrames(bytes)) {
      renderer.receive(frame);
    }
  }
}

/** The plugins the host serves; none if it lists none or can't be asked. */
async function hostPlugins(): Promise<Record<string, string>> {
  try {
    const response = await fetch("app://spar/plugins.json", { cache: "no-store" });
    return response.ok ? ((await response.json()) as Record<string, string>) : {};
  } catch {
    return {};
  }
}

async function defaultFetch(url: string): Promise<Uint8Array> {
  const response = await fetch(url, { cache: "no-store" });
  if (!response.ok) {
    throw new Error(`frame stream ended: ${response.status}`);
  }
  return new Uint8Array(await response.arrayBuffer());
}

/**
 * Splits back-to-back frames by the payload length in each header. A frame too short to have a
 * header, or one whose length runs past the bytes, is passed on whole for the renderer to reject
 * with the right error.
 */
export function splitFrames(bytes: Uint8Array): Uint8Array[] {
  const frames: Uint8Array[] = [];
  let offset = 0;
  while (offset < bytes.length) {
    const remaining = bytes.length - offset;
    if (remaining < 8) {
      frames.push(bytes.subarray(offset));
      break;
    }
    const view = new DataView(bytes.buffer, bytes.byteOffset + offset, 8);
    const length = 8 + view.getUint32(4, true);
    if (length > remaining) {
      frames.push(bytes.subarray(offset));
      break;
    }
    frames.push(bytes.subarray(offset, offset + length));
    offset += length;
  }
  return frames;
}
