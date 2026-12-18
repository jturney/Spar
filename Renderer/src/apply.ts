/**
 * Applies decoded frames to the DOM.
 *
 * A frame is validated in full against a staged view of the node model before anything is
 * touched, so a frame with any bad op leaves the DOM and the string table exactly as they were.
 * `docs/protocol.md` ("Renderer semantics") states the rules checked here.
 */
import { eventMessage, type InputState } from "./events.ts";
import { type Op, ProtocolError, type Value } from "./protocol.ts";
import { ClippedText } from "./clipped-text.ts";
import { ViewsThatFit } from "./fits.ts";
import { Menus } from "./menus.ts";
import { HeldReports } from "./held-reports.ts";
import { SearchFields } from "./searchfields.ts";
import { Sliders } from "./sliders.ts";
import { TextEditors } from "./texteditors.ts";
import { Popovers } from "./popovers.ts";
import { Lists } from "./lists.ts";
import { ContextMenus } from "./contextmenus.ts";
import { RadioGroups } from "./radiogroups.ts";
import { Toolbars } from "./toolbars.ts";
import { Tooltips } from "./tooltips.ts";
import { Drags } from "./drag.ts";
import { HOVER_EVENTS, HoverReports, hoverIsHeard } from "./hover.ts";
import { FILE_CALLS, type FileOptions, PageFiles } from "./files.ts";
import { PageURLs, type URLOptions } from "./openurl.ts";
import { Motion } from "./motion.ts";
import { LayoutOverlay } from "./overlay.ts";
import { type PluginRegistry, pluginTag } from "./registry.ts";
import { SCROLL_ALIGNMENTS, type ScrollAlignment, type ScrollBox, scrollWithinNearest } from "./scroll.ts";
import { PDF_ATTRIBUTE, PDFViewers } from "./pdf.ts";
import { ScrollPositions } from "./scrollposition.ts";
import { Taps } from "./taps.ts";
import { TextLinks } from "./textlinks.ts";

/** The id of the root mount point, the container element the renderer is given. */
export const ROOT_NODE = 1;

const SVG_NAMESPACE = "http://www.w3.org/2000/svg";
const HTML_KIND = /^[a-z][a-z0-9-]*$/;
const SVG_KIND = /^svg:[a-zA-Z][a-zA-Z0-9-]*$/;
const PLUGIN_KIND = /^([a-z][a-z0-9-]*)\/[a-z][a-z0-9-]*$/;
const FORBIDDEN_KINDS = new Set(["script", "iframe", "object", "embed", "base", "link", "meta", "style"]);
const ATTRIBUTE_NAME = /^[A-Za-z_:][-A-Za-z0-9_:.]*$/;
const PROPERTY_NAME = /^[A-Za-z_$][A-Za-z0-9_$]*$/;
const FORBIDDEN_PROPERTIES = new Set(["innerhtml", "outerhtml", "srcdoc"]);
const URL_NAMES = new Set(["href", "xlink:href", "src", "action", "formaction"]);
const METHODS = new Set([
  "focus", "blur", "scrollIntoView", "select", "pushHistory", "replaceHistory", "showModal", "close",
  "showPopover", "hidePopover",
]);
/** The controls that take the focus, for finding the one a click was on. */
/** The properties that change where a range input's thumb is, and so how much of its track is filled. */
const SLIDER_PROPS = new Set(["type", "min", "max", "step", ".value"]);
const FOCUSABLE = "button, input, textarea, select, a[href], [tabindex]";
/** Methods only a `dialog` takes. */
const DIALOG_METHODS = new Set(["showModal", "close"]);
/** Methods only an element with a `popover` attribute takes. */
const POPOVER_METHODS = new Set(["showPopover", "hidePopover"]);
/** Methods only an app's root takes: they act on the page's history, not on an element. */
const ROOT_METHODS = new Set(["pushHistory", "replaceHistory"]);
/** The file calls, which only an app's root takes too (`files.ts`). */
const FILE_METHODS = new Set(Object.keys(FILE_CALLS));
/** The method that opens a URL, which only an app's root takes too (`openurl.ts`). */
const OPEN_URL_METHOD = "openURL";
/** The method that gives a PDF viewer a chunk of its document (`pdf.ts`). */
const PDF_METHOD = "loadPDF";
/** The method only an extension instance's root takes: it sends an event to the app. */
const EMIT_METHOD = "emitEvent";
const TEXT_INPUT_KINDS = new Set(["input", "textarea"]);
const TEXT_KIND = "#text";
const ROOT_KIND = "#root";

interface Listener {
  handler: number;
  listener: (event: Event) => void;
  /** What the listener is attached to: the node, or the document for the root's key events. */
  target: Pick<EventTarget, "removeEventListener">;
}

/**
 * The name of a key combination, as Swift lists shortcuts in the root's `data-spar-shortcuts`:
 * the held modifiers in the order alt, ctrl, meta, shift, then the key, joined with `+`. A
 * single character is lowercased; Space is `space`, and other keys use their DOM `key` value,
 * lowercased (`enter`, `escape`, `backspace`).
 */
export function shortcutName(
  event: Pick<KeyboardEvent, "key" | "code" | "altKey" | "ctrlKey" | "metaKey" | "shiftKey">,
): string {
  const parts: string[] = [];
  if (event.altKey) parts.push("alt");
  if (event.ctrlKey) parts.push("ctrl");
  if (event.metaKey) parts.push("meta");
  if (event.shiftKey) parts.push("shift");
  // On macOS, Option turns a letter or digit into another character (Option-L is "¬"), so with
  // Option held, those keys are named by the key pressed.
  const physical = event.altKey ? /^(?:Key([A-Z])|Digit([0-9]))$/.exec(event.code ?? "") : null;
  const key = physical ? (physical[1] ?? physical[2] ?? "").toLowerCase() : event.key;
  parts.push(key === " " ? "space" : key.toLowerCase());
  return parts.join("+");
}

function isListedShortcut(root: Element, event: KeyboardEvent): boolean {
  const listed = (root.getAttribute("data-spar-shortcuts") ?? "").split(" ");
  return listed.includes(shortcutName(event));
}

/** Editing combinations a text field always keeps: select all, copy, cut, paste, undo, redo. */
const EDITING_KEYS = new Set(["a", "c", "v", "x", "z", "y"]);

/**
 * Whether a focused text field needs this key itself: any key without Command, Control or
 * Option, and the editing combinations.
 */
function fieldKeepsKey(event: KeyboardEvent): boolean {
  const target = event.target as { localName?: string; isContentEditable?: boolean } | null;
  const isTextField =
    target?.localName === "input" || target?.localName === "textarea" || target?.isContentEditable === true;
  if (!isTextField) {
    return false;
  }
  if (!event.metaKey && !event.ctrlKey && !event.altKey) {
    return true;
  }
  return (event.metaKey || event.ctrlKey) && EDITING_KEYS.has(event.key.toLowerCase());
}

interface NodeRecord extends InputState {
  readonly dom: Element | Text;
  /** The element kind as sent (`div`, `svg:path`), `#text`, or `#root`. */
  readonly kind: string;
  parent: number;
  readonly children: Set<number>;
  readonly listeners: Map<string, Listener>;
}

/** The part of a node that validation needs. */
interface NodeShape {
  readonly kind: string;
}

/** A slot an app's frames made, as its attributes stand after a frame. */
export interface SlotState {
  readonly element: Element;
  /** Its `data-spar-extension`, or `null` once the slot is gone: removed, or the attribute is. */
  readonly name: string | null;
  /** Its `data-spar-input`, the input's JSON text, or `null` if it has none. */
  readonly input: string | null;
}

/** Hears about the extension slots in an app's session. */
export interface SlotObserver {
  /** Called after a frame that changed slots, with each changed slot's new state. */
  update(slots: readonly SlotState[]): void;
}

/**
 * What a session that renders an extension instance into a slot needs: where its root's
 * `emitEvent` calls go.
 */
export interface Embedding {
  /** Receives the JSON text of an event the instance emits. */
  emit(json: string): void;
}

/**
 * The renderer's side of a session: the node model and the string table.
 *
 * An app's session owns the page: its root's title, history and overlay act on the document,
 * and its root's key listeners hear the whole document. An extension instance's session, with
 * an `Embedding`, owns only its root: none of those reach the page, its root's key listeners
 * hear only keys inside it, and its root takes `emitEvent` instead.
 */
export class Session {
  /** Records for nodes that exist; removed nodes are forgotten. */
  readonly nodes = new Map<number, NodeRecord>();
  /** Every id ever created, since ids are never reused. `0` means "none" and is never valid. */
  readonly usedIDs = new Set<number>([0, ROOT_NODE]);
  readonly strings: string[] = [];
  private readonly document: Document;
  private readonly send: (message: string) => void;
  private readonly registry: PluginRegistry;
  /** The element last clicked, a dialog's opener when nothing has the focus. */
  private lastClicked: Element | null = null;
  /** Where each open dialog returns the focus when it closes. */
  private readonly openers = new WeakMap<Element, Element>();
  /** The plugins whose renderers have started loading. */
  private readonly startedPlugins = new Set<string>();
  /** Calls on plugin elements waiting for their element to be defined, chained in order. */
  private readonly pendingCalls = new WeakMap<Element, Promise<void>>();
  /** The layout overlay, while the root's `data-spar-overlay` asks for it. */
  private overlay: LayoutOverlay | null = null;
  /** Watches the elements Swift listens to for `resize`, created when the first one is. */
  private resizeObserver: ResizeObserver | null = null;
  /** The handler for each watched element. */
  private readonly resizeHandlers = new Map<Element, number>();
  /** Set for an extension instance's session. */
  private readonly embedding: Embedding | undefined;
  /** Records the last click, for `showModal`. */
  private readonly clickListener: (event: Event) => void;
  /** Hears about extension slots, in an app's session. */
  private readonly slots: SlotObserver | undefined;
  /** Each element that has been a slot, by node id, and those a frame changed. */
  private readonly slotNodes = new Map<Element, number>();
  private readonly changedSlots = new Set<Element>();
  /** The attributes and styles frames set on the root, removed when the session closes. */
  private readonly rootAttributes = new Set<string>();
  private readonly rootStyles = new Set<string>();
  /** Animated segments, entering and leaving elements. */
  private readonly motion: Motion;
  /** The menus in this session's root, which the renderer opens and moves through itself. */
  private readonly menus: Menus;
  /** The `input` reports controls are holding back, sent before any other message. */
  private readonly held = new HeldReports();
  /** Whether held reports are being sent, so the messages they build don't flush again. */
  private flushing = false;
  /** Coalesces the reports of range inputs and tells Swift where an edit begins and ends. */
  private readonly sliders: Sliders;
  /** Debounces search fields, clears them and tells Swift when Enter submits one. */
  private readonly searchFields: SearchFields;
  /** Grows a text editor with its text where the engine does not do it in CSS. */
  private readonly textEditors: TextEditors;
  /** Opens the context menus in this session's root, through `menus`. */
  private readonly contextMenus: ContextMenus;
  /** The arrow keys of the radio groups in this session's root. */
  private readonly radioGroups: RadioGroups;
  /** The arrow keys of the toolbars in this session's root. */
  private readonly toolbars: Toolbars;
  /** The shared tooltip that shows `.help`. */
  private readonly tooltips: Tooltips;
  /** Drags between the draggable views and drop destinations in this session's root. */
  private readonly drags: Drags;
  /** What Swift has heard of hover, and the events a drag held back. */
  private readonly hovers = new HoverReports();
  /** Opens, places and dismisses the popovers in this session's root. */
  private readonly popovers: Popovers;
  /** The keyboard, focus and clicks of the selectable lists in this session's root. */
  private readonly lists: Lists;
  /** Titles the texts a line limit cut with their full text. */
  private readonly clippedText: ClippedText;
  /** Shows the first child of each ViewThatFits that fits the space it is offered. */
  private readonly fits: ViewsThatFit;
  private readonly taps: Taps;
  private readonly scrollPositions: ScrollPositions;
  private readonly textLinks: TextLinks;
  private readonly pdfs: PDFViewers;
  /** The elements Swift listens on for clicks, which a tap around them leaves alone. */
  private readonly clickHeard = new WeakSet<Element>();
  /** The files the app opens and saves through the page, made when it first asks. */
  private files: PageFiles | undefined;
  private readonly fileOptions: FileOptions | undefined;
  /** The URLs the app opens through the page, made when it first asks. */
  private urls: PageURLs | undefined;
  private readonly urlOptions: URLOptions | undefined;

  constructor(
    root: Element,
    send: (message: string) => void,
    registry: PluginRegistry,
    embedding?: Embedding,
    slots?: SlotObserver,
    files?: FileOptions,
    urls?: URLOptions,
  ) {
    this.document = root.ownerDocument;
    this.fileOptions = files;
    this.urlOptions = urls;
    // A held report goes before any other message, so Swift never hears of an event before the
    // text or position it follows.
    this.send = (message) => {
      if (!this.flushing) {
        this.flushing = true;
        try {
          this.held.flushAll(performance.now());
        } finally {
          this.flushing = false;
        }
      }
      send(message);
    };
    this.registry = registry;
    this.embedding = embedding;
    this.slots = embedding === undefined ? slots : undefined;
    this.nodes.set(ROOT_NODE, record(root, ROOT_KIND));
    this.motion = new Motion({ send: this.send }, root);
    this.menus = new Menus(root, embedding === undefined);
    this.sliders = new Sliders(root, undefined, this.held);
    this.searchFields = new SearchFields(root, this.held);
    this.textEditors = new TextEditors(root);
    this.contextMenus = new ContextMenus(root, this.menus);
    this.radioGroups = new RadioGroups(root);
    this.toolbars = new Toolbars(root);
    this.tooltips = new Tooltips(root);
    this.drags = new Drags(root);
    this.drags.onEnd = (isOver) => this.hovers.reconcile(isOver);
    this.popovers = new Popovers(root);
    this.lists = new Lists(root);
    this.clippedText = new ClippedText(this.document);
    this.fits = new ViewsThatFit(root);
    this.taps = new Taps(root, (element) => this.clickHeard.has(element));
    this.scrollPositions = new ScrollPositions(root);
    this.textLinks = new TextLinks(root);
    this.pdfs = new PDFViewers(root);
    // WebKit doesn't focus a button that is clicked, so a dialog it opens would have nowhere to
    // return the focus; the clicked element stands in.
    this.clickListener = (event) => {
      // The click lands on the label inside a button; the focusable control around it counts.
      const target = event.target as Element | null;
      this.lastClicked = target?.closest?.(FOCUSABLE) ?? target;
    };
    this.document.addEventListener("click", this.clickListener, true);
  }

  /** Whether this session renders an extension instance rather than an app. */
  get isEmbedded(): boolean {
    return this.embedding !== undefined;
  }

  /** Answers the URL requests the desktop app hasn't answered as not opened. */
  closeURLs(): void {
    this.urls?.close();
  }

  /**
   * Ends the session: removes everything it rendered and every listener it added, so nothing
   * of it is left on the page.
   */
  close(): void {
    const root = this.nodes.get(ROOT_NODE);
    if (root === undefined) {
      return;
    }
    for (const child of root.children) {
      this.nodes.get(child)?.dom.remove();
    }
    this.forget(ROOT_NODE);
    const element = root.dom as Element;
    for (const name of this.rootAttributes) {
      element.removeAttribute(name);
    }
    for (const name of this.rootStyles) {
      (element as HTMLElement).style.removeProperty(name);
    }
    if (this.rootStyles.size > 0 && element.getAttribute("style") === "") {
      element.removeAttribute("style");
    }
    this.document.removeEventListener("click", this.clickListener, true);
    this.closeURLs();
    this.motion.close();
    this.menus.close();
    this.sliders.close();
    this.searchFields.close();
    this.textEditors.close();
    this.contextMenus.close();
    this.radioGroups.close();
    this.toolbars.close();
    this.tooltips.close();
    this.drags.onEnd = null;
    this.drags.close();
    this.popovers.close();
    this.lists.close();
    this.clippedText.close();
    this.fits.close();
    this.taps.close();
    this.scrollPositions.close();
    this.textLinks.close();
    this.pdfs.close();
    this.resizeObserver?.disconnect();
    this.resizeObserver = null;
    this.overlay?.remove();
    this.overlay = null;
  }

  /**
   * Validates a whole frame without changing anything.
   *
   * @returns the strings the frame defines, to pass to `commit`.
   * @throws {ProtocolError} for the first op that cannot be applied.
   */
  validate(ops: readonly Op[], offsets: readonly number[]): string[] {
    const stage = new Stage(this);
    ops.forEach((op, index) => stage.check(op, offsets[index] ?? 0));
    return stage.newStrings;
  }

  /**
   * Applies a validated frame.
   *
   * @returns errors from DOM property assignments that threw. Those assignments are skipped;
   *   the rest of the frame is applied.
   */
  commit(ops: readonly Op[], offsets: readonly number[], newStrings: readonly string[]): ProtocolError[] {
    this.strings.push(...newStrings);
    const failures: ProtocolError[] = [];
    ops.forEach((op, index) => {
      const failure = this.applyOp(op, offsets[index] ?? 0);
      if (failure) {
        failures.push(failure);
      }
    });
    this.motion.finishFrame();
    this.reportSlots();
    return failures;
  }

  /** Tells the slot observer how each slot the frame changed stands now. */
  private reportSlots(): void {
    if (this.changedSlots.size === 0) {
      return;
    }
    const states: SlotState[] = [];
    for (const element of this.changedSlots) {
      const id = this.slotNodes.get(element);
      const exists = id !== undefined && this.nodes.get(id)?.dom === element;
      const name = exists ? element.getAttribute("data-spar-extension") : null;
      states.push({ element, name, input: name === null ? null : element.getAttribute("data-spar-input") });
      if (name === null) {
        this.slotNodes.delete(element);
      }
    }
    this.changedSlots.clear();
    this.slots?.update(states);
  }

  private string(sid: number): string {
    return this.strings[sid - 1] ?? "";
  }

  private node(id: number): NodeRecord {
    const node = this.nodes.get(id);
    if (!node) {
      // Validation guarantees every id an applied op names exists.
      throw new Error(`renderer invariant broken: node ${id} missing after validation`);
    }
    return node;
  }

  private element(id: number): Element {
    return this.node(id).dom as Element;
  }

  /**
   * Loads a plugin's renderer unless its element is already defined, starting each plugin's
   * load once; reports a failure once.
   */
  private loadPlugin(namespace: string, tag: string): void {
    const registry = this.document.defaultView?.customElements;
    if (registry?.get(tag) !== undefined || this.startedPlugins.has(namespace)) {
      return;
    }
    this.startedPlugins.add(namespace);
    this.registry.load(namespace).catch((error: unknown) => {
      const reason = error instanceof Error ? error.message : String(error);
      this.send(JSON.stringify({
        t: "error",
        code: "pluginLoadFailed",
        offset: 0,
        detail: `the renderer for plugin ${JSON.stringify(namespace)} didn't load: ${reason}`,
      }));
    });
  }

  /**
   * Calls a method a plugin element defines. Before the element is defined, the call waits,
   * behind any earlier ones for the same element, so calls always run in order.
   */
  private callPluginElement(element: Element, method: string, args: JSValue[]): void {
    const registry = this.document.defaultView?.customElements;
    const call = () => {
      const target = (element as unknown as Record<string, unknown>)[method];
      if (typeof target === "function") {
        (target as (...values: JSValue[]) => unknown).apply(element, args);
      }
    };
    const earlier = this.pendingCalls.get(element);
    const defined = registry?.get(element.localName) !== undefined;
    if (defined && earlier === undefined) {
      call();
      return;
    }
    const ready = earlier ?? registry?.whenDefined(element.localName).then(() => undefined) ?? Promise.resolve();
    const next = ready.then(call);
    this.pendingCalls.set(element, next);
    void next.finally(() => {
      if (this.pendingCalls.get(element) === next) {
        this.pendingCalls.delete(element);
      }
    });
  }

  private watchSize(element: Element, handler: number): void {
    if (this.resizeObserver === null) {
      const Observer = this.document.defaultView?.ResizeObserver;
      if (Observer === undefined) {
        return;
      }
      this.resizeObserver = new Observer((entries) => this.reportSizes(entries));
    }
    this.resizeHandlers.set(element, handler);
    this.resizeObserver.observe(element);
  }

  private unwatchSize(element: Element): void {
    this.resizeHandlers.delete(element);
    this.resizeObserver?.unobserve(element);
  }

  /**
   * Sends the sizes that changed in one rendering frame as one message. An element that isn't
   * rendered, such as one on a hidden screen, isn't reported, so it keeps its last size.
   */
  private reportSizes(entries: readonly ResizeObserverEntry[]): void {
    const sizes: { h: number; width: number; height: number }[] = [];
    for (const entry of entries) {
      const handler = this.resizeHandlers.get(entry.target);
      if (handler === undefined || entry.target.getClientRects().length === 0) {
        continue;
      }
      sizes.push({ h: handler, width: entry.contentRect.width, height: entry.contentRect.height });
    }
    if (sizes.length > 0) {
      this.send(JSON.stringify({ t: "sizes", sizes }));
    }
  }

  private applyOp(op: Op, offset: number): ProtocolError | undefined {
    switch (op.op) {
      case "defineString":
        return;
      case "create": {
        const kind = this.string(op.kind);
        const plugin = PLUGIN_KIND.exec(kind);
        if (plugin !== null) {
          // A plugin's custom element: patches apply to it at once, and it upgrades in place
          // when its renderer, loaded the first time one is created, defines it.
          const element = this.document.createElement(pluginTag(kind));
          this.nodes.set(op.node, record(element, kind));
          this.usedIDs.add(op.node);
          this.motion.noteCreated(element);
          this.loadPlugin(plugin[1] ?? "", pluginTag(kind));
          return;
        }
        const dom = kind === "svg"
          ? this.document.createElementNS(SVG_NAMESPACE, "svg")
          : kind.startsWith("svg:")
            ? this.document.createElementNS(SVG_NAMESPACE, kind.slice(4))
            : this.document.createElement(kind);
        this.nodes.set(op.node, record(dom, kind));
        this.usedIDs.add(op.node);
        this.motion.noteCreated(dom);
        return;
      }
      case "createText":
        this.nodes.set(op.node, record(this.document.createTextNode(this.string(op.text)), TEXT_KIND));
        this.usedIDs.add(op.node);
        return;
      case "setText":
        (this.node(op.node).dom as Text).data = this.string(op.text);
        return;
      case "setProp": {
        const key = this.string(op.key);
        const element = this.element(op.node);
        if (this.slots !== undefined && (key === "data-spar-extension" || key === "data-spar-input")) {
          this.slotNodes.set(element, op.node);
          this.changedSlots.add(element);
        }
        return this.setProp(element, key, this.jsValue(op.value), offset);
      }
      case "setStyle": {
        const style = (this.element(op.node) as HTMLElement).style;
        const key = this.string(op.key);
        if (op.node === ROOT_NODE) {
          this.rootStyles.add(key);
        }
        const value = this.jsValue(op.value);
        if (value === null) {
          style.removeProperty(key);
        } else {
          style.setProperty(key, String(value));
        }
        return;
      }
      case "setClass":
        if (op.node === ROOT_NODE) {
          this.rootAttributes.add("class");
        }
        this.element(op.node).setAttribute("class", this.string(op.classes));
        return;
      case "insert": {
        const parent = this.node(op.parent);
        const child = this.node(op.child);
        const before = op.before === 0 ? null : this.node(op.before).dom;
        parent.dom.insertBefore(child.dom, before);
        this.nodes.get(child.parent)?.children.delete(op.child);
        parent.children.add(op.child);
        child.parent = op.parent;
        if (child.kind !== TEXT_KIND) {
          this.motion.inserted(child.dom as Element, parent.dom as Element);
        }
        return;
      }
      case "remove": {
        const node = this.node(op.node);
        node.dom.remove();
        this.nodes.get(node.parent)?.children.delete(op.node);
        this.forget(op.node);
        return;
      }
      case "listen": {
        const node = this.node(op.node);
        const kind = this.string(op.event);
        const existing = node.listeners.get(kind);
        if (existing) {
          existing.target.removeEventListener(kind, existing.listener);
        }
        const handler = op.handler;
        const element = node.dom as Element;
        if (kind === "resize") {
          // Sizes: one observer for every watched element, reporting in one message per frame.
          this.watchSize(element, handler);
          const target = { removeEventListener: () => this.unwatchSize(element) };
          node.listeners.set(kind, { handler, listener: () => {}, target });
          return;
        }
        if (kind === "cancel" && node.kind === "dialog") {
          // Escape: the browser never closes a dialog by itself, so Swift decides every time.
          // Both the key and the `cancel` event it would cause are stopped, since Chromium
          // closes a dialog on a second Escape even when `cancel` is prevented; an inner
          // dialog's Escape stops there, so the one behind doesn't see it.
          const listener = (event: Event) => {
            if (event.type === "keydown") {
              const keyboard = event as KeyboardEvent;
              if (keyboard.key !== "Escape" || keyboard.isComposing || keyboard.defaultPrevented) {
                return;
              }
              keyboard.stopPropagation();
            }
            event.preventDefault();
            this.send(eventMessage(handler, kind, event, element, node));
          };
          element.addEventListener("keydown", listener);
          element.addEventListener("cancel", listener);
          const target = {
            removeEventListener: () => {
              element.removeEventListener("keydown", listener);
              element.removeEventListener("cancel", listener);
            },
          };
          node.listeners.set(kind, { handler, listener, target });
          return;
        }
        if (HOVER_EVENTS.has(kind)) {
          // A mouse or pen over the view; never a finger, and nothing while a drag runs.
          const send = () => this.send(JSON.stringify({ t: "event", h: handler, kind }));
          this.hovers.listen(element, kind, send);
          const listener = (event: Event) => {
            if (!hoverIsHeard(event, false)) {
              return;
            }
            if (this.drags.isDragging) {
              // Kept for when the drag ends, which tells Swift if the pointer's place changed.
              this.hovers.hold(element);
              return;
            }
            if (this.hovers.report(element, kind)) {
              send();
            }
          };
          node.dom.addEventListener(kind, listener);
          node.listeners.set(kind, { handler, listener, target: node.dom });
          return;
        }
        if (kind === "spar-submit" && element.localName === "input") {
          // Return in a single-line text field. A key that belongs to an input method's
          // composition is not a submit: Chromium and Firefox set `isComposing`, and Safari ends
          // the composition first and marks the key with `keyCode` 229. Any text typed has been
          // reported already, in order, since each edit is sent as it is made.
          // A search field is told apart when the key is pressed, not here: its type and class may
          // come after this op, and its module dispatches `spar-submit` itself, with the held text
          // sent first, which the second listener forwards.
          const listener = (event: Event) => {
            const keyboard = event as KeyboardEvent;
            if (
              this.searchFields.isSearch(element) || keyboard.key !== "Enter" || keyboard.isComposing || keyboard.keyCode === 229 ||
              keyboard.defaultPrevented || keyboard.shiftKey || keyboard.ctrlKey || keyboard.altKey || keyboard.metaKey
            ) {
              return;
            }
            keyboard.preventDefault();
            this.send(eventMessage(handler, kind, new Event(kind), element, node));
          };
          const submitted = (event: Event) => {
            if (this.searchFields.isSearch(element)) {
              this.send(eventMessage(handler, kind, event, element, node));
            }
          };
          element.addEventListener("keydown", listener);
          element.addEventListener("spar-submit", submitted);
          // The listeners are on `keydown` and `spar-submit`, so unlistening removes both.
          const target = {
            removeEventListener: () => {
              element.removeEventListener("keydown", listener);
              element.removeEventListener("spar-submit", submitted);
            },
          };
          node.listeners.set(kind, { handler, listener, target });
          return;
        }
        if (op.node === ROOT_NODE && kind === "popstate" && !this.isEmbedded) {
          // The browser's back and forward buttons: heard from the window, forwarding the
          // index Swift gave the history entry.
          const target = this.document.defaultView;
          if (target === null) {
            return;
          }
          const listener = (event: Event) => this.send(eventMessage(handler, kind, event, element, node));
          target.addEventListener(kind, listener);
          node.listeners.set(kind, { handler, listener, target });
          return;
        }
        if (op.node === ROOT_NODE && (kind === "keydown" || kind === "keyup")) {
          // The app's keyboard shortcuts: heard from the whole document, so they work when
          // nothing has focus, and forwarded only for the combinations Swift has listed. An
          // extension instance hears only the keys pressed inside it.
          const target: EventTarget = this.isEmbedded ? element : this.document;
          const listener = (event: Event) => {
            const keyboard = event as KeyboardEvent;
            if (!isListedShortcut(element, keyboard) || fieldKeepsKey(keyboard)) {
              return;
            }
            keyboard.preventDefault();
            this.send(eventMessage(handler, kind, event, element, node));
          };
          target.addEventListener(kind, listener);
          node.listeners.set(kind, { handler, listener, target });
          return;
        }
        const listener = (event: Event) => {
          const message = () => this.send(eventMessage(handler, kind, event, element, node));
          if (kind === "input" && this.sliders.isRange(element)) {
            // A slider's reports are held and sent once a frame; the message is built when it
            // goes, from the element's value then.
            this.sliders.report(element, message);
          } else if (kind === "input" && this.searchFields.isSearch(element) && this.searchFields.debounce(element) > 0) {
            // A debounced search field's report waits for the quiet time, or for anything else
            // the renderer sends first.
            this.searchFields.report(element, message);
          } else {
            message();
          }
        };
        node.dom.addEventListener(kind, listener);
        node.listeners.set(kind, { handler, listener, target: node.dom });
        if (kind === "click") {
          // A tap around this element leaves its clicks to it.
          this.clickHeard.add(element);
        }
        return;
      }
      case "unlisten": {
        const node = this.node(op.node);
        const kind = this.string(op.event);
        const existing = node.listeners.get(kind);
        if (existing) {
          existing.target.removeEventListener(kind, existing.listener);
          node.listeners.delete(kind);
        }
        if (kind === "click") {
          this.clickHeard.delete(node.dom as Element);
        }
        if (HOVER_EVENTS.has(kind)) {
          this.hovers.unlisten(node.dom as Element, kind);
        }
        return;
      }
      case "call": {
        const element = this.element(op.node) as HTMLInputElement;
        const args = op.args.map((arg) => this.jsValue(arg));
        if (this.nodes.get(op.node)?.kind.includes("/")) {
          this.callPluginElement(element, this.string(op.method), args);
          return;
        }
        if (FILE_METHODS.has(this.string(op.method))) {
          this.files ??= new PageFiles(element, this.fileOptions);
          this.files.call(this.string(op.method), args);
          return;
        }
        if (this.string(op.method) === PDF_METHOD) {
          this.pdfs.load(element, args[0] as number, args[1] as number, args[2] as Uint8Array);
          return;
        }
        if (this.string(op.method) === OPEN_URL_METHOD) {
          this.urls ??= new PageURLs(element, this.urlOptions);
          this.urls.call(args[0] as number, args[1] as string);
          return;
        }
        switch (this.string(op.method)) {
          case "focus":
            element.focus();
            return;
          case "blur":
            element.blur();
            return;
          case "scrollIntoView":
            {
              const moved = scrollWithinNearest(
                element as unknown as ScrollBox, (args[0] as ScrollAlignment | undefined) ?? "nearest");
              // Swift asked for this place, so it is told where the scroll view came to rest even
              // if that is where it last reported.
              if (moved !== null) {
                this.scrollPositions.requested(moved as unknown as Element);
              }
            }
            return;
          case "select":
            element.select();
            return;
          case "showModal": {
            const dialog = element as unknown as HTMLDialogElement;
            if (dialog.open) {
              return;
            }
            const active = this.document.activeElement;
            const opener = active !== null && active !== this.document.body ? active : this.lastClicked;
            if (opener !== null) {
              this.openers.set(dialog, opener);
            }
            dialog.showModal();
            return;
          }
          case "close": {
            const dialog = element as unknown as HTMLDialogElement;
            dialog.close();
            // The page returns the focus to what had it before the dialog opened; when that was
            // nothing, as after a click in WebKit, the opener gets it.
            const opener = this.openers.get(dialog) as HTMLElement | undefined;
            this.openers.delete(dialog);
            const active = this.document.activeElement;
            const lost = active === null || active === this.document.body || dialog.contains(active);
            if (opener !== undefined && opener.isConnected !== false && lost) {
              opener.focus();
            }
            return;
          }
          case "showPopover": {
            const active = this.document.activeElement;
            const opener = active !== null && active !== this.document.body ? active : this.lastClicked;
            this.popovers.show(element, opener);
            return;
          }
          case "hidePopover":
            this.popovers.hide(element);
            return;
          case EMIT_METHOD:
            this.embedding?.emit(args[0] as string);
            return;
          case "pushHistory":
          case "replaceHistory": {
            const [url, index] = args as [string, number];
            const history = this.document.defaultView?.history;
            if (this.string(op.method) === "pushHistory") {
              history?.pushState({ spar: index }, "", url);
            } else {
              history?.replaceState({ spar: index }, "", url);
            }
            return;
          }
        }
        return;
      }
      case "setInputValue": {
        const node = this.node(op.node);
        const input = node.dom as HTMLInputElement;
        const value = this.string(op.value);
        // A control with a report held has newer input than any answer can know of.
        if (this.held.holds(input)) {
          return;
        }
        // Apply only if Swift has seen the latest user edit; assign only on change, so the
        // cursor stays put when the value already matches.
        if (op.seq >= node.reportedSeq && input.value !== value) {
          input.value = value;
        }
        this.sliders.sync(input);
        this.textEditors.sync(input);
        return;
      }
      case "animate": {
        const scope = op.scope === 0 ? null : this.element(op.scope);
        this.motion.segment(scope, () => this.elementsIn(op.scope), {
          duration: this.number(op.duration),
          bounce: this.number(op.bounce),
        });
        return;
      }
      case "leave":
        this.motion.leave(this.element(op.node), op.node);
        return;
      case "refuseDrops":
        this.drags.refuse(
          op.refusals.map(({ node, reason }) => ({
            element: this.element(node),
            reason: reason === 0 ? null : this.string(reason),
          })),
        );
        return;
    }
  }

  /** The Swift-made elements in a node's subtree, the node first, each with its parent. */
  private elementsIn(id: number): { element: Element; parent: Element | null }[] {
    const found: { element: Element; parent: Element | null }[] = [];
    const visit = (node: number, parent: Element | null) => {
      const record = this.nodes.get(node);
      if (!record || record.kind === TEXT_KIND) {
        return;
      }
      const element = record.dom as Element;
      found.push({ element, parent });
      for (const child of record.children) {
        visit(child, element);
      }
    };
    visit(id, null);
    return found;
  }

  private number(value: Value): number | null {
    return value.type === "int" || value.type === "float" ? value.value : null;
  }

  private setProp(element: Element, key: string, value: JSValue, offset: number): ProtocolError | undefined {
    if (key.startsWith(".")) {
      const name = key.slice(1);
      try {
        (element as unknown as Record<string, unknown>)[name] = value;
      } catch (error) {
        const reason = error instanceof Error ? error.message : String(error);
        return new ProtocolError("invalidValue", offset, `assigning property ${name} failed (${reason})`);
      }
      if (SLIDER_PROPS.has(key)) {
        this.sliders.sync(element);
      }
      return;
    }
    if (element === this.nodes.get(ROOT_NODE)?.dom) {
      this.rootAttributes.add(key);
    }
    if (value === null || value === false) {
      element.removeAttribute(key);
    } else {
      element.setAttribute(key, value === true ? "" : String(value));
    }
    if (SLIDER_PROPS.has(key)) {
      this.sliders.sync(element);
    }
    if (key === PDF_ATTRIBUTE) {
      this.pdfs.page(element);
    }
    // The rest is for an app's root, which owns the page.
    if (element !== this.nodes.get(ROOT_NODE)?.dom || this.isEmbedded) {
      return;
    }
    // The root's title attribute is the document's title.
    if (key === "data-spar-title" && typeof value === "string") {
      this.document.title = value;
    }
    // The root's overlay attribute shows or hides the layout overlay.
    if (key === "data-spar-overlay") {
      if (value === "layout" && this.overlay === null) {
        this.overlay = new LayoutOverlay(element);
      } else if (value !== "layout" && this.overlay !== null) {
        this.overlay.remove();
        this.overlay = null;
      }
    }
    return;
  }

  private jsValue(value: Value): JSValue {
    switch (value.type) {
      case "null":
        return null;
      case "bool":
      case "int":
      case "float":
        return value.value;
      case "string":
        return this.string(value.sid);
      case "bytes":
        return value.bytes;
    }
  }

  private forget(id: number): void {
    const node = this.nodes.get(id);
    if (!node) {
      return;
    }
    this.nodes.delete(id);
    if (node.kind !== TEXT_KIND) {
      this.motion.forget(node.dom as Element);
      this.pdfs.forget(node.dom as Element);
    }
    if (this.slotNodes.has(node.dom as Element)) {
      this.changedSlots.add(node.dom as Element);
    }
    // Listeners on the element go with it, but a watched size has to be unwatched.
    for (const [kind, listener] of node.listeners) {
      listener.target.removeEventListener(kind, listener.listener);
    }
    for (const child of node.children) {
      this.forget(child);
    }
  }

  /** Whether every element has a member of this name, as `remove` and `focus` are. */
  isBuiltInElementMember(name: string): boolean {
    const prototype = this.document.defaultView?.HTMLElement?.prototype;
    return prototype !== undefined && name in prototype;
  }

  /** Whether a namespaced kind has a plugin renderer. */
  hasPlugin(namespace: string): boolean {
    return this.registry.has(namespace);
  }
}

type JSValue = null | boolean | number | string | Uint8Array;

function record(dom: Element | Text, kind: string): NodeRecord {
  return { dom, kind, parent: 0, children: new Set(), listeners: new Map(), reportedSeq: 0 };
}

/** The node model as it would be after the ops checked so far, without changing the session. */
class Stage {
  readonly newStrings: string[] = [];
  private readonly session: Session;
  private readonly created = new Map<number, NodeShape>();
  private readonly parents = new Map<number, number>();
  private readonly removed = new Set<number>();
  /** Whether each node the frame has set `popover` on has it afterwards. */
  private readonly popoverSet = new Map<number, boolean>();
  /** Which nodes have the PDF viewer attribute, as the frame leaves them. */
  private readonly pdfSet = new Map<number, boolean>();

  constructor(session: Session) {
    this.session = session;
  }

  check(op: Op, offset: number): void {
    switch (op.op) {
      case "defineString": {
        const next = this.session.strings.length + this.newStrings.length + 1;
        if (op.sid !== next) {
          throw new ProtocolError("stringOutOfOrder", offset, `string ${op.sid} defined, expected ${next}`);
        }
        this.newStrings.push(op.value);
        return;
      }
      case "create": {
        this.checkNewNode(op.node, offset);
        const kind = this.string(op.kind, offset);
        this.checkKind(kind, offset);
        this.created.set(op.node, { kind });
        this.parents.set(op.node, 0);
        return;
      }
      case "createText":
        this.checkNewNode(op.node, offset);
        this.string(op.text, offset);
        this.created.set(op.node, { kind: TEXT_KIND });
        this.parents.set(op.node, 0);
        return;
      case "setText":
        if (this.node(op.node, offset).kind !== TEXT_KIND) {
          throw new ProtocolError("wrongNodeType", offset, `setText on element ${op.node}`);
        }
        this.string(op.text, offset);
        return;
      case "setProp":
        this.element(op.node, offset);
        if (op.value.type === "bytes") {
          throw new ProtocolError("invalidValue", offset, "a property value cannot be bytes");
        }
        this.checkProp(this.string(op.key, offset), this.value(op.value, offset), offset);
        if (this.string(op.key, offset) === "popover") {
          const value = this.value(op.value, offset);
          this.popoverSet.set(op.node, value !== null && value !== false);
        }
        if (this.string(op.key, offset) === PDF_ATTRIBUTE) {
          const value = this.value(op.value, offset);
          this.pdfSet.set(op.node, value !== null && value !== false);
        }
        return;
      case "setStyle": {
        this.element(op.node, offset);
        this.string(op.key, offset);
        if (op.value.type === "bool" || op.value.type === "bytes") {
          throw new ProtocolError("invalidValue", offset, `a style value cannot be a ${op.value.type}`);
        }
        this.value(op.value, offset);
        return;
      }
      case "setClass":
        this.element(op.node, offset);
        this.string(op.classes, offset);
        return;
      case "insert":
        this.checkInsert(op.parent, op.child, op.before, offset);
        this.parents.set(op.child, op.parent);
        return;
      case "remove":
        this.node(op.node, offset);
        if (op.node === ROOT_NODE) {
          throw new ProtocolError("invalidInsert", offset, "the root cannot be removed");
        }
        this.removed.add(op.node);
        return;
      case "listen":
        this.element(op.node, offset);
        if (this.string(op.event, offset) === "") {
          throw new ProtocolError("invalidValue", offset, "empty event name");
        }
        return;
      case "unlisten":
        this.element(op.node, offset);
        this.string(op.event, offset);
        return;
      case "call": {
        const node = this.element(op.node, offset);
        const method = this.string(op.method, offset);
        if (node.kind.includes("/")) {
          // A plugin element's own method; the element's built-in ones, such as remove, would
          // change the page behind the renderer's back.
          const builtIn = this.session.isBuiltInElementMember(method);
          if (!PROPERTY_NAME.test(method) || builtIn) {
            throw new ProtocolError("unknownMethod", offset, `${JSON.stringify(method)} isn't a plugin element's method`);
          }
          op.args.forEach((arg) => this.value(arg, offset));
          return;
        }
        if (method === EMIT_METHOD) {
          if (!this.session.isEmbedded) {
            throw new ProtocolError("unknownMethod", offset, `${method} is only for an extension instance's root`);
          }
          if (op.node !== ROOT_NODE) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
          }
          const [event] = op.args;
          if (op.args.length !== 1 || event?.type !== "string" || !isJSON(this.string(event.sid, offset))) {
            throw new ProtocolError("invalidValue", offset, `${method} takes the event's JSON text`);
          }
          return;
        }
        if (FILE_METHODS.has(method)) {
          if (op.node !== ROOT_NODE) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
          }
          if (this.session.isEmbedded) {
            throw new ProtocolError("unknownMethod", offset, `${method} isn't available to an extension instance`);
          }
          const types = FILE_CALLS[method] ?? [];
          if (op.args.length !== types.length || op.args.some((arg, index) => arg.type !== types[index])) {
            throw new ProtocolError("invalidValue", offset, `${method} takes ${types.join(", ")}`);
          }
          op.args.forEach((arg) => this.value(arg, offset));
          return;
        }
        if (method === PDF_METHOD) {
          if (!this.hasPDF(op.node)) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}, which has no ${PDF_ATTRIBUTE} attribute`);
          }
          const [at, total, bytes] = op.args;
          if (op.args.length !== 3 || at?.type !== "int" || total?.type !== "int" || bytes?.type !== "bytes") {
            throw new ProtocolError("invalidValue", offset, `${method} takes an offset, a total and bytes`);
          }
          // No bytes, at the start of a document of no length, takes the document away.
          const clears = total.value === 0 && at.value === 0 && bytes.bytes.length === 0;
          if (!clears && (at.value < 0 || bytes.bytes.length === 0 || at.value + bytes.bytes.length > total.value)) {
            throw new ProtocolError("invalidValue", offset, `${method} takes a chunk that lies within the document`);
          }
          return;
        }
        if (method === OPEN_URL_METHOD) {
          if (op.node !== ROOT_NODE) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
          }
          if (this.session.isEmbedded) {
            throw new ProtocolError("unknownMethod", offset, `${method} isn't available to an extension instance`);
          }
          const [id, url] = op.args;
          if (op.args.length !== 2 || id?.type !== "int" || url?.type !== "string") {
            throw new ProtocolError("invalidValue", offset, `${method} takes an id and a URL`);
          }
          op.args.forEach((arg) => this.value(arg, offset));
          return;
        }
        if (!METHODS.has(method)) {
          throw new ProtocolError("unknownMethod", offset, `unknown method ${JSON.stringify(method)}`);
        }
        if (method === "scrollIntoView") {
          const [alignment] = op.args;
          if (
            op.args.length > 1 ||
            (alignment !== undefined &&
              (alignment.type !== "string" || !SCROLL_ALIGNMENTS.has(this.string(alignment.sid, offset))))
          ) {
            throw new ProtocolError("invalidValue", offset, `${method} takes start, center, end or nearest`);
          }
        }
        if (method === "select" && !TEXT_INPUT_KINDS.has(node.kind)) {
          throw new ProtocolError("wrongNodeType", offset, `select on ${node.kind}`);
        }
        if (DIALOG_METHODS.has(method) && node.kind !== "dialog") {
          throw new ProtocolError("wrongNodeType", offset, `${method} on ${node.kind}`);
        }
        if (POPOVER_METHODS.has(method) && !this.hasPopover(op.node)) {
          throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}, which has no popover attribute`);
        }
        if (ROOT_METHODS.has(method) !== (op.node === ROOT_NODE)) {
          throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
        }
        if (ROOT_METHODS.has(method) && this.session.isEmbedded) {
          throw new ProtocolError("unknownMethod", offset, `${method} isn't available to an extension instance`);
        }
        if (ROOT_METHODS.has(method)) {
          const [url, index] = op.args;
          if (op.args.length !== 2 || url?.type !== "string" || index?.type !== "int") {
            throw new ProtocolError("invalidValue", offset, `${method} takes a URL and an index`);
          }
        }
        op.args.forEach((arg) => this.value(arg, offset));
        return;
      }
      case "setInputValue":
        if (!TEXT_INPUT_KINDS.has(this.element(op.node, offset).kind)) {
          throw new ProtocolError("wrongNodeType", offset, `setInputValue on node ${op.node}`);
        }
        this.string(op.value, offset);
        return;
      case "animate": {
        if (op.scope !== 0) {
          this.element(op.scope, offset);
        }
        const duration = this.value(op.duration, offset);
        const bounce = this.value(op.bounce, offset);
        const valid = (duration === null && bounce === null)
          || (typeof duration === "number" && Number.isFinite(duration) && duration >= 0
            && typeof bounce === "number" && Number.isFinite(bounce));
        if (!valid) {
          throw new ProtocolError("invalidValue", offset, "animate takes a duration of at least 0 and a bounce, or neither");
        }
        return;
      }
      case "leave":
        this.element(op.node, offset);
        if (op.node === ROOT_NODE) {
          throw new ProtocolError("invalidInsert", offset, "the root cannot leave");
        }
        return;
      case "refuseDrops":
        for (const { node, reason } of op.refusals) {
          this.element(node, offset);
          if (reason !== 0) {
            this.string(reason, offset);
          }
        }
        return;
    }
  }

  private string(sid: number, offset: number): string {
    const existing = this.session.strings.length;
    const value = sid >= 1 && sid <= existing
      ? this.session.strings[sid - 1]
      : this.newStrings[sid - existing - 1];
    if (value === undefined) {
      throw new ProtocolError("unknownString", offset, `string ${sid} is not defined`);
    }
    return value;
  }

  private value(value: Value, offset: number): JSValue {
    switch (value.type) {
      case "null":
        return null;
      case "bool":
      case "int":
      case "float":
        return value.value;
      case "string":
        return this.string(value.sid, offset);
      case "bytes":
        return value.bytes;
    }
  }

  private parentOf(id: number): number {
    return this.parents.get(id) ?? this.session.nodes.get(id)?.parent ?? 0;
  }

  /** The node as staged, if it exists and no ancestor of it has been removed. */
  private node(id: number, offset: number): NodeShape {
    const shape = this.created.get(id) ?? this.session.nodes.get(id);
    let exists = shape !== undefined;
    for (let current = id; exists && current !== 0; current = this.parentOf(current)) {
      exists = !this.removed.has(current);
    }
    if (!shape || !exists) {
      throw new ProtocolError("unknownNode", offset, `node ${id} does not exist`);
    }
    return shape;
  }

  /** Whether a node has the `popover` attribute as the frame leaves it. */
  private hasPopover(id: number): boolean {
    const staged = this.popoverSet.get(id);
    if (staged !== undefined) {
      return staged;
    }
    const dom = this.session.nodes.get(id)?.dom as Element | undefined;
    return dom?.getAttribute("popover") != null;
  }

  /** Whether a node has the PDF viewer attribute as the frame leaves it. */
  private hasPDF(id: number): boolean {
    const staged = this.pdfSet.get(id);
    if (staged !== undefined) {
      return staged;
    }
    const dom = this.session.nodes.get(id)?.dom as Element | undefined;
    return dom?.getAttribute(PDF_ATTRIBUTE) != null;
  }

  private element(id: number, offset: number): NodeShape {
    const shape = this.node(id, offset);
    if (shape.kind === TEXT_KIND) {
      throw new ProtocolError("wrongNodeType", offset, `node ${id} is a text node`);
    }
    return shape;
  }

  private checkNewNode(id: number, offset: number): void {
    if (this.session.usedIDs.has(id) || this.created.has(id)) {
      throw new ProtocolError("duplicateNode", offset, `node id ${id} was used before`);
    }
  }

  private checkKind(kind: string, offset: number): void {
    const slash = kind.indexOf("/");
    if (slash >= 0) {
      if (!PLUGIN_KIND.test(kind)) {
        throw new ProtocolError("forbiddenKind", offset, `plugin kind ${JSON.stringify(kind)} isn't namespace/name`);
      }
      if (!this.session.hasPlugin(kind.slice(0, slash))) {
        throw new ProtocolError("unknownPlugin", offset, `no plugin renders ${JSON.stringify(kind)}`);
      }
      return;
    }
    const valid = kind === "svg" || HTML_KIND.test(kind) || SVG_KIND.test(kind);
    const name = kind.startsWith("svg:") ? kind.slice(4) : kind;
    if (!valid || FORBIDDEN_KINDS.has(name)) {
      throw new ProtocolError("forbiddenKind", offset, `kind ${JSON.stringify(kind)} is not allowed`);
    }
  }

  private checkProp(key: string, value: JSValue, offset: number): void {
    const isProperty = key.startsWith(".");
    const name = isProperty ? key.slice(1) : key;
    if (!(isProperty ? PROPERTY_NAME : ATTRIBUTE_NAME).test(name)) {
      throw new ProtocolError("invalidValue", offset, `invalid ${isProperty ? "property" : "attribute"} name ${JSON.stringify(name)}`);
    }
    const lower = name.toLowerCase();
    const forbidden = lower.startsWith("on")
      || FORBIDDEN_PROPERTIES.has(lower)
      || (URL_NAMES.has(lower) && typeof value === "string" && isScriptURL(value));
    if (forbidden) {
      throw new ProtocolError("forbiddenProp", offset, `${JSON.stringify(key)} is not allowed`);
    }
  }

  private checkInsert(parentID: number, childID: number, beforeID: number, offset: number): void {
    if (this.node(parentID, offset).kind === TEXT_KIND) {
      throw new ProtocolError("wrongNodeType", offset, `cannot insert into text node ${parentID}`);
    }
    this.node(childID, offset);
    if (childID === ROOT_NODE) {
      throw new ProtocolError("invalidInsert", offset, "the root cannot be inserted");
    }
    if (beforeID !== 0) {
      this.node(beforeID, offset);
      if (beforeID === childID || this.parentOf(beforeID) !== parentID) {
        throw new ProtocolError("invalidInsert", offset, `node ${beforeID} is not another child of ${parentID}`);
      }
    }
    for (let current = parentID; current !== 0; current = this.parentOf(current)) {
      if (current === childID) {
        throw new ProtocolError("invalidInsert", offset, `inserting ${childID} into ${parentID} makes a cycle`);
      }
    }
  }
}

/** Whether text parses as JSON. */
function isJSON(text: string): boolean {
  try {
    JSON.parse(text);
    return true;
  } catch {
    return false;
  }
}

/** Whether a URL would run script, after the whitespace and case tricks browsers accept. */
function isScriptURL(url: string): boolean {
  // Browsers drop ASCII whitespace and control characters inside the scheme.
  return url.replace(/[\x00-\x20]/g, "").toLowerCase().startsWith("javascript:");
}
