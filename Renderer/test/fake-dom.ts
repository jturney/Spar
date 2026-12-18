/**
 * A minimal DOM for Node tests: just the surface the renderer touches, with real-DOM semantics
 * for tree moves. Real browsers are covered by the Playwright checks.
 */

type Listener = (event: FakeEvent) => void;

export class FakeEvent {
  readonly type: string;
  target: unknown = null;
  defaultPrevented = false;
  constructor(type: string, init: Record<string, unknown> = {}) {
    this.type = type;
    Object.assign(this, init);
  }
  preventDefault(): void {
    this.defaultPrevented = true;
  }
}

export class FakeNode {
  /** 1 for an element and 3 for text, as in the DOM. */
  readonly nodeType: number = 1;
  parentNode: FakeElement | null = null;
  readonly ownerDocument: FakeDocument;
  private readonly listeners = new Map<string, Set<Listener>>();

  constructor(ownerDocument: FakeDocument) {
    this.ownerDocument = ownerDocument;
  }

  remove(): void {
    if (this.parentNode) {
      const siblings = this.parentNode.childNodes;
      siblings.splice(siblings.indexOf(this), 1);
      this.parentNode = null;
    }
  }

  addEventListener(type: string, listener: Listener): void {
    let set = this.listeners.get(type);
    if (!set) {
      set = new Set();
      this.listeners.set(type, set);
    }
    set.add(listener);
  }

  removeEventListener(type: string, listener: Listener): void {
    this.listeners.get(type)?.delete(listener);
  }

  dispatchEvent(event: FakeEvent): void {
    for (const listener of this.listeners.get(event.type) ?? []) {
      listener(event);
    }
  }

  listenerCount(): number {
    let count = 0;
    for (const set of this.listeners.values()) {
      count += set.size;
    }
    return count;
  }
}

export class FakeText extends FakeNode {
  override readonly nodeType = 3;
  data: string;
  constructor(ownerDocument: FakeDocument, data: string) {
    super(ownerDocument);
    this.data = data;
  }
}

class FakeStyle {
  readonly properties = new Map<string, string>();
  setProperty(name: string, value: string): void {
    this.properties.set(name, value);
  }
  removeProperty(name: string): void {
    this.properties.delete(name);
  }
  getPropertyValue(name: string): string {
    return this.properties.get(name) ?? "";
  }
}

export class FakeElement extends FakeNode {
  readonly localName: string;
  readonly namespaceURI: string;
  readonly childNodes: FakeNode[] = [];
  readonly attributes = new Map<string, string>();
  readonly style = new FakeStyle();
  readonly calls: string[] = [];
  value = "";

  constructor(ownerDocument: FakeDocument, localName: string, namespaceURI: string) {
    super(ownerDocument);
    this.localName = localName;
    this.namespaceURI = namespaceURI;
  }

  /** Read-only, like the real DOM's, so assigning it throws in strict mode. */
  get tagName(): string {
    return this.localName.toUpperCase();
  }

  setAttribute(name: string, value: string): void {
    this.attributes.set(name, value);
  }
  removeAttribute(name: string): void {
    this.attributes.delete(name);
  }
  getAttribute(name: string): string | null {
    return this.attributes.get(name) ?? null;
  }

  /** The part of `classList` the renderer uses. */
  readonly classList = {
    add: (name: string): void => {
      const names = (this.attributes.get("class") ?? "").split(" ").filter((each) => each !== "");
      if (!names.includes(name)) {
        names.push(name);
      }
      this.attributes.set("class", names.join(" "));
    },
    remove: (name: string): void => {
      const names = (this.attributes.get("class") ?? "").split(" ").filter((each) => each !== "" && each !== name);
      if (names.length === 0) {
        this.attributes.delete("class");
      } else {
        this.attributes.set("class", names.join(" "));
      }
    },
  };

  append(node: FakeNode): void {
    this.insertBefore(node, null);
  }

  /** Inserts a sibling after this element. */
  after(node: FakeNode): void {
    const parent = this.parentNode;
    if (parent === null) {
      throw new Error("HierarchyRequestError");
    }
    const next = parent.childNodes[parent.childNodes.indexOf(this) + 1] ?? null;
    parent.insertBefore(node, next);
  }

  get className(): string {
    return this.attributes.get("class") ?? "";
  }
  set className(value: string) {
    this.attributes.set("class", value);
  }

  insertBefore(node: FakeNode, before: FakeNode | null): void {
    for (let ancestor: FakeElement | null = this; ancestor; ancestor = ancestor.parentNode) {
      if (ancestor === node) {
        throw new Error("HierarchyRequestError");
      }
    }
    node.remove();
    const index = before ? this.childNodes.indexOf(before) : this.childNodes.length;
    if (index < 0) {
      throw new Error("NotFoundError");
    }
    this.childNodes.splice(index, 0, node);
    node.parentNode = this;
  }

  /** Whether a dialog is open. */
  open = false;
  /** Whether the element is rendered; `display: none` makes it not. */
  rendered = true;

  getClientRects(): object[] {
    return this.rendered ? [{}] : [];
  }

  focus(): void {
    this.calls.push("focus");
    this.ownerDocument.activeElement = this;
  }
  showModal(): void {
    this.calls.push("showModal");
    this.open = true;
  }
  /** Closes a dialog. Like WebKit after a click, it leaves the focus where it was. */
  close(): void {
    this.calls.push("close");
    this.open = false;
  }
  /** The nearest element, this one or an ancestor, matching a list of tag names or `tag[attribute]`. */
  closest(selectors: string): FakeElement | null {
    const matches = (element: FakeElement) =>
      selectors.split(",").map((each) => each.trim()).some((selector) => {
        const [, tag, attribute] = /^([a-z]*)(?:\[([a-z-]+)\])?$/.exec(selector) ?? [];
        return (tag === "" || tag === element.localName) && (attribute === undefined || element.attributes.has(attribute));
      });
    for (let at: FakeElement | null = this; at !== null; at = at.parentNode) {
      if (matches(at)) {
        return at;
      }
    }
    return null;
  }

  contains(node: FakeNode | null): boolean {
    for (let at = node; at !== null; at = at.parentNode) {
      if (at === this) {
        return true;
      }
    }
    return false;
  }
  blur(): void {
    this.calls.push("blur");
  }
  scrollIntoView(...args: unknown[]): void {
    this.calls.push(`scrollIntoView(${args.map((arg) => JSON.stringify(arg)).join(",")})`);
  }
  select(): void {
    this.calls.push("select");
  }
}

export const HTML_NAMESPACE = "http://www.w3.org/1999/xhtml";

/** A `ResizeObserver` that reports only when a test calls `report`. */
export class FakeResizeObserver {
  static instances: FakeResizeObserver[] = [];
  readonly observed = new Set<FakeElement>();
  private readonly callback: (entries: unknown[]) => void;

  constructor(callback: (entries: unknown[]) => void) {
    this.callback = callback;
    FakeResizeObserver.instances.push(this);
  }
  observe(element: FakeElement): void {
    this.observed.add(element);
  }
  disconnect(): void {
    this.observed.clear();
  }
  unobserve(element: FakeElement): void {
    this.observed.delete(element);
  }
  /** Delivers one rendering frame's entries, as the browser does. */
  report(sizes: [FakeElement, number, number][]): void {
    this.callback(sizes.map(([target, width, height]) => ({ target, contentRect: { width, height } })));
  }
}

/** The custom element registry: definitions, and promises waiting for them. */
export class FakeCustomElements {
  private readonly definitions = new Map<string, unknown>();
  private readonly waiting = new Map<string, (() => void)[]>();

  get(name: string): unknown {
    return this.definitions.get(name);
  }
  define(name: string, constructor: unknown): void {
    this.definitions.set(name, constructor);
    for (const resolve of this.waiting.get(name) ?? []) {
      resolve();
    }
    this.waiting.delete(name);
  }
  whenDefined(name: string): Promise<void> {
    if (this.definitions.has(name)) {
      return Promise.resolve();
    }
    return new Promise((resolve) => {
      this.waiting.set(name, [...(this.waiting.get(name) ?? []), resolve]);
    });
  }
}

/** The part of `window` the renderer uses: history, the location's fragment, and popstate. */
/** A `Blob`: the parts and the type it was made with. */
export class FakeBlob {
  readonly parts: Uint8Array[];
  readonly type: string;
  constructor(parts: Uint8Array[], options: { type: string }) {
    this.parts = parts;
    this.type = options.type;
  }
  /** The parts, joined. */
  get bytes(): Uint8Array {
    return Uint8Array.from(this.parts.flatMap((part) => [...part]));
  }
}

/** The window's `URL` object URLs: what was made, in order, and what was revoked. */
export class FakeObjectURLs {
  readonly made = new Map<string, FakeBlob>();
  readonly revoked: string[] = [];
  createObjectURL(blob: FakeBlob): string {
    const url = `blob:https://spar.test/${this.made.size + 1}`;
    this.made.set(url, blob);
    return url;
  }
  revokeObjectURL(url: string): void {
    this.revoked.push(url);
  }
}

export class FakeWindow {
  readonly Blob = FakeBlob;
  readonly URL = new FakeObjectURLs();
  readonly ResizeObserver = FakeResizeObserver;
  readonly customElements = new FakeCustomElements();
  /** The members every element has, as far as plugin calls are checked against them. */
  readonly HTMLElement = { prototype: { remove() {}, focus() {}, insertAdjacentHTML() {} } };
  readonly entries: { state: unknown; url: string }[] = [{ state: null, url: "" }];
  position = 0;
  readonly location = { hash: "", origin: "https://spar.test" };
  private readonly listeners = new Map<string, Set<Listener>>();
  /** Frame callbacks that wait for a test to run them. */
  readonly frames = new Map<number, () => void>();
  private nextFrame = 1;

  requestAnimationFrame(callback: () => void): number {
    this.frames.set(this.nextFrame, callback);
    return this.nextFrame++;
  }

  cancelAnimationFrame(handle: number): void {
    this.frames.delete(handle);
  }

  /** Runs the callbacks asked for so far, as one frame does. */
  runFrame(): void {
    const callbacks = [...this.frames.values()];
    this.frames.clear();
    for (const callback of callbacks) {
      callback();
    }
  }

  readonly history = {
    pushState: (state: unknown, _title: string, url: string) => {
      this.entries.splice(this.position + 1, Infinity, { state, url });
      this.position += 1;
      this.location.hash = url;
    },
    replaceState: (state: unknown, _title: string, url: string) => {
      this.entries[this.position] = { state, url };
      this.location.hash = url;
    },
  };

  addEventListener(type: string, listener: Listener): void {
    let set = this.listeners.get(type);
    if (!set) {
      set = new Set();
      this.listeners.set(type, set);
    }
    set.add(listener);
  }

  removeEventListener(type: string, listener: Listener): void {
    this.listeners.get(type)?.delete(listener);
  }

  /** The listeners added and not removed, of every type. */
  listenerCount(): number {
    let count = 0;
    for (const set of this.listeners.values()) {
      count += set.size;
    }
    return count;
  }

  /** Delivers an event with no fields of its own, as `focus` is, to the listeners of its type. */
  dispatch(type: string): void {
    for (const listener of [...(this.listeners.get(type) ?? [])]) {
      listener(new FakeEvent(type));
    }
  }

  /** Follows a link to a fragment of this page, or an edited address bar: a new entry with no state. */
  navigateToHash(hash: string): void {
    this.entries.splice(this.position + 1, Infinity, { state: null, url: hash });
    this.position += 1;
    this.location.hash = hash;
    for (const listener of this.listeners.get("popstate") ?? []) {
      listener(new FakeEvent("popstate", { state: null }));
    }
  }

  /** Moves through history as the back and forward buttons do, firing popstate. */
  go(delta: number): void {
    this.position += delta;
    const entry = this.entries[this.position];
    this.location.hash = entry?.url ?? "";
    for (const listener of this.listeners.get("popstate") ?? []) {
      listener(new FakeEvent("popstate", { state: entry?.state ?? null }));
    }
  }
}

export class FakeDocument {
  readonly defaultView = new FakeWindow();
  readonly baseURI = "https://spar.test/app/";
  title = "";
  visibilityState = "visible";
  readonly body = null;
  activeElement: FakeElement | null = null;
  private readonly listeners = new Map<string, Set<Listener>>();

  addEventListener(type: string, listener: Listener): void {
    let set = this.listeners.get(type);
    if (!set) {
      set = new Set();
      this.listeners.set(type, set);
    }
    set.add(listener);
  }

  removeEventListener(type: string, listener: Listener): void {
    this.listeners.get(type)?.delete(listener);
  }

  /** The listeners added and not removed, of every type. */
  listenerCount(): number {
    let count = 0;
    for (const set of this.listeners.values()) {
      count += set.size;
    }
    return count;
  }

  /** Delivers a key event as the page would: to the document, with `target` the focused node. */
  dispatchEvent(event: FakeEvent): void {
    for (const listener of this.listeners.get(event.type) ?? []) {
      listener(event);
    }
  }

  private readonly created: FakeElement[] = [];

  createElement(name: string): FakeElement {
    return this.track(new FakeElement(this, name, HTML_NAMESPACE));
  }
  createElementNS(namespace: string, name: string): FakeElement {
    return this.track(new FakeElement(this, name, namespace));
  }
  private track(element: FakeElement): FakeElement {
    this.created.push(element);
    return element;
  }
  /** An element in the page, one that has a parent, with this `id`. */
  getElementById(id: string): FakeElement | null {
    return this.created.find((element) => element.parentNode !== null && element.getAttribute("id") === id) ?? null;
  }
  createTextNode(data: string): FakeText {
    return new FakeText(this, data);
  }
}

/** Serializes a subtree, attributes and styles sorted, so tests can compare whole trees. */
export function serialize(node: FakeNode): string {
  if (node instanceof FakeText) {
    return JSON.stringify(node.data);
  }
  const element = node as FakeElement;
  const prefix = element.namespaceURI === HTML_NAMESPACE ? "" : "svg:";
  const attributes = [...element.attributes].sort(([a], [b]) => a.localeCompare(b))
    .map(([name, value]) => ` ${name}=${JSON.stringify(value)}`).join("");
  const styles = [...element.style.properties].sort(([a], [b]) => a.localeCompare(b))
    .map(([name, value]) => `${name}:${value}`).join(";");
  const style = styles ? ` style=${JSON.stringify(styles)}` : "";
  const children = element.childNodes.map(serialize).join("");
  return `<${prefix}${element.localName}${attributes}${style}>${children}</>`;
}

/** A fresh document with a root container, and a renderer-ready `send` that records messages. */
export function setup(): { document: FakeDocument; root: FakeElement; messages: unknown[]; send: (message: string) => void } {
  const document = new FakeDocument();
  const root = document.createElement("main");
  // The container sits in a page, as it does in a browser.
  document.createElement("body").append(root);
  const messages: unknown[] = [];
  return { document, root, messages, send: (message: string) => messages.push(JSON.parse(message)) };
}
