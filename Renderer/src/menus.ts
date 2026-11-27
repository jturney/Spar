/**
 * Menus: the renderer opens them, moves through them and closes them itself, the way a browser
 * handles a `<select>`. Swift sends only their structure, in ARIA's terms, and hears only the
 * choices, as clicks on the items. "Menus" in docs/protocol.md is the contract.
 *
 * - A menu is an element with `role="menu"` and the `popover` attribute, right after its button,
 *   a `button` with `aria-haspopup="menu"`.
 * - Its items have `role="menuitem"` or `role="menuitemcheckbox"`; `aria-disabled="true"` makes
 *   one unavailable.
 * - A `role="menubar"` element holds menu buttons. Its `aria-keyshortcuts` may name `F10` and
 *   `Alt`, which move the focus into it, and each button's may name an `Alt+letter` that opens
 *   its menu.
 */

const MENU_BUTTON = 'button[aria-haspopup="menu"]';
const ITEM = '[role="menuitem"], [role="menuitemcheckbox"]';

type PopoverElement = HTMLElement & { showPopover?: () => void; hidePopover?: () => void };

/** The menu a button opens: the element right after it, when it's a menu. */
function menuOf(button: Element): PopoverElement | null {
  const next = button.nextElementSibling;
  return next?.getAttribute("role") === "menu" ? (next as PopoverElement) : null;
}

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

/** Whether an element takes the focus. */
function isFocusable(target: unknown): target is HTMLElement {
  return isElement(target) && typeof (target as HTMLElement).focus === "function";
}

function isDisabled(item: Element): boolean {
  return item.getAttribute("aria-disabled") === "true" || item.hasAttribute("disabled");
}

function enabledItems(menu: Element): HTMLElement[] {
  return [...menu.querySelectorAll<HTMLElement>(ITEM)].filter((item) => !isDisabled(item));
}

/** The keys an element's `aria-keyshortcuts` names, in lower case. */
function keyShortcuts(element: Element): string[] {
  return (element.getAttribute("aria-keyshortcuts") ?? "").toLowerCase().split(/\s+/).filter(Boolean);
}

export class Menus {
  private readonly root: Element;
  private readonly document: Document;
  /** The menu that's open, and the button it belongs to. */
  private open: { button: HTMLElement; menu: PopoverElement } | null = null;
  /** What had the focus before it moved into a menu bar, where a choice gives it back. */
  private returnFocus: HTMLElement | null = null;
  /** Set while the renderer clicks a chosen item itself, so its own click isn't a new choice. */
  private choosing = false;
  /** Whether Alt went down with no other key since, so its release moves into the menu bar. */
  private altAlone = false;
  private readonly listeners: [EventTarget, string, (event: Event) => void, boolean][] = [];
  /** Whether F10 and Alt reach the menu bar from anywhere in the document. */
  private readonly documentKeys: boolean;

  /**
   * @param documentKeys Whether F10 and Alt reach a menu bar from anywhere in the document, as
   *   they do in an app's session; an extension instance's menus listen only within its root.
   */
  constructor(root: Element, documentKeys: boolean) {
    this.root = root;
    this.document = root.ownerDocument;
    this.documentKeys = documentKeys;
    this.listen(root, "click", (event) => this.click(event as MouseEvent), true);
    this.listen(root, "focusin", (event) => this.focusin(event as FocusEvent), true);
    this.listen(root, "pointerover", (event) => this.pointerover(event), true);
    // Keys pressed with nothing focused land on the document's body, outside the root.
    const keys = documentKeys ? this.document : root;
    this.listen(keys, "keydown", (event) => this.keydown(event as KeyboardEvent), true);
    this.listen(keys, "keyup", (event) => this.keyup(event as KeyboardEvent), true);
    // A light-dismissed popover (a click outside, or Escape the browser handles) closes without
    // us; its toggle event keeps the button's state right.
    this.listen(this.root, "toggle", (event) => this.toggled(event), true);
  }

  /** Removes every listener, as the session closes. */
  close(): void {
    for (const [target, type, listener, capture] of this.listeners) {
      target.removeEventListener(type, listener, capture);
    }
    this.listeners.length = 0;
  }

  private listen(target: EventTarget, type: string, listener: (event: Event) => void, capture: boolean): void {
    target.addEventListener(type, listener, capture);
    this.listeners.push([target, type, listener, capture]);
  }

  private inRoot(target: EventTarget | null): target is Element {
    return isElement(target) && this.root.contains(target);
  }

  private barOf(element: Element): Element | null {
    return element.closest('[role="menubar"]');
  }

  private barButtons(bar: Element): HTMLElement[] {
    return [...bar.querySelectorAll<HTMLElement>(MENU_BUTTON)].filter((button) => this.barOf(button) === bar);
  }

  // MARK: Opening and closing

  private openMenu(button: HTMLElement, focus: "first" | "last" | "none"): void {
    const menu = menuOf(button);
    if (menu === null) {
      return;
    }
    if (this.open?.button === button) {
      if (focus !== "none") {
        this.focusItem(menu, focus);
      }
      return;
    }
    this.closeMenu("none");
    this.open = { button, menu };
    button.setAttribute("aria-expanded", "true");
    if (!menu.hasAttribute("tabindex")) {
      menu.tabIndex = -1;
    }
    menu.showPopover?.();
    this.place(button, menu);
    if (focus === "none") {
      menu.focus({ preventScroll: true });
    } else {
      this.focusItem(menu, focus);
    }
  }

  /** Puts the menu below its button, inside the window: anchor positioning isn't everywhere. */
  private place(button: HTMLElement, menu: HTMLElement): void {
    const anchor = button.getBoundingClientRect();
    const view = this.document.defaultView;
    const width = view?.innerWidth ?? 0;
    const height = view?.innerHeight ?? 0;
    menu.style.position = "fixed";
    menu.style.margin = "0";
    const size = menu.getBoundingClientRect();
    const left = Math.max(0, Math.min(anchor.left, width - size.width));
    const below = anchor.bottom;
    const top = below + size.height <= height || anchor.top < size.height ? below : anchor.top - size.height;
    menu.style.left = `${left}px`;
    menu.style.top = `${Math.max(0, top)}px`;
  }

  /**
   * Closes the open menu, and moves the focus: to its button, or to what had the focus before
   * the menu bar, or nowhere.
   */
  private closeMenu(focus: "button" | "return" | "none"): void {
    const open = this.open;
    if (open === null) {
      return;
    }
    this.open = null;
    open.button.setAttribute("aria-expanded", "false");
    if (open.menu.matches(":popover-open")) {
      open.menu.hidePopover?.();
    }
    if (focus === "button") {
      open.button.focus();
    } else if (focus === "return") {
      const target = this.returnFocus;
      this.returnFocus = null;
      if (target !== null && target.isConnected) {
        target.focus();
      } else {
        open.button.focus();
      }
    }
  }

  private focusItem(menu: Element, which: "first" | "last"): void {
    const items = enabledItems(menu);
    (which === "first" ? items[0] : items.at(-1))?.focus();
  }

  /** Chooses an item: the menu closes, the focus goes back where it was, and Swift hears a click. */
  private choose(item: HTMLElement): void {
    if (isDisabled(item)) {
      return;
    }
    const inBar = this.open !== null && this.barOf(this.open.button) !== null;
    this.closeMenu(inBar ? "return" : "button");
    this.choosing = true;
    try {
      item.click();
    } finally {
      this.choosing = false;
    }
  }

  // MARK: Events

  private click(event: MouseEvent): void {
    const target = event.target;
    if (!this.inRoot(target)) {
      return;
    }
    const button = target.closest<HTMLElement>(MENU_BUTTON);
    if (button !== null && this.root.contains(button)) {
      if (this.open?.button === button) {
        this.closeMenu("button");
      } else {
        if (this.barOf(button) !== null && !this.barOf(button)!.contains(this.document.activeElement)) {
          this.rememberFocus();
        }
        this.openMenu(button, "first");
      }
      return;
    }
    const item = target.closest<HTMLElement>(ITEM);
    if (item !== null && !this.choosing && this.open?.menu.contains(item)) {
      // A click on an item, by the user or a script: closing first puts the focus back in place
      // before Swift acts on the choice. The click goes on to the item's listener.
      if (isDisabled(item)) {
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      const inBar = this.barOf(this.open.button) !== null;
      this.closeMenu(inBar ? "return" : "button");
    }
  }

  private rememberFocus(): void {
    const active = this.document.activeElement;
    this.returnFocus = isFocusable(active) && active !== this.document.body ? active : null;
  }

  private focusin(event: FocusEvent): void {
    const target = event.target;
    if (!this.inRoot(target)) {
      return;
    }
    const bar = this.barOf(target);
    const from = event.relatedTarget;
    if (bar !== null && !(isElement(from) && bar.contains(from)) && this.open === null) {
      if (isFocusable(from) && from.closest('[role="menu"]') === null) {
        this.returnFocus = from;
      }
    }
  }

  private pointerover(event: Event): void {
    // With a menu of a menu bar open, pointing at another of the bar's buttons opens its menu.
    const open = this.open;
    if (open === null || !this.inRoot(event.target)) {
      return;
    }
    const button = (event.target as Element).closest<HTMLElement>(MENU_BUTTON);
    const bar = this.barOf(open.button);
    if (button !== null && button !== open.button && bar !== null && this.barOf(button) === bar) {
      this.openMenu(button, "none");
    }
  }

  private toggled(event: Event): void {
    const open = this.open;
    if (open !== null && event.target === open.menu && (event as Event & { newState?: string }).newState === "closed") {
      const active = this.document.activeElement;
      const focusInside = active === null || active === this.document.body || open.menu.contains(active);
      this.open = null;
      open.button.setAttribute("aria-expanded", "false");
      if (focusInside) {
        open.button.focus();
      }
    }
  }

  private keyup(event: KeyboardEvent): void {
    if (event.key === "Alt" && this.altAlone) {
      this.altAlone = false;
      const bar = this.barWithKey("alt");
      if (bar !== null) {
        event.preventDefault();
        this.toggleBarFocus(bar);
      }
    }
  }

  /** The menu bar whose `aria-keyshortcuts` names `key`. */
  private barWithKey(key: string): Element | null {
    for (const bar of this.root.querySelectorAll('[role="menubar"]')) {
      if (keyShortcuts(bar).includes(key)) {
        return bar;
      }
    }
    return null;
  }

  /** Moves the focus into the menu bar, or back out of it when it's there. */
  private toggleBarFocus(bar: Element): void {
    if (bar.contains(this.document.activeElement)) {
      this.closeMenu("none");
      const target = this.returnFocus;
      this.returnFocus = null;
      target?.focus();
      return;
    }
    this.rememberFocus();
    this.barButtons(bar)[0]?.focus();
  }

  private keydown(event: KeyboardEvent): void {
    this.altAlone = event.key === "Alt" && !event.ctrlKey && !event.metaKey && !event.shiftKey;
    // The menu bar's own keys work from anywhere in an app's page, which the app owns; the
    // rest only inside the root.
    if (!this.documentKeys && !this.inRoot(event.target)) {
      return;
    }
    if (event.key === "F10" && !event.altKey && !event.ctrlKey && !event.metaKey && !event.shiftKey) {
      const bar = this.barWithKey("f10");
      if (bar !== null) {
        event.preventDefault();
        this.toggleBarFocus(bar);
        return;
      }
    }
    if (event.altKey && !event.ctrlKey && !event.metaKey && event.key.length === 1) {
      // Alt and a menu's letter opens that menu.
      const shortcut = `alt+${event.key.toLowerCase()}`;
      for (const button of this.root.querySelectorAll<HTMLElement>(MENU_BUTTON)) {
        if (keyShortcuts(button).includes(shortcut)) {
          event.preventDefault();
          event.stopPropagation();
          if (this.barOf(button) !== null && !this.barOf(button)!.contains(this.document.activeElement)) {
            this.rememberFocus();
          }
          this.openMenu(button, "first");
          return;
        }
      }
    }
    const target = event.target;
    if (!isElement(target)) {
      return;
    }
    const open = this.open;
    if (open !== null && open.menu.contains(target)) {
      this.menuKey(event, open);
      return;
    }
    const button = target.closest<HTMLElement>(MENU_BUTTON);
    if (button !== null && button !== undefined && this.root.contains(button)) {
      this.buttonKey(event, button);
    }
  }

  /** A key on a menu's button, or on a menu bar's. */
  private buttonKey(event: KeyboardEvent, button: HTMLElement): void {
    const bar = this.barOf(button);
    switch (event.key) {
      case "Enter":
      case " ":
      case "ArrowDown":
        event.preventDefault();
        this.openMenu(button, "first");
        return;
      case "ArrowUp":
        event.preventDefault();
        this.openMenu(button, "last");
        return;
      case "Escape":
        if (bar !== null && this.returnFocus !== null) {
          event.preventDefault();
          this.toggleBarFocus(bar);
        }
        return;
    }
    if (bar !== null) {
      const buttons = this.barButtons(bar);
      const index = buttons.indexOf(button);
      const next = (offset: number) => buttons[(index + offset + buttons.length) % buttons.length];
      const move = { ArrowRight: next(1), ArrowLeft: next(-1), Home: buttons[0], End: buttons.at(-1) }[event.key];
      if (move !== undefined) {
        event.preventDefault();
        move.focus();
      }
    }
  }

  /** A key inside an open menu. */
  private menuKey(event: KeyboardEvent, open: { button: HTMLElement; menu: PopoverElement }): void {
    const items = enabledItems(open.menu);
    const current = items.indexOf(this.document.activeElement as HTMLElement);
    const focusAt = (index: number) => items[(index + items.length) % items.length]?.focus();
    switch (event.key) {
      case "ArrowDown":
        event.preventDefault();
        focusAt(current + 1);
        return;
      case "ArrowUp":
        event.preventDefault();
        focusAt(current < 0 ? -1 : current - 1);
        return;
      case "Home":
        event.preventDefault();
        focusAt(0);
        return;
      case "End":
        event.preventDefault();
        focusAt(-1);
        return;
      case "Enter":
      case " ": {
        event.preventDefault();
        const item = (this.document.activeElement as Element | null)?.closest<HTMLElement>(ITEM);
        if (item !== null && item !== undefined && open.menu.contains(item)) {
          this.choose(item);
        }
        return;
      }
      case "Escape":
        event.preventDefault();
        event.stopPropagation();
        this.closeMenu("button");
        return;
      case "Tab":
        this.closeMenu("none");
        return;
      case "ArrowLeft":
      case "ArrowRight": {
        const bar = this.barOf(open.button);
        if (bar === null) {
          return;
        }
        event.preventDefault();
        const buttons = this.barButtons(bar);
        const index = buttons.indexOf(open.button);
        const next = buttons[(index + (event.key === "ArrowRight" ? 1 : -1) + buttons.length) % buttons.length];
        if (next !== undefined) {
          this.openMenu(next, "first");
        }
        return;
      }
    }
    // Type-ahead: the next item whose title starts with the letter.
    if (event.key.length === 1 && !event.ctrlKey && !event.metaKey && !event.altKey) {
      const letter = event.key.toLowerCase();
      const start = current + 1;
      for (let offset = 0; offset < items.length; offset++) {
        const item = items[(start + offset) % items.length];
        if (item?.textContent?.trim().toLowerCase().startsWith(letter)) {
          event.preventDefault();
          item.focus();
          return;
        }
      }
    }
  }
}
