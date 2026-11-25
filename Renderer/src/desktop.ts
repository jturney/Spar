import { Renderer } from "./renderer.ts";

/** The message channel WebKit gives a page whose host registered a handler named `spar`. */
interface WebKitChannel {
  postMessage(message: string): void;
}

/** What `startDesktop` needs from the page and the host. */
export interface DesktopOptions {
  /** The container element the app renders into. */
  root: Element;
  /** Delivers a message to Swift. Defaults to WebKit's `spar` message handler. */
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
}

/**
 * Runs the renderer in the desktop host's web view.
 *
 * Messages go to Swift through WebKit's message channel. Frames come back over a fetch the
 * renderer keeps open: the host answers it when frames are ready, with one or more whole frames
 * back to back, and the renderer applies them and asks for more. The bytes stay binary the whole
 * way.
 *
 * Resolves when the host closes the frame stream.
 */
export async function startDesktop(options: DesktopOptions): Promise<void> {
  const channel = (globalThis as { webkit?: { messageHandlers?: { spar?: WebKitChannel } } }).webkit
    ?.messageHandlers?.spar;
  const send = options.send ?? (channel === undefined ? undefined : (message: string) => channel.postMessage(message));
  if (send === undefined) {
    throw new Error("no Spar host: this page must be loaded by the desktop host");
  }
  const framesURL = options.framesURL ?? "app://spar/frames";
  const fetchFrames = options.fetchFrames ?? defaultFetch;
  const plugins = options.plugins ?? (await hostPlugins());
  const renderer = new Renderer({ root: options.root, send, plugins });
  renderer.start();
  for (;;) {
    let bytes: Uint8Array;
    try {
      bytes = await fetchFrames(framesURL);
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
