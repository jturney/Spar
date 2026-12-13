import { type SlotObserver, Session } from "./apply.ts";
import { decodeFrame } from "./decode.ts";
import type { FileOptions } from "./files.ts";
import type { URLOptions } from "./openurl.ts";
import { ensureIconSprite } from "./icons.ts";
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
  /**
   * Makes this renderer an extension instance's session, rendering into a slot the app gave it
   * rather than owning the page. Defaults to an app's session.
   */
  instance?: InstanceOptions;
  /** Runs the extension slots an app's frames make. Ignored for an extension instance's session. */
  slots?: SlotObserver;
  /** Where the app's file calls go, and how reads are answered, if not on this page alone (`files.ts`). */
  files?: FileOptions;
  /** Where the app's `openURL` calls go, if not to new tabs of this page (`openurl.ts`). */
  urls?: URLOptions;
  /** Whether the page can hide the app and show another page in its place, which `hello` tells the server (`docs/server.md`, "Suspending a session"). */
  suspends?: boolean;
  /** The page's time zone as an IANA name, or `undefined` if it has none. Defaults to the browser's own, from `Intl`. Tests set it. */
  timeZone?: () => string | undefined;
}

/** Which extension instance a session renders, and where its events go. */
export interface InstanceOptions {
  /** The instance's id, unique on the page. */
  id: string;
  /** The element it shows, `<extension id>/<element>`. */
  element: string;
  /** Receives the JSON text of each event the instance emits for the app. */
  emit: (json: string) => void;
}

/**
 * Applies patch frames from Swift to the DOM and sends events and errors back.
 *
 * Call `start()` once to send `hello`, then `receive()` for each frame. An extension
 * instance's session also forwards new inputs with `sendInput()`, and `end()` finishes it.
 */
export class Renderer {
  private readonly send: (message: string) => void;
  private readonly registry: PluginRegistry;
  private session: Session;
  private readonly options: RendererOptions;
  private readonly root: Element;
  private readonly instance: InstanceOptions | undefined;
  private ended = false;
  /** The time zone last sent to Swift, in `hello` or a `timeZone` message. */
  private reportedZone: string | undefined;
  /** Removes the focus and visibility listeners that watch for a new time zone, once they're added. */
  private stopWatchingZone: (() => void) | undefined;

  constructor(options: RendererOptions) {
    this.options = options;
    this.send = options.send;
    this.registry = options.registry ?? new PluginRegistry(options.plugins);
    this.root = options.root;
    this.instance = options.instance;
    options.root.classList.add("spar-root");
    ensureIconSprite(options.root);
    const embedding = options.instance === undefined ? undefined : { emit: options.instance.emit };
    this.session = this.newSession(embedding);
  }

  private newSession(embedding: { emit: (json: string) => void } | undefined): Session {
    const { root, send, slots, files, urls } = this.options;
    return new Session(root, send, this.registry, embedding, slots, files, urls);
  }

  /**
   * Removes everything the app rendered and forgets its nodes, strings and listeners, so nothing
   * of the app is left on the page, and starts over with an empty root, which the next frames
   * fill as a first mount does. An app's session only.
   */
  suspend(): void {
    if (this.instance !== undefined) {
      return;
    }
    this.session.close();
    this.session = this.newSession(undefined);
  }

  /** Sends the `hello` message Swift waits for before sending patches. */
  start(): void {
    const hello: Record<string, unknown> = {
      t: "hello",
      protocol: [FrameHeader.oldestVersion, FrameHeader.protocolVersion],
      plugins: this.registry.namespaces,
      platform: platformOf(this.root.ownerDocument.defaultView),
    };
    if (this.options.suspends === true) {
      hello["suspend"] = true;
    }
    // A reconnect says hello again, so Swift hears the zone again.
    this.reportedZone = this.currentZone();
    if (this.reportedZone !== undefined) {
      hello["timeZone"] = this.reportedZone;
    }
    this.watchTimeZone();
    if (this.instance === undefined) {
      // The location lets Swift start on a deep link: the path in the URL's fragment.
      hello["location"] = this.root.ownerDocument.defaultView?.location.hash ?? "";
    } else {
      hello["instance"] = this.instance.id;
      hello["element"] = this.instance.element;
    }
    this.send(JSON.stringify(hello));
  }

  /** The page's time zone, as an IANA name. */
  private currentZone(): string | undefined {
    if (this.options.timeZone !== undefined) {
      return this.options.timeZone();
    }
    try {
      return Intl.DateTimeFormat().resolvedOptions().timeZone;
    } catch {
      return undefined;
    }
  }

  /**
   * Tells Swift when the page's time zone has changed since it last said. A browser has no event
   * for it, so the page looks again when its window gets the focus and when its tab becomes
   * visible: a person who travels, or changes the system's zone, comes back to the page.
   */
  private watchTimeZone(): void {
    if (this.stopWatchingZone !== undefined) {
      return;
    }
    const document = this.root.ownerDocument;
    const view = document.defaultView;
    const onVisibility = () => {
      if (document.visibilityState === "visible") {
        this.checkTimeZone();
      }
    };
    const onFocus = () => this.checkTimeZone();
    view?.addEventListener("focus", onFocus);
    document.addEventListener("visibilitychange", onVisibility);
    this.stopWatchingZone = () => {
      view?.removeEventListener("focus", onFocus);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }

  private checkTimeZone(): void {
    const zone = this.currentZone();
    if (this.ended || zone === undefined || zone === this.reportedZone) {
      return;
    }
    this.reportedZone = zone;
    this.send(JSON.stringify({ t: "timeZone", timeZone: zone }));
  }

  /** The page is going away: URL requests the desktop app hasn't answered are answered not opened. */
  closeURLs(): void {
    this.session.closeURLs();
  }

  /** Sends an extension instance a new input, the JSON text of its value. */
  sendInput(json: string): void {
    if (this.instance !== undefined && !this.ended) {
      this.send(JSON.stringify({ t: "input", value: json }));
    }
  }

  /**
   * Ends an extension instance's session: tells Swift, and removes everything the session
   * rendered and every listener it added. Later frames are ignored.
   */
  end(): void {
    if (this.instance === undefined || this.ended) {
      return;
    }
    this.ended = true;
    this.stopWatchingZone?.();
    this.stopWatchingZone = undefined;
    this.send(JSON.stringify({ t: "end" }));
    this.session.close();
    this.root.classList.remove("spar-root");
    if (this.root.getAttribute("class") === "") {
      this.root.removeAttribute("class");
    }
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
    if (this.ended) {
      return [];
    }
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

/**
 * The platform the page runs on, as `hello` names it: `apple` on macOS and iOS, where a
 * shortcut's `.command` is ⌘, and `other` everywhere else, where it's Ctrl. A page that can't
 * tell, such as one without a navigator, is taken to be Apple's, as before the field existed.
 */
export function platformOf(window: Window | null | undefined): "apple" | "other" {
  const navigator = window?.navigator as (Navigator & { userAgentData?: { platform?: string } }) | undefined;
  const name = navigator?.userAgentData?.platform || navigator?.platform || "";
  if (name === "") {
    return "apple";
  }
  return /mac|iphone|ipad|ipod|ios/i.test(name) ? "apple" : "other";
}
