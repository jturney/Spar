/**
 * Popovers: a view's content shown beside it, which the renderer opens, places and dismisses
 * itself. Swift sends the popover's element and calls `showPopover` once it is mounted, and
 * hears only a `spar-dismiss` event when the page closes it. "Popovers" in docs/protocol.md is
 * the contract.
 *
 * - A popover is an element with the `popover` attribute (`auto`) and `role="dialog"`, right
 *   after the element it points at, its anchor. `data-spar-edge` names the side it prefers.
 * - It is placed beside the anchor on that side, on the other when there is no room, inside the
 *   window, and follows the anchor as the page scrolls, resizes or reflows.
 * - A click outside it or Escape closes it, which the page does itself as it does for any
 *   `auto` popover. The renderer then sends `spar-dismiss` on the popover, gives the focus back
 *   to where it was, and swallows the click on the anchor that the same press produces, so a
 *   button that opens the popover does not open it again.
 * - It is closed too when its anchor is no longer rendered, as when a navigation screen hides.
 */

import { placeBeside, type Rect, type Side } from "./placement.ts";

type PopoverElement = HTMLElement & { showPopover?: () => void; hidePopover?: () => void };

const DEFAULT_GAP = 8;
const DEFAULT_ARROW = 8;
/** The space a popover keeps from the window's edges. */
const EDGE_MARGIN = 8;
/** How long after a press on an anchor its click is swallowed, for engines that delay it. */
const SWALLOW_MILLISECONDS = 500;
/** What the focus goes to when a popover opens, in document order. */
const FOCUSABLE =
  "[autofocus], button:not([disabled]), input:not([disabled]):not([type=\"hidden\"]), textarea:not([disabled]), " +
  "select:not([disabled]), a[href], [tabindex]:not([tabindex=\"-1\"]), [contenteditable]:not([contenteditable=\"false\"])";

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

/** A popover that is open, and what it needs to close well. */
interface Open {
  popover: PopoverElement;
  /** The element right before the popover, which it points at. */
  anchor: HTMLElement | null;
  /** What had the focus, or was clicked, when it opened: where the focus goes when it closes. */
  opener: Element | null;
  observer: ResizeObserver | null;
}

/** A press on an anchor whose popover is open, whose click is to be swallowed. */
interface Armed {
  anchor: Element;
  /** When the swallowing ends: never until the press is released, then a moment after. */
  until: number;
}

export class Popovers {
  private readonly root: Element;
  private readonly document: Document;
  private readonly now: () => number;
  private readonly open = new Map<Element, Open>();
  private armed: Armed | null = null;
  private readonly listeners: [EventTarget, string, (event: Event) => void, boolean][] = [];

  /** @param now The clock, for the swallow window; a parameter so tests can move it. */
  constructor(root: Element, now: () => number = () => Date.now()) {
    this.root = root;
    this.document = root.ownerDocument;
    this.now = now;
    // `toggle` doesn't bubble, so the root hears it in the capture phase.
    this.listen(root, "toggle", (event) => this.toggled(event), true);
    this.listen(root, "click", (event) => this.clicked(event), true);
    this.listen(this.document, "pointerdown", (event) => this.pressed(event), true);
    this.listen(this.document, "pointerup", () => this.released(), true);
    this.listen(this.document, "pointercancel", () => (this.armed = null), true);
    // A scroll of the page or of any ancestor of an anchor moves it.
    this.listen(this.document, "scroll", (event) => this.scrolled(event), true);
    const view = this.document.defaultView;
    if (view !== null && view !== undefined) {
      this.listen(view, "resize", () => this.placeAll(), false);
    }
  }

  /** Closes every popover and removes every listener, as the session closes. */
  close(): void {
    for (const entry of [...this.open.values()]) {
      this.finish(entry);
      this.hideElement(entry.popover);
    }
    this.open.clear();
    for (const [target, type, listener, capture] of this.listeners) {
      target.removeEventListener(type, listener, capture);
    }
    this.listeners.length = 0;
    this.armed = null;
  }

  private listen(target: EventTarget, type: string, listener: (event: Event) => void, capture: boolean): void {
    target.addEventListener(type, listener, capture);
    this.listeners.push([target, type, listener, capture]);
  }

  // MARK: Calls from Swift

  /**
   * Opens a popover, places it, and moves the focus into it. `opener` is what had the focus, or
   * was clicked, which gets it back when the popover closes. A popover that is open stays as it
   * is.
   */
  show(popover: PopoverElement, opener: Element | null): void {
    if (!popover.isConnected || this.open.has(popover)) {
      return;
    }
    const previous = popover.previousElementSibling;
    const anchor = isElement(previous) ? (previous as HTMLElement) : null;
    try {
      popover.showPopover?.();
    } catch {
      return;
    }
    const entry: Open = { popover, anchor, opener, observer: null };
    this.open.set(popover, entry);
    if (anchor !== null && !this.isRendered(anchor)) {
      // Its screen is hidden: it cannot point at anything.
      this.dismiss(entry);
      return;
    }
    this.place(entry);
    this.watch(entry);
    const first = popover.querySelector<HTMLElement>(FOCUSABLE) ?? popover;
    first.focus({ preventScroll: true });
  }

  /** Closes a popover Swift is done with, and gives the focus back. It does not send `spar-dismiss`. */
  hide(popover: PopoverElement): void {
    const entry = this.open.get(popover);
    if (entry === undefined) {
      return;
    }
    this.finish(entry);
    this.hideElement(popover);
    this.restoreFocus(entry);
  }

  // MARK: Closing

  /** The page closed the popover: a click outside it, Escape, or another popover opening. */
  private toggled(event: Event): void {
    const entry = this.open.get(event.target as Element);
    if (entry !== undefined && (event as Event & { newState?: string }).newState === "closed") {
      this.finish(entry);
      this.restoreFocus(entry);
      this.send(entry.popover);
    }
  }

  /** Closes a popover whose anchor is gone, and tells Swift, as for any dismissal. */
  private dismiss(entry: Open): void {
    this.finish(entry);
    this.hideElement(entry.popover);
    this.restoreFocus(entry);
    this.send(entry.popover);
  }

  /** Forgets an open popover, so its own closing is not taken for a dismissal. */
  private finish(entry: Open): void {
    this.open.delete(entry.popover);
    entry.observer?.disconnect();
    entry.observer = null;
  }

  private hideElement(popover: PopoverElement): void {
    try {
      if (popover.matches(":popover-open")) {
        popover.hidePopover?.();
      }
    } catch {
      // Already closed, or gone from the page.
    }
  }

  /** Gives the focus to the opener, unless it moved somewhere else. */
  private restoreFocus(entry: Open): void {
    const active = this.document.activeElement;
    const lost = active === null || active === this.document.body || entry.popover.contains(active);
    const opener = entry.opener as HTMLElement | null;
    if (lost && opener !== null && opener.isConnected && typeof opener.focus === "function") {
      opener.focus();
    }
  }

  private send(popover: Element): void {
    const View = this.document.defaultView as (Window & typeof globalThis) | null;
    const Custom = View?.CustomEvent ?? CustomEvent;
    popover.dispatchEvent(new Custom("spar-dismiss"));
  }

  // MARK: The click on the anchor

  /**
   * A press on the anchor of an open popover light-dismisses it when released, and the click
   * that follows would reach a button that opens the popover. That click is swallowed.
   */
  private pressed(event: Event): void {
    this.armed = null;
    const target = event.target;
    if (!isElement(target)) {
      return;
    }
    for (const entry of this.open.values()) {
      if (entry.anchor?.contains(target) === true && !entry.popover.contains(target)) {
        this.armed = { anchor: entry.anchor, until: Number.POSITIVE_INFINITY };
        return;
      }
    }
  }

  private released(): void {
    if (this.armed !== null) {
      this.armed.until = this.now() + SWALLOW_MILLISECONDS;
    }
  }

  private clicked(event: Event): void {
    const armed = this.armed;
    this.armed = null;
    if (armed !== null && isElement(event.target) && armed.anchor.contains(event.target) && this.now() <= armed.until) {
      event.preventDefault();
      event.stopPropagation();
    }
  }

  // MARK: Placement

  private isRendered(element: Element): boolean {
    return element.getClientRects().length > 0;
  }

  /** A length custom property of the popover, in pixels. */
  private token(popover: Element, name: string, fallback: number): number {
    const view = this.document.defaultView;
    const text = view?.getComputedStyle?.(popover).getPropertyValue(name) ?? "";
    const value = /^\s*(-?\d*\.?\d+)(px)?\s*$/.exec(text);
    return value === null ? fallback : Number(value[1]);
  }

  /** The side an edge names, as the screen has it: leading and trailing follow the text direction. */
  private sideOf(popover: Element, anchor: Element): Side {
    const edge = popover.getAttribute("data-spar-edge");
    if (edge === "top" || edge === "bottom" || edge === "left" || edge === "right") {
      return edge;
    }
    if (edge === "leading" || edge === "trailing") {
      const rtl = this.document.defaultView?.getComputedStyle?.(anchor).direction === "rtl";
      return (edge === "leading") !== rtl ? "left" : "right";
    }
    return "bottom";
  }

  private placeAll(): void {
    for (const entry of [...this.open.values()]) {
      this.place(entry);
    }
  }

  private place(entry: Open): void {
    const { popover, anchor } = entry;
    if (anchor === null) {
      return;
    }
    if (!this.isRendered(anchor)) {
      this.dismiss(entry);
      return;
    }
    const view = this.document.defaultView;
    const size = { width: view?.innerWidth ?? 0, height: view?.innerHeight ?? 0 };
    const arrow = this.token(popover, "--spar-popover-arrow-size", DEFAULT_ARROW);
    const gap = this.token(popover, "--spar-popover-offset", DEFAULT_GAP);
    const box = popover.getBoundingClientRect();
    const anchorRect: Rect = anchor.getBoundingClientRect();
    const placement = placeBeside(anchorRect, { width: box.width, height: box.height }, size, this.sideOf(popover, anchor), {
      gap,
      margin: EDGE_MARGIN,
      arrowInset: 2 * arrow,
    });
    popover.style.left = `${placement.left}px`;
    popover.style.top = `${placement.top}px`;
    popover.setAttribute("data-spar-side", placement.side);
    popover.style.setProperty("--spar-popover-arrow-offset", `${placement.arrow}px`);
  }

  /** Follows the size of the popover and of its anchor. */
  private watch(entry: Open): void {
    const View = this.document.defaultView as (Window & typeof globalThis) | null;
    if (View?.ResizeObserver === undefined || entry.anchor === null) {
      return;
    }
    const observer = new View.ResizeObserver(() => this.place(entry));
    observer.observe(entry.popover);
    observer.observe(entry.anchor);
    entry.observer = observer;
  }

  private scrolled(event: Event): void {
    const target = event.target;
    for (const entry of [...this.open.values()]) {
      if (target === this.document || (isElement(target) && entry.anchor !== null && target.contains(entry.anchor))) {
        this.place(entry);
      }
    }
  }
}
