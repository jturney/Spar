import { Session } from "./apply.ts";
import { decodeFrame } from "./decode.ts";
import { FrameHeader, ProtocolError } from "./protocol.ts";
import { PluginRegistry } from "./registry.ts";

/** What a renderer needs from its host. */
export interface RendererOptions {
  /**
   * The container element; it is node 1, the root mount point. The renderer adds the class
   * `spar-root`, which lays out its content as `docs/layout.md` describes; its size is up to the
   * page.
   */
  root: Element;
  /** Delivers a UTF-8 JSON message to Swift. */
  send: (message: string) => void;
  /** The plugin renderers available. Defaults to none. */
  registry?: PluginRegistry;
  /** The module URL of each plugin's renderer, by namespace, when no `registry` is given. */
  plugins?: Record<string, string>;
}

/**
 * Applies patch frames from Swift to the DOM and sends events and errors back.
 *
 * Call `start()` once to send `hello`, then `receive()` for each frame.
 */
export class Renderer {
  private readonly send: (message: string) => void;
  private readonly registry: PluginRegistry;
  private readonly session: Session;
  private readonly root: Element;

  constructor(options: RendererOptions) {
    this.send = options.send;
    this.registry = options.registry ?? new PluginRegistry(options.plugins);
    this.root = options.root;
    options.root.classList.add("spar-root");
    this.session = new Session(options.root, options.send, this.registry);
  }

  /** Sends the `hello` message Swift waits for before sending patches. */
  start(): void {
    const version = FrameHeader.protocolVersion;
    // The location lets Swift start on a deep link: the path in the URL's fragment.
    const location = this.root.ownerDocument.defaultView?.location.hash ?? "";
    this.send(
      JSON.stringify({ t: "hello", protocol: [version, version], plugins: this.registry.namespaces, location }),
    );
  }

  /**
   * Applies one frame, all or nothing.
   *
   * A frame that fails to decode, or holds any op that cannot be applied, changes nothing and is
   * reported in one `error` message. A DOM property assignment that throws is skipped and
   * reported after the rest of the frame is applied.
   *
   * @returns the errors reported, empty when the frame applied cleanly.
   */
  receive(frame: Uint8Array): ProtocolError[] {
    let errors: ProtocolError[];
    try {
      const { ops, offsets } = decodeFrame(frame);
      const newStrings = this.session.validate(ops, offsets);
      errors = this.session.commit(ops, offsets, newStrings);
    } catch (error) {
      if (!(error instanceof ProtocolError)) {
        throw error;
      }
      errors = [error];
    }
    for (const error of errors) {
      this.send(JSON.stringify({ t: "error", code: error.code, offset: error.offset, detail: error.message }));
    }
    return errors;
  }
}
