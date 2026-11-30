/**
 * Context menus: the renderer opens them at the pointer or at the focused element, and `Menus`
 * moves through them and closes them. Swift sends only their structure, an anchor and its menu,
 * and hears only the choices, as clicks on the items. "Menus" in docs/protocol.md is the contract.
 *
 * - An anchor is an element with `data-spar-contextmenu` (it takes no box of its own), and its
 *   last child is a `role="menu"` element with the `popover` attribute.
 * - A `contextmenu` event inside an anchor opens that anchor's menu at the pointer, with the menu
 *   itself focused so that the first arrow key chooses the first item. The innermost anchor
 *   wins. The event's default is always prevented there, so the web view's own menu never
 *   shows over the page's, except on editable text, which keeps its editing menu.
 * - `ContextMenu` and Shift+F10 on a focused element inside an anchor open the menu below that
 *   element with the first item focused, and the follow-up `contextmenu` event of that key
 *   press is swallowed, so the menu opens once.
 */

import { pointRect, type Rect } from "./placement.ts";

/** What a context menu needs of `Menus`. */
export interface MenuOpener {
  openAt(owner: HTMLElement, menu: HTMLElement, anchor: Rect, focus: "first" | "none"): void;
}

/** Editable text: a text field, a text area or editable content, but not a button-like input. */
const EDITABLE =
  'textarea, input:not([type="button"], [type="checkbox"], [type="radio"], [type="range"], ' +
  '[type="color"], [type="file"], [type="submit"], [type="reset"], [type="image"]), ' +
  '[contenteditable]:not([contenteditable="false"])';

/** How long after a key opens a menu the browser's own `contextmenu` for that key is swallowed. */
const SWALLOW_MILLISECONDS = 500;

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

/** Whether a target is, or is inside, editable text, which keeps the system's editing menu. */
export function isEditableText(target: unknown): boolean {
  return isElement(target) && target.closest(EDITABLE) !== null;
}

/** The menu an anchor opens: its last child, when it's a menu. */
function menuOf(anchor: Element): HTMLElement | null {
  const last = anchor.lastElementChild;
  return last?.getAttribute("role") === "menu" ? (last as HTMLElement) : null;
}

/** Whether a key press asks for the context menu: `ContextMenu`, or Shift+F10. */
function isMenuKey(event: KeyboardEvent): boolean {
  if (event.key === "ContextMenu") {
    return !event.ctrlKey && !event.metaKey && !event.altKey;
  }
  return event.key === "F10" && event.shiftKey && !event.ctrlKey && !event.metaKey && !event.altKey;
}

export class ContextMenus {
  private readonly root: Element;
  private readonly document: Document;
  private readonly menus: MenuOpener;
  private readonly now: () => number;
  private readonly defer: (callback: () => void) => void;
  /** Whether a pointer button is down, for a press that is not over yet. */
  private pressed = false;
  /** A menu to open once the press that asked for it is over. */
  private pending: (() => void) | null = null;
  /** Until when a `contextmenu` event is the follow-up of a key press that opened a menu. */
  private swallowUntil = 0;
  /** What had the focus when the pointer went down, before the press moved it. */
  private focusBefore: Element | null = null;
  private readonly listeners: [EventTarget, string, (event: Event) => void][] = [];

  /**
   * @param root The element whose anchors this opens.
   * @param menus Opens a menu below a rectangle.
   * @param now The clock, for the swallow window; a parameter so tests can move it.
   * @param defer Runs a callback after the current event's default action; a parameter so tests
   *   can run it when they choose.
   */
  constructor(
    root: Element,
    menus: MenuOpener,
    now: () => number = () => Date.now(),
    defer: (callback: () => void) => void = (callback) => void setTimeout(callback, 0),
  ) {
    this.root = root;
    this.document = root.ownerDocument;
    this.menus = menus;
    this.now = now;
    this.defer = defer;
    this.listen("contextmenu", (event) => this.contextMenu(event as MouseEvent));
    this.listen("keydown", (event) => this.keyDown(event as KeyboardEvent));
    // A press of the pointer ends any key's follow-up window, and may move the focus, which a
    // context menu gives back to where it was.
    this.listen("pointerdown", () => {
      this.swallowUntil = 0;
      this.pressed = true;
      this.focusBefore = this.document.activeElement;
    });
    // WebKit sends `contextmenu` while the button is still down, and a popover shown then is
    // light-dismissed by the button's release, so the menu waits for it. The release may be
    // anywhere in the window.
    this.listenOn(this.document, "pointerup", () => this.released());
    this.listenOn(this.document, "pointercancel", () => this.released());
  }

  /** Removes every listener, as the session closes. */
  close(): void {
    for (const [target, type, listener] of this.listeners) {
      target.removeEventListener(type, listener, true);
    }
    this.listeners.length = 0;
    this.pending = null;
  }

  private listen(type: string, listener: (event: Event) => void): void {
    this.listenOn(this.root, type, listener);
  }

  private listenOn(target: EventTarget, type: string, listener: (event: Event) => void): void {
    target.addEventListener(type, listener, true);
    this.listeners.push([target, type, listener]);
  }

  private released(): void {
    this.pressed = false;
    const open = this.pending;
    this.pending = null;
    if (open !== null) {
      this.defer(open);
    }
  }

  private inRoot(target: unknown): target is Element {
    return isElement(target) && this.root.contains(target);
  }

  private contextMenu(event: MouseEvent): void {
    const target = event.target;
    if (!this.inRoot(target)) {
      return;
    }
    if (this.now() < this.swallowUntil) {
      this.swallowUntil = 0;
      event.preventDefault();
      return;
    }
    if (isEditableText(target)) {
      return;
    }
    // The page's own menus never show the web view's menu on top.
    if (target.closest('[role="menu"]') !== null) {
      event.preventDefault();
      return;
    }
    const anchor = target.closest("[data-spar-contextmenu]");
    if (anchor === null || !this.root.contains(anchor)) {
      return;
    }
    event.preventDefault();
    const menu = menuOf(anchor);
    if (menu === null) {
      return;
    }
    // The focus goes back to what had it before the press, or failing that, to what was clicked.
    const before = this.focusBefore;
    this.focusBefore = null;
    const owner =
      this.inRoot(before) && before !== this.document.body && typeof (before as HTMLElement).focus === "function"
        ? (before as HTMLElement)
        : (target as HTMLElement);
    const anchorRect = pointRect(event.clientX, event.clientY);
    const open = () => this.menus.openAt(owner, menu, anchorRect, "none");
    // The event says whether the button is down: WebKit on macOS sends `contextmenu` on the press,
    // WebKit on Linux after the release, and a release that never reports must not hold the menu.
    const down = typeof event.buttons === "number" ? event.buttons !== 0 : this.pressed;
    if (down) {
      this.pending = open;
    } else {
      this.pressed = false;
      open();
    }
  }

  private keyDown(event: KeyboardEvent): void {
    if (!isMenuKey(event)) {
      return;
    }
    const active = this.document.activeElement;
    if (!this.inRoot(active) || active === this.document.body) {
      return;
    }
    if (isEditableText(active) || active.closest('[role="menu"]') !== null) {
      return;
    }
    const anchor = active.closest("[data-spar-contextmenu]");
    if (anchor === null || !this.root.contains(anchor)) {
      return;
    }
    const menu = menuOf(anchor);
    if (menu === null) {
      return;
    }
    event.preventDefault();
    if (event.repeat) {
      return;
    }
    this.swallowUntil = this.now() + SWALLOW_MILLISECONDS;
    const rect = active.getBoundingClientRect();
    this.menus.openAt(
      active as HTMLElement,
      menu,
      { left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom },
      "first",
    );
  }
}
