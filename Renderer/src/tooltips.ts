/**
 * Tooltips: the one shared element that shows the text of `.help`, which Swift sends as the
 * `data-spar-help` attribute on a view's element. "Tooltips" in docs/protocol.md is the contract.
 *
 * - It shows after `--spar-tooltip-delay` over an element with the attribute, and for keyboard
 *   focus (not pointer focus) after the same delay. Touch has no hover, so it shows nothing.
 * - Moving to another element within a moment of one hiding shows the next at once.
 * - The pointer may move onto the tooltip. Escape hides it without moving the focus, and so does
 *   pressing, scrolling or leaving.
 * - It sits below the element, above it when there is no room below, inside the window. An element
 *   with `display: contents`, as a menu's anchor is, sits it by the boxes of its content.
 * - The text is also the element's `aria-description`, which Swift sets, so the tooltip itself
 *   is hidden from assistive technology.
 * - A menu picker's button with no `.help` of its own shows its full title when, and only when,
 *   the title it shows is cut with an ellipsis; that is decided when the tooltip is about to show.
 *   The button's `aria-label` already names the full title, so nothing is added for assistive
 *   technology.
 */

import { type Rect, placeFixed } from "./placement.ts";

const TARGET = "[data-spar-help]";
/** A menu picker's button, whose title may be cut: its tooltip is the full title. */
const PICKER_BUTTON = ".spar-picker-button";
const PICKER_VALUE = ".spar-picker-value";
const DEFAULT_DELAY = 500;
const DEFAULT_OFFSET = 8;
/** How soon after one tooltip hides the next shows with no delay. */
const WARM_WINDOW = 300;
/** How long the pointer may be away from both the element and the tooltip before it hides. */
const LEAVE_GRACE = 150;

type PopoverElement = HTMLElement & { showPopover?: () => void; hidePopover?: () => void };

/** The clock a tooltip uses, which a test replaces. */
export interface TooltipTimers {
  now(): number;
  set(callback: () => void, milliseconds: number): unknown;
  clear(handle: unknown): void;
}

const realTimers: TooltipTimers = {
  now: () => performance.now(),
  set: (callback, milliseconds) => setTimeout(callback, milliseconds),
  clear: (handle) => clearTimeout(handle as ReturnType<typeof setTimeout>),
};

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

/**
 * The nearest element at or above `target` that has a tooltip: one with `.help`, or else a menu
 * picker's button, which has one only while its title is cut.
 */
function targetOf(target: EventTarget | null): HTMLElement | null {
  if (!isElement(target)) {
    return null;
  }
  return (target.closest(TARGET) ?? target.closest(PICKER_BUTTON)) as HTMLElement | null;
}

/**
 * What the tooltip for `target` says: its `.help`, or for a menu picker's button the full title
 * when the visible title is cut, and nothing otherwise.
 */
function tipText(target: HTMLElement): string {
  const help = target.getAttribute("data-spar-help");
  if (help !== null) {
    return help;
  }
  if (!target.matches(PICKER_BUTTON)) {
    return "";
  }
  const value = target.querySelector<HTMLElement>(PICKER_VALUE);
  return value !== null && value.scrollWidth > value.clientWidth ? (value.textContent ?? "") : "";
}

/** A length token in milliseconds or pixels, from a computed custom property's text. */
function parseToken(text: string, unit: "ms" | "px"): number | null {
  const match = /^\s*(-?\d*\.?\d+)\s*(ms|s|px)?\s*$/.exec(text);
  if (match === null) {
    return null;
  }
  const value = Number(match[1]);
  if (unit === "ms") {
    return match[2] === "s" ? value * 1000 : value;
  }
  return match[2] === "px" || match[2] === undefined ? value : null;
}

export class Tooltips {
  private readonly root: Element;
  private readonly document: Document;
  private readonly timers: TooltipTimers;
  private readonly listeners: [EventTarget, string, (event: Event) => void, boolean][] = [];
  /** The shared element, made on first use. */
  private tip: PopoverElement | null = null;
  /** The element the tooltip shows for, or is waiting to show for. */
  private target: HTMLElement | null = null;
  private visible = false;
  private showTimer: unknown = null;
  private hideTimer: unknown = null;
  /** When the last tooltip hid, for the warm window. */
  private hiddenAt = Number.NEGATIVE_INFINITY;
  private observer: MutationObserver | null = null;

  constructor(root: Element, timers: TooltipTimers = realTimers) {
    this.root = root;
    this.document = root.ownerDocument;
    this.timers = timers;
    this.listen(root, "pointerover", (event) => this.pointerover(event as PointerEvent), true);
    this.listen(root, "pointerout", (event) => this.pointerout(event as PointerEvent), true);
    this.listen(root, "focusin", (event) => this.focusin(event as FocusEvent), true);
    this.listen(root, "focusout", (event) => this.focusout(event as FocusEvent), true);
    this.listen(root, "pointerdown", () => this.hide(), true);
    // Keys pressed with nothing focused land on the document's body, outside the root.
    this.listen(this.document, "keydown", (event) => this.keydown(event as KeyboardEvent), true);
    this.listen(this.document, "scroll", () => this.hide(), true);
  }

  /** Removes every listener and the tooltip element, as the session closes. */
  close(): void {
    this.hide();
    for (const [target, type, listener, capture] of this.listeners) {
      target.removeEventListener(type, listener, capture);
    }
    this.listeners.length = 0;
    this.tip?.remove();
    this.tip = null;
  }

  private listen(target: EventTarget, type: string, listener: (event: Event) => void, capture: boolean): void {
    target.addEventListener(type, listener, capture);
    this.listeners.push([target, type, listener, capture]);
  }

  private inRoot(target: HTMLElement | null): target is HTMLElement {
    return target !== null && this.root.contains(target);
  }

  // MARK: Events

  private pointerover(event: PointerEvent): void {
    if (event.pointerType === "touch") {
      return;
    }
    const target = targetOf(event.target);
    if (!this.inRoot(target)) {
      return;
    }
    this.cancelHide();
    if (target === this.target) {
      return;
    }
    this.request(target);
  }

  private pointerout(event: PointerEvent): void {
    if (event.pointerType === "touch" || this.target === null) {
      return;
    }
    const to = event.relatedTarget;
    const stays =
      isElement(to) && (this.target.contains(to) || (this.tip?.contains(to) ?? false));
    if (!stays && targetOf(event.target) === this.target) {
      this.leave();
    }
  }

  private focusin(event: FocusEvent): void {
    const target = targetOf(event.target);
    if (!this.inRoot(target) || !this.isKeyboardFocus(event.target as Element)) {
      return;
    }
    this.cancelHide();
    if (target !== this.target) {
      this.request(target);
    }
  }

  private focusout(event: FocusEvent): void {
    if (this.target !== null && targetOf(event.target) === this.target) {
      this.hide();
    }
  }

  private keydown(event: KeyboardEvent): void {
    if (event.key !== "Escape" || !this.visible) {
      return;
    }
    // One Escape hides the tooltip and nothing else, so a dialog it sits over stays open.
    event.preventDefault();
    event.stopPropagation();
    this.hide();
  }

  /** Whether focus on `element` came from the keyboard, which is the only focus that shows a tip. */
  private isKeyboardFocus(element: Element): boolean {
    try {
      return element.matches(":focus-visible");
    } catch {
      return true;
    }
  }

  // MARK: Showing and hiding

  /** Shows the tooltip for `target` after the delay, or at once right after another hid. */
  private request(target: HTMLElement): void {
    const wasVisible = this.visible;
    this.hide();
    this.target = target;
    const warm = wasVisible || this.timers.now() - this.hiddenAt < WARM_WINDOW;
    if (warm) {
      this.show();
    } else {
      this.showTimer = this.timers.set(() => this.show(), this.delay());
    }
  }

  /** The pointer left the element and the tooltip: hide after a moment, unless it comes back. */
  private leave(): void {
    if (!this.visible) {
      this.hide();
      return;
    }
    this.cancelHide();
    this.hideTimer = this.timers.set(() => this.hide(), LEAVE_GRACE);
  }

  private cancelHide(): void {
    if (this.hideTimer !== null) {
      this.timers.clear(this.hideTimer);
      this.hideTimer = null;
    }
  }

  private show(): void {
    this.showTimer = null;
    const target = this.target;
    const text = target === null ? "" : tipText(target);
    if (target === null || text === "" || !this.root.contains(target)) {
      this.hide();
      return;
    }
    const tip = this.element();
    // A modal dialog makes the rest of the page inert, so a tooltip for something in one sits in
    // it; otherwise the pointer could not move onto the tooltip.
    const home = (target.closest("dialog") as HTMLElement | null) ?? this.document.body ?? this.root;
    if (tip.parentNode !== home) {
      home.append(tip);
    }
    tip.textContent = text;
    tip.showPopover?.();
    this.visible = true;
    this.place(tip, target);
    this.watch(target);
  }

  private hide(): void {
    if (this.showTimer !== null) {
      this.timers.clear(this.showTimer);
      this.showTimer = null;
    }
    this.cancelHide();
    this.observer?.disconnect();
    this.observer = null;
    if (this.visible) {
      this.tip?.hidePopover?.();
      this.visible = false;
      this.hiddenAt = this.timers.now();
    }
    this.target = null;
  }

  /** Keeps the text right while it shows, and hides it when its element goes. */
  private watch(target: HTMLElement): void {
    if (typeof MutationObserver === "undefined") {
      return;
    }
    this.observer = new MutationObserver(() => {
      const text = tipText(target);
      if (!this.root.contains(target) || text === "") {
        this.hide();
      } else if (this.tip !== null && this.tip.textContent !== text) {
        this.tip.textContent = text;
        this.place(this.tip, target);
      }
    });
    this.observer.observe(this.root, {
      attributes: true,
      attributeFilter: ["data-spar-help"],
      childList: true,
      characterData: true,
      subtree: true,
    });
  }

  private element(): PopoverElement {
    if (this.tip !== null) {
      return this.tip;
    }
    const tip = this.document.createElement("div") as PopoverElement;
    tip.className = "spar-tooltip";
    tip.setAttribute("popover", "manual");
    tip.setAttribute("role", "tooltip");
    // The text is already the target's `aria-description`; showing it again would read it twice.
    tip.setAttribute("aria-hidden", "true");
    tip.addEventListener("pointerover", () => this.cancelHide());
    tip.addEventListener("pointerout", (event) => {
      const to = (event as PointerEvent).relatedTarget;
      const stays = isElement(to) && ((this.target?.contains(to) ?? false) || tip.contains(to));
      if (!stays) {
        this.leave();
      }
    });
    this.tip = tip;
    return tip;
  }

  private place(tip: HTMLElement, target: HTMLElement): void {
    const view = this.document.defaultView;
    const offset = this.token("--spar-popover-offset", "px") ?? DEFAULT_OFFSET;
    const rect = this.anchorRect(target);
    // Measured with no position, so the width isn't squeezed by where the last tooltip sat.
    tip.style.left = "0px";
    tip.style.top = "0px";
    placeFixed(
      tip,
      { left: rect.left, top: rect.top - offset, right: rect.right, bottom: rect.bottom + offset },
      { width: view?.innerWidth ?? 0, height: view?.innerHeight ?? 0 },
    );
  }

  /**
   * The rectangle the tooltip sits beside. An element with `display: contents` (a menu's anchor)
   * has no box of its own, and reports a rectangle of zeros, which would put the tooltip at the
   * window's corner; its rectangle is that of the boxes of its content instead.
   */
  private anchorRect(target: HTMLElement): Rect {
    const own = target.getBoundingClientRect();
    const view = this.document.defaultView;
    if (typeof view?.getComputedStyle !== "function" || view.getComputedStyle(target).display !== "contents") {
      return own;
    }
    const union: Rect = { left: Infinity, top: Infinity, right: -Infinity, bottom: -Infinity };
    const add = (element: Element): void => {
      // A menu or popover that is open sits in the top layer, away from its anchor.
      if (element.hasAttribute("popover")) {
        return;
      }
      if (view.getComputedStyle(element).display === "contents") {
        for (const child of element.children) {
          add(child);
        }
        return;
      }
      const rect = element.getBoundingClientRect();
      if (rect.width > 0 || rect.height > 0) {
        union.left = Math.min(union.left, rect.left);
        union.top = Math.min(union.top, rect.top);
        union.right = Math.max(union.right, rect.right);
        union.bottom = Math.max(union.bottom, rect.bottom);
      }
    };
    for (const child of target.children) {
      add(child);
    }
    return union.left <= union.right ? union : own;
  }

  private delay(): number {
    return this.token("--spar-tooltip-delay", "ms") ?? DEFAULT_DELAY;
  }

  private token(name: string, unit: "ms" | "px"): number | null {
    const view = this.document.defaultView;
    if (typeof view?.getComputedStyle !== "function") {
      return null;
    }
    return parseToken(view.getComputedStyle(this.root).getPropertyValue(name), unit);
  }
}
