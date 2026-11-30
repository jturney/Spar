import { type ExtensionOptions, ExtensionLoader, Switchboard } from "./extensions.ts";
import type { PluginRegistry } from "./registry.ts";
import { Renderer } from "./renderer.ts";

/** What `startSpar` needs from the page. */
export interface StartOptions {
  /** The container element the app renders into. */
  root: Element;
  /** Instantiates the app's Wasm module and runs its `main`, as the `init` PackageToJS generates does. */
  load: () => Promise<{ instance: WebAssembly.Instance }>;
  /** The plugin renderers available. Defaults to none. */
  registry?: PluginRegistry;
  /** The module URL of each plugin's renderer, by namespace, when no `registry` is given. */
  plugins?: Record<string, string>;
  /** Logs each view that re-renders, and why, to the console. Defaults to off. */
  logRenders?: boolean;
  /** Where the page loads extensions from. Without it, every extension slot fails. */
  extensions?: ExtensionOptions;
  /**
   * The JSON text of the sizes of the app's images, `{ "<name>": { "width", "height" } }`, which
   * Swift reads to lay out `Image("name")` before it loads. Without it, there are no assets.
   */
  assets?: string;
}

/** The object the Swift side finds at `globalThis.__sparHost`. */
interface SparHost {
  /** Swift registers the function that receives the renderer's messages. */
  connect(onMessage: (message: string) => void): void;
  /** Swift hands over one frame: `length` bytes at `pointer` in its memory. */
  receive(pointer: number, length: number): void;
  /** Whether Swift should log re-renders. */
  readonly logRenders: boolean;
  /** The JSON text of the app's images' sizes, if it has any. */
  readonly assets?: string;
}

/**
 * Loads a Spar app compiled to Wasm and connects it to a renderer for `root`.
 *
 * The app's `main` registers with the host object during loading; once loading is done, the
 * renderer sends `hello` and the app mounts. Frames are read in place from Wasm memory: the
 * renderer decodes each one before `receive` returns, so no view of the memory outlives a call,
 * and memory growth can't leave a stale view behind.
 */
export async function startSpar(options: StartOptions): Promise<Renderer> {
  let deliver: ((message: string) => void) | undefined;
  let memory: WebAssembly.Memory | undefined;
  let renderer: Renderer | undefined;
  const host: SparHost = {
    logRenders: options.logRenders ?? false,
    ...(options.assets === undefined ? {} : { assets: options.assets }),
    connect(onMessage) {
      deliver = onMessage;
    },
    receive(pointer, length) {
      if (renderer === undefined || memory === undefined) {
        throw new Error("Spar sent a frame before the renderer started");
      }
      renderer.receive(new Uint8Array(memory.buffer, pointer, length));
    },
  };
  (globalThis as { __sparHost?: SparHost }).__sparHost = host;

  const { instance } = await options.load();
  const exported = instance.exports["memory"];
  if (!(exported instanceof WebAssembly.Memory)) {
    throw new Error("the Wasm module exports no memory");
  }
  memory = exported;
  const send = deliver;
  if (send === undefined) {
    throw new Error("the app didn't connect to the host; is it a Spar App?");
  }
  const loader = options.extensions === undefined
    ? undefined
    : new ExtensionLoader(options.extensions, options.root.ownerDocument);
  renderer = new Renderer({
    root: options.root,
    send,
    slots: new Switchboard(loader),
    ...(options.registry === undefined ? {} : { registry: options.registry }),
    ...(options.plugins === undefined ? {} : { plugins: options.plugins }),
  });
  renderer.start();
  return renderer;
}
