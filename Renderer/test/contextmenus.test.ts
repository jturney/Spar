import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { ContextMenus, isEditableText, type MenuOpener } from "../src/contextmenus.ts";
import type { Rect } from "../src/placement.ts";

/** What an element and a document share: listeners, and delivering an event to them. */
class Target {
  private readonly listeners = new Map<string, ((event: StubEvent) => void)[]>();
  addEventListener(type: string, listener: (event: StubEvent) => void): void {
    this.listeners.set(type, [...(this.listeners.get(type) ?? []), listener]);
  }
  removeEventListener(type: string, listener: (event: StubEvent) => void): void {
    this.listeners.set(
      type,
      (this.listeners.get(type) ?? []).filter((existing) => existing !== listener),
    );
  }
  listenerCount(): number {
    return [...this.listeners.values()].reduce((sum, list) => sum + list.length, 0);
  }
  /** Delivers an event to the listeners, as the capture phase of the root would. */
  fire(event: StubEvent): StubEvent {
    event.target ??= this as unknown as Stub;
    for (const listener of this.listeners.get(event.type) ?? []) {
      listener(event);
    }
    return event;
  }
}

/** A stand-in element: a tag, attributes, a parent and children, with the queries the module uses. */
class Stub extends Target {
  readonly nodeType = 1;
  parent: Stub | null = null;
  readonly children: Stub[] = [];
  readonly attributes = new Map<string, string>();
  readonly tag: string;
  rect: Rect = { left: 10, top: 20, right: 110, bottom: 40 };
  readonly ownerDocument: StubDocument;

  constructor(document: StubDocument, tag: string, attributes: Record<string, string> = {}) {
    super();
    this.ownerDocument = document;
    this.tag = tag;
    for (const [name, value] of Object.entries(attributes)) {
      this.attributes.set(name, value);
    }
  }

  add(child: Stub): Stub {
    child.parent = this;
    this.children.push(child);
    return child;
  }

  get lastElementChild(): Stub | null {
    return this.children.at(-1) ?? null;
  }

  getAttribute(name: string): string | null {
    return this.attributes.get(name) ?? null;
  }

  contains(other: unknown): boolean {
    for (let node = other as Stub | null; node !== null; node = node.parent) {
      if (node === this) {
        return true;
      }
    }
    return false;
  }

  /** Supports the selectors the module uses, by name. */
  private matchesOne(selector: string): boolean {
    if (selector === "[data-spar-contextmenu]") {
      return this.attributes.has("data-spar-contextmenu");
    }
    if (selector === '[role="menu"]') {
      return this.attributes.get("role") === "menu";
    }
    // The editable selector: text fields, text areas and editable content.
    if (this.tag === "textarea") {
      return true;
    }
    if (this.tag === "input") {
      return !["button", "checkbox", "radio", "range"].includes(this.attributes.get("type") ?? "text");
    }
    const editable = this.attributes.get("contenteditable");
    return editable !== undefined && editable !== "false";
  }

  closest(selector: string): Stub | null {
    for (let node: Stub | null = this; node !== null; node = node.parent) {
      if (node.matchesOne(selector)) {
        return node;
      }
    }
    return null;
  }

  getBoundingClientRect(): Rect {
    return this.rect;
  }

  focus(): void {
    this.ownerDocument.activeElement = this;
  }

}

class StubDocument extends Target {
  readonly body = new Stub(this, "body");
  activeElement: Stub | null = this.body;
  create(tag: string, attributes: Record<string, string> = {}): Stub {
    return new Stub(this, tag, attributes);
  }
}

class StubEvent {
  defaultPrevented = false;
  target: Stub | null = null;
  readonly type: string;
  constructor(type: string, init: Record<string, unknown> = {}) {
    this.type = type;
    Object.assign(this, init);
  }
  preventDefault(): void {
    this.defaultPrevented = true;
  }
}

interface Opening {
  owner: Stub;
  menu: Stub;
  anchor: Rect;
  focus: string;
}

class Opener implements MenuOpener {
  readonly openings: Opening[] = [];
  openAt(owner: unknown, menu: unknown, anchor: Rect, focus: "first" | "none"): void {
    this.openings.push({ owner: owner as Stub, menu: menu as Stub, anchor, focus });
  }
}

/** A root with an outer anchor holding an inner one, a plain area, and a field in the outer one. */
function scene(now: () => number = () => 0) {
  const deferred: (() => void)[] = [];
  const document = new StubDocument();
  const root = document.create("div");
  (root as unknown as { ownerDocument: unknown }).ownerDocument = document;
  const outer = root.add(document.create("div", { "data-spar-contextmenu": "" }));
  const outerContent = outer.add(document.create("button"));
  const inner = outer.add(document.create("div", { "data-spar-contextmenu": "" }));
  const innerContent = inner.add(document.create("button"));
  const innerMenu = inner.add(document.create("div", { role: "menu" }));
  const field = outer.add(document.create("input", { type: "text" }));
  const outerMenu = outer.add(document.create("div", { role: "menu" }));
  const plain = root.add(document.create("div"));
  const plainContent = plain.add(document.create("button"));
  const opener = new Opener();
  const menus = new ContextMenus(root as unknown as Element, opener, now, (callback) => deferred.push(callback));
  return { deferred, document, root, outer, outerContent, inner, innerContent, innerMenu, outerMenu, field, plainContent, opener, menus };
}

const pointer = (target: Stub, x = 50, y = 60) => new StubEvent("contextmenu", { target, clientX: x, clientY: y });
const key = (init: Record<string, unknown>) => new StubEvent("keydown", init);

describe("context menus", () => {
  test("a right click opens the anchor's menu at the pointer and prevents the default", () => {
    const { root, outerContent, outerMenu, opener } = scene();
    const event = root.fire(pointer(outerContent, 50, 60));
    assert.equal(event.defaultPrevented, true);
    assert.equal(opener.openings.length, 1);
    assert.equal(opener.openings[0]?.menu, outerMenu);
    assert.deepEqual(opener.openings[0]?.anchor, { left: 50, top: 60, right: 50, bottom: 60 });
    assert.equal(opener.openings[0]?.focus, "none", "the menu itself is focused, so Down chooses the first item");
  });

  test("the innermost anchor wins", () => {
    const { root, innerContent, innerMenu, opener } = scene();
    root.fire(pointer(innerContent));
    assert.equal(opener.openings[0]?.menu, innerMenu);
  });

  test("a view inside an anchor falls through to it when it has none of its own", () => {
    const { root, outerContent, outerMenu, opener } = scene();
    root.fire(pointer(outerContent));
    assert.equal(opener.openings[0]?.menu, outerMenu);
  });

  test("outside every anchor nothing opens and the default stands", () => {
    const { root, plainContent, opener } = scene();
    const event = root.fire(pointer(plainContent));
    assert.equal(event.defaultPrevented, false);
    assert.equal(opener.openings.length, 0);
  });

  test("editable text keeps the native menu, even inside an anchor", () => {
    const { root, field, opener } = scene();
    const event = root.fire(pointer(field));
    assert.equal(event.defaultPrevented, false);
    assert.equal(opener.openings.length, 0);
    assert.equal(isEditableText(field), true);
    assert.equal(isEditableText(new StubDocument().create("input", { type: "checkbox" })), false);
  });

  test("a click on an open menu keeps the default away and opens nothing", () => {
    const { root, innerMenu, opener } = scene();
    const item = innerMenu.add(innerMenu.ownerDocument.create("button"));
    const event = root.fire(pointer(item));
    assert.equal(event.defaultPrevented, true);
    assert.equal(opener.openings.length, 0);
  });

  test("the owner is what had the focus, or else what was clicked", () => {
    const { document, root, outerContent, innerContent, opener } = scene();
    root.fire(pointer(outerContent));
    assert.equal(opener.openings[0]?.owner, outerContent);
    innerContent.focus();
    root.fire(new StubEvent("pointerdown", { target: outerContent }));
    document.activeElement = document.body;
    document.fire(new StubEvent("pointerup", { target: outerContent }));
    root.fire(pointer(outerContent));
    assert.equal(opener.openings[1]?.owner, innerContent, "the focus the press took away");
  });

  for (const [name, init] of [
    ["ContextMenu", { key: "ContextMenu" }],
    ["Shift+F10", { key: "F10", shiftKey: true }],
  ] as const) {
    test(`${name} opens the focused element's menu below it, with the first item focused, once`, () => {
      const { root, innerContent, innerMenu, opener } = scene();
      innerContent.focus();
      const event = root.fire(key({ ...init, target: innerContent }));
      assert.equal(event.defaultPrevented, true);
      assert.equal(opener.openings.length, 1);
      assert.equal(opener.openings[0]?.menu, innerMenu);
      assert.equal(opener.openings[0]?.owner, innerContent);
      assert.deepEqual(opener.openings[0]?.anchor, innerContent.rect);
      assert.equal(opener.openings[0]?.focus, "first");
      // The browser's own follow-up for the key press is swallowed.
      const follow = root.fire(pointer(innerContent));
      assert.equal(follow.defaultPrevented, true);
      assert.equal(opener.openings.length, 1, "the menu opened once");
    });
  }

  test("a later right click is not swallowed once the window has passed", () => {
    let time = 0;
    const { root, innerContent, opener } = scene(() => time);
    innerContent.focus();
    root.fire(key({ key: "ContextMenu", target: innerContent }));
    time = 1000;
    root.fire(pointer(innerContent));
    assert.equal(opener.openings.length, 2);
  });

  test("a press of the pointer ends the window", () => {
    const { document, root, innerContent, opener } = scene();
    innerContent.focus();
    root.fire(key({ key: "ContextMenu", target: innerContent }));
    root.fire(new StubEvent("pointerdown", { target: innerContent }));
    document.fire(new StubEvent("pointerup", { target: innerContent }));
    root.fire(pointer(innerContent));
    assert.equal(opener.openings.length, 2);
  });

  test("a held key opens it once", () => {
    const { root, innerContent, opener } = scene();
    innerContent.focus();
    root.fire(key({ key: "ContextMenu", target: innerContent }));
    root.fire(key({ key: "ContextMenu", repeat: true, target: innerContent }));
    assert.equal(opener.openings.length, 1);
  });

  test("the keys do nothing on editable text, with nothing focused, or outside an anchor", () => {
    const { document, root, field, plainContent, opener } = scene();
    field.focus();
    assert.equal(root.fire(key({ key: "ContextMenu", target: field })).defaultPrevented, false);
    plainContent.focus();
    assert.equal(root.fire(key({ key: "ContextMenu", target: plainContent })).defaultPrevented, false);
    document.activeElement = document.body;
    assert.equal(root.fire(key({ key: "F10", shiftKey: true, target: document.body })).defaultPrevented, false);
    assert.equal(opener.openings.length, 0);
  });

  test("other keys, and F10 with other modifiers, do nothing", () => {
    const { root, innerContent, opener } = scene();
    innerContent.focus();
    root.fire(key({ key: "F10", target: innerContent }));
    root.fire(key({ key: "F10", shiftKey: true, ctrlKey: true, target: innerContent }));
    root.fire(key({ key: "a", target: innerContent }));
    assert.equal(opener.openings.length, 0);
  });

  test("while the button is still down the menu waits for its release", () => {
    const { deferred, document, root, outerContent, outerMenu, opener } = scene();
    root.fire(new StubEvent("pointerdown", { target: outerContent }));
    const event = root.fire(pointer(outerContent, 50, 60));
    assert.equal(event.defaultPrevented, true);
    assert.equal(opener.openings.length, 0, "a popover shown now would be dismissed by the release");
    document.fire(new StubEvent("pointerup", { target: outerContent }));
    assert.equal(opener.openings.length, 0, "and by the release's own default action");
    for (const run of deferred) {
      run();
    }
    assert.equal(opener.openings.length, 1);
    assert.equal(opener.openings[0]?.menu, outerMenu);
    assert.deepEqual(opener.openings[0]?.anchor, { left: 50, top: 60, right: 50, bottom: 60 });
  });

  test("a press that has ended opens the menu at once", () => {
    const { document, root, outerContent, opener } = scene();
    root.fire(new StubEvent("pointerdown", { target: outerContent }));
    document.fire(new StubEvent("pointerup", { target: outerContent }));
    root.fire(pointer(outerContent));
    assert.equal(opener.openings.length, 1);
  });

  test("a contextmenu sent after the release opens the menu at once, even when no pointerup was seen", () => {
    const { root, outerContent, opener } = scene();
    root.fire(new StubEvent("pointerdown", { target: outerContent }));
    root.fire(Object.assign(pointer(outerContent, 50, 60), { buttons: 0 }));
    assert.equal(opener.openings.length, 1);
    assert.deepEqual(opener.openings[0]?.anchor, { left: 50, top: 60, right: 50, bottom: 60 });
  });

  test("a contextmenu sent with the button down waits for the release", () => {
    const { deferred, document, root, outerContent, opener } = scene();
    root.fire(new StubEvent("pointerdown", { target: outerContent }));
    root.fire(Object.assign(pointer(outerContent), { buttons: 2 }));
    assert.equal(opener.openings.length, 0);
    document.fire(new StubEvent("pointerup", { target: outerContent }));
    for (const run of deferred) {
      run();
    }
    assert.equal(opener.openings.length, 1);
  });

  test("closing removes the listeners", () => {
    const { document, root, menus } = scene();
    assert.ok(root.listenerCount() > 0);
    menus.close();
    assert.equal(root.listenerCount(), 0);
    assert.equal(document.listenerCount(), 0);
  });
});
