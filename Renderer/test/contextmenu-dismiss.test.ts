import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { ContextMenus } from "../src/contextmenus.ts";
import { Menus } from "../src/menus.ts";

type Listener = (event: Ev) => void;

class Ev {
  defaultPrevented = false;
  target: Node | null = null;
  readonly type: string;
  constructor(type: string, init: Record<string, unknown> = {}) {
    this.type = type;
    Object.assign(this, init);
  }
  preventDefault(): void {
    this.defaultPrevented = true;
  }
  stopPropagation(): void {}
}

/** An element, with what `Menus` and `ContextMenus` use of one. */
class Node {
  readonly nodeType = 1;
  parent: Node | null = null;
  readonly children: Node[] = [];
  readonly attributes = new Map<string, string>();
  readonly style: Record<string, string> = {};
  readonly listeners = new Map<string, Listener[]>();
  open = false;
  tabIndex = 0;
  readonly ownerDocument: Doc;
  constructor(ownerDocument: Doc, attributes: Record<string, string> = {}) {
    this.ownerDocument = ownerDocument;
    for (const [name, value] of Object.entries(attributes)) {
      this.attributes.set(name, value);
    }
  }
  add(child: Node): Node {
    child.parent = this;
    this.children.push(child);
    return child;
  }
  get lastElementChild(): Node | null {
    return this.children.at(-1) ?? null;
  }
  get nextElementSibling(): Node | null {
    const siblings = this.parent?.children ?? [];
    return siblings[siblings.indexOf(this) + 1] ?? null;
  }
  get isConnected(): boolean {
    return true;
  }
  getAttribute(name: string): string | null {
    return this.attributes.get(name) ?? null;
  }
  setAttribute(name: string, value: string): void {
    this.attributes.set(name, value);
  }
  removeAttribute(name: string): void {
    this.attributes.delete(name);
  }
  hasAttribute(name: string): boolean {
    return this.attributes.has(name);
  }
  addEventListener(type: string, listener: Listener): void {
    this.listeners.set(type, [...(this.listeners.get(type) ?? []), listener]);
  }
  removeEventListener(type: string, listener: Listener): void {
    this.listeners.set(
      type,
      (this.listeners.get(type) ?? []).filter((existing) => existing !== listener),
    );
  }
  contains(other: unknown): boolean {
    for (let node = other as Node | null; node !== null; node = node.parent) {
      if (node === this) {
        return true;
      }
    }
    return false;
  }
  matches(selector: string): boolean {
    if (selector === ":popover-open") {
      return this.open;
    }
    return false;
  }
  closest(selector: string): Node | null {
    for (let node: Node | null = this; node !== null; node = node.parent) {
      if (selector === "[data-spar-contextmenu]" && node.attributes.has("data-spar-contextmenu")) {
        return node;
      }
      if (selector === '[role="menu"]' && node.attributes.get("role") === "menu") {
        return node;
      }
    }
    return null;
  }
  querySelectorAll(): Node[] {
    return [];
  }
  getBoundingClientRect() {
    return { left: 0, top: 0, right: 100, bottom: 80 };
  }
  showPopover(): void {
    this.open = true;
  }
  hidePopover(): void {
    this.open = false;
  }
  focus(): void {
    this.ownerDocument.activeElement = this;
  }
}

class Doc {
  readonly body = new Node(this);
  readonly listeners = new Map<string, Listener[]>();
  readonly defaultView = { innerWidth: 800, innerHeight: 600 };
  activeElement: Node | null = this.body;
  addEventListener(type: string, listener: Listener): void {
    this.listeners.set(type, [...(this.listeners.get(type) ?? []), listener]);
  }
  removeEventListener(type: string, listener: Listener): void {
    this.listeners.set(
      type,
      (this.listeners.get(type) ?? []).filter((existing) => existing !== listener),
    );
  }
}

/** Delivers an event to a target's capture listeners, the document's first, as the engine would. */
function fire(doc: Doc, target: Node, event: Ev): Ev {
  event.target = target;
  for (const listener of doc.listeners.get(event.type) ?? []) {
    listener(event);
  }
  const path: Node[] = [];
  for (let node: Node | null = target; node !== null; node = node.parent) {
    path.unshift(node);
  }
  for (const node of path) {
    for (const listener of node.listeners.get(event.type) ?? []) {
      listener(event);
    }
  }
  return event;
}

function scene() {
  const doc = new Doc();
  const root = new Node(doc);
  const anchor = root.add(new Node(doc, { "data-spar-contextmenu": "" }));
  const content = anchor.add(new Node(doc));
  const menu = anchor.add(new Node(doc, { role: "menu", popover: "auto" }));
  const outside = root.add(new Node(doc));
  const menus = new Menus(root as unknown as Element, true);
  const context = new ContextMenus(root as unknown as Element, menus);
  const down = (target: Node) => fire(doc, target, new Ev("pointerdown"));
  const up = (target: Node) => fire(doc, target, new Ev("pointerup"));
  const contextMenu = (buttons: number) =>
    fire(doc, content, new Ev("contextmenu", { clientX: 40, clientY: 50, buttons }));
  return { doc, root, content, menu, outside, menus, context, down, up, contextMenu };
}

describe("a context menu opened by a right click", () => {
  test("contextmenu before the release: it opens, stays open through the release, and an outside press closes it", () => {
    const s = scene();
    s.down(s.content);
    s.contextMenu(2);
    assert.equal(s.menu.open, true);
    assert.equal(s.menu.getAttribute("popover"), "manual", "the browser's light dismiss never applies");
    s.up(s.content);
    assert.equal(s.menu.open, true, "the release of the opening press does not dismiss it");
    s.down(s.outside);
    assert.equal(s.menu.open, false);
  });

  test("contextmenu after the release: it opens and stays open until an outside press", () => {
    const s = scene();
    s.down(s.content);
    s.up(s.content);
    s.contextMenu(0);
    assert.equal(s.menu.open, true);
    s.up(s.content);
    assert.equal(s.menu.open, true);
    s.down(s.outside);
    assert.equal(s.menu.open, false);
  });

  test("with no release ever delivered: it opens and stays open until an outside press", () => {
    const s = scene();
    s.down(s.content);
    s.contextMenu(2);
    assert.equal(s.menu.open, true);
    assert.equal(s.menu.open, true, "nothing else arrives");
    s.down(s.outside);
    assert.equal(s.menu.open, false);
  });

  test("a press inside the menu keeps it open", () => {
    const s = scene();
    s.down(s.content);
    s.contextMenu(2);
    s.down(s.menu);
    assert.equal(s.menu.open, true);
  });

  test("Escape with the focus outside the menu closes it", () => {
    const s = scene();
    s.down(s.content);
    s.contextMenu(2);
    s.doc.activeElement = s.outside;
    fire(s.doc, s.outside, new Ev("keydown", { key: "Escape" }));
    assert.equal(s.menu.open, false);
  });

  test("another right click replaces the open menu", () => {
    const s = scene();
    s.down(s.content);
    s.contextMenu(2);
    s.up(s.content);
    s.down(s.content);
    s.contextMenu(2);
    assert.equal(s.menu.open, true);
  });

  test("closing the menus removes the press listener", () => {
    const s = scene();
    const before = (s.doc.listeners.get("pointerdown") ?? []).length;
    s.menus.close();
    s.context.close();
    assert.equal((s.doc.listeners.get("pointerdown") ?? []).length, before - 1);
  });
});
