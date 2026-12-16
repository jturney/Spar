/**
 * Drag and drop between views in one window, run by the page. "Drag and drop" in
 * docs/protocol.md is the contract.
 *
 * Swift marks a draggable view's element with `data-spar-drag` and a drop destination's with
 * `data-spar-drop`, each holding an opaque token for the payload's type. The page starts a drag
 * only from an element with the attribute, and highlights only destinations whose token is the
 * same, at once and with no round trip; the payload never leaves Swift. What Swift hears are
 * custom events on the two elements, which it forwards with ordinary `listen` ops:
 *
 * - `spar-dragstart` on the source when a drag starts;
 * - `spar-dragenter` and `spar-dragleave` on a destination when the drag comes over it or
 *   leaves it, only on a change;
 * - `spar-drop` on the destination the drag is released over, with `x` and `y` from its
 *   top-left corner;
 * - `spar-dragend` on the source when the drag ends, `dropped`, `cancelled` or `refused`.
 *
 * Swift may answer a drag's start with `refuseDrops`, naming destinations that refuse what is
 * dragged and why (v8). A refusing destination gets `spar-drop-refused` and the reason as its
 * `aria-description` until the drag ends; it is still targeted, but releasing on it, or Enter,
 * ends the drag as `refused` with no drop. Until Swift answers, every destination of the token
 * takes the drag.
 *
 * Pointer events drive it, not HTML5 drag and drop, so every engine behaves the same and touch
 * works. A mouse or pen starts a drag once it moves `--spar-drag-threshold` with the button held;
 * a finger, after resting `--spar-drag-hold`, so a swipe still scrolls. The pointer is
 * captured, a preview (a clone of the source, `aria-hidden`) follows it, the source is marked
 * `spar-dragging`, and a scroller whose edge the pointer is near scrolls. Escape, a cancelled
 * pointer and the window losing focus cancel; the click that follows a drag is swallowed.
 *
 * The keyboard does the same move with no app code: a draggable element takes the focus, Space
 * or Enter picks it up, the arrow keys and Tab step through the matching destinations in the
 * order of the page, Enter drops it at the destination's center and Escape cancels, each step
 * announced in a polite live region. The same events go to Swift.
 */

import { scrollWithinNearest, type ScrollBox } from "./scroll.ts";

const SOURCE = "[data-spar-drag]";
const DESTINATION = "[data-spar-drop]";
/** The classes the page sets; Swift's class lists never name them. */
const DRAGGING = "spar-dragging";
const TARGETED = "spar-drop-targeted";
/** On a destination that refuses what is dragged. */
const REFUSED = "spar-drop-refused";
const PREVIEW = "spar-drag-preview";
/** On the document element while a pointer drag runs: no text selection, a grabbing cursor. */
const ACTIVE = "spar-drag-active";
/** On the document element while a pointer drag is over a refusing destination: a cursor that says no. */
const REFUSING = "spar-drag-refusing";

const DEFAULT_THRESHOLD = 4;
const DEFAULT_HOLD = 400;
/** A finger that moves this far before the hold ends is scrolling, not dragging. */
const TOUCH_SLOP = 8;
/** How close to a scroller's edge the pointer scrolls it, and how fast at the very edge. */
const EDGE = 32;
const EDGE_SPEED = 16;
/** The text style a view inherits, which its preview copies. */
const INHERITED_TEXT = [
  "font-family", "font-size", "font-weight", "font-style", "font-variant-numeric", "line-height",
  "letter-spacing", "color", "text-align", "direction",
];
/** How long after the keyboard's drag ends the focus waits for Swift's answer to the page. */
const KEEP_FOCUS_WINDOW = 10_000;
/** How long after a drag ends its click is swallowed, if no press comes first. */
const CLICK_WINDOW = 500;

/** The controls that take Space and Enter themselves, which the keyboard path leaves alone. */
const CONTROLS = new Set(["button", "input", "select", "textarea", "a"]);
const CONTROL_ROLES = new Set([
  "button", "checkbox", "radio", "switch", "link", "menuitem", "option", "tab", "textbox", "slider",
  "spinbutton", "combobox", "searchbox",
]);

/** The page's clock, hit testing and frames, which a test replaces. */
export interface DragEnvironment {
  now(): number;
  set(callback: () => void, milliseconds: number): unknown;
  clear(handle: unknown): void;
  /** Calls `callback` before the next paint; returns a handle for `cancelFrame`. */
  frame(callback: () => void): unknown;
  cancelFrame(handle: unknown): void;
  /** The elements at a point in the viewport, topmost first. */
  elementsAt(x: number, y: number): Element[];
}

function pageEnvironment(document: Document): DragEnvironment {
  const view = document.defaultView;
  return {
    now: () => performance.now(),
    set: (callback, milliseconds) => setTimeout(callback, milliseconds),
    clear: (handle) => clearTimeout(handle as ReturnType<typeof setTimeout>),
    frame: (callback) => view?.requestAnimationFrame(callback) ?? setTimeout(callback, 16),
    cancelFrame: (handle) => view?.cancelAnimationFrame(handle as number),
    elementsAt: (x, y) => (typeof document.elementsFromPoint === "function" ? document.elementsFromPoint(x, y) : []),
  };
}

/** A pixel or millisecond token, from a computed custom property's text. */
export function parseDragToken(text: string, unit: "ms" | "px"): number | null {
  const match = /^\s*(\d*\.?\d+)\s*(ms|s|px)?\s*$/.exec(text);
  if (match === null) {
    return null;
  }
  const value = Number(match[1]);
  if (unit === "ms") {
    return match[2] === "s" ? value * 1000 : match[2] === "px" ? null : value;
  }
  return match[2] === "px" || match[2] === undefined ? value : null;
}

/**
 * The destination for a drag of `token` among the elements at a point, topmost first: the
 * nearest element at or above one of them whose `data-spar-drop` is the same token.
 */
export function destinationAt(elements: readonly Element[], token: string, root: Element): Element | null {
  for (const element of elements) {
    for (let at = element.closest(DESTINATION); at !== null; at = at.parentElement?.closest(DESTINATION) ?? null) {
      if (!root.contains(at)) {
        break;
      }
      if (at.getAttribute("data-spar-drop") === token) {
        return at;
      }
    }
  }
  return null;
}

/** How far to scroll a scroller along one axis for a pointer at `position` in `[start, end]`. */
export function edgeStep(position: number, start: number, end: number): number {
  const size = Math.min(EDGE, (end - start) / 4);
  if (size <= 0) {
    return 0;
  }
  if (position < start + size) {
    return -Math.ceil(EDGE_SPEED * Math.min(1, (start + size - position) / size));
  }
  if (position > end - size) {
    return Math.ceil(EDGE_SPEED * Math.min(1, (position - (end - size)) / size));
  }
  return 0;
}

/** What a destination is called in an announcement: its label, or else its text. */
export function destinationName(element: Element): string {
  const label = element.getAttribute("aria-label")?.trim();
  if (label) {
    return label;
  }
  return (element.textContent ?? "").replace(/\s+/g, " ").trim();
}

/** What the keyboard hears for a destination that refuses the drag: its name and the reason. */
export function refusalText(element: Element, reason: string): string {
  const name = destinationName(element);
  return `${name ? `${name}, ` : ""}refused: ${reason}`;
}

/** Whether an element handles Space and Enter itself, so they can't pick it up. */
function isControl(element: Element): boolean {
  if (CONTROLS.has(element.localName)) {
    return true;
  }
  const role = element.getAttribute("role");
  return role !== null && CONTROL_ROLES.has(role);
}

function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

/** A press on a draggable element that may become a drag. */
interface Press {
  source: HTMLElement;
  pointerId: number;
  pointerType: string;
  x: number;
  y: number;
  /** A finger's hold, until it ends or the finger moves. */
  hold: unknown;
}

/** The drag in progress. */
interface Drag {
  source: HTMLElement;
  token: string;
  /** The destination now highlighted. */
  target: Element | null;
  /** For a pointer drag; `null` for the keyboard. */
  pointer: { id: number; x: number; y: number; dx: number; dy: number; preview: HTMLElement } | null;
  /** For the keyboard: the matching destinations, in the order of the page. */
  places: Element[];
  /** The destinations that refuse it, with the reason and the `aria-description` to put back. */
  refused: Map<Element, { reason: string; description: string | null }>;
}

export class Drags {
  private readonly root: Element;
  private readonly document: Document;
  private readonly environment: DragEnvironment;
  private readonly listeners: [EventTarget, string, (event: Event) => void, AddEventListenerOptions][] = [];
  private press: Press | null = null;
  private drag: Drag | null = null;
  /** Until when the click after a drag is swallowed. */
  private swallowClickUntil = Number.NEGATIVE_INFINITY;
  private scrollFrame: unknown = null;
  /** Puts the page's classes back if a frame from Swift replaces a class list mid-drag. */
  private classWatch: MutationObserver | null = null;
  /** Makes new draggable elements reachable from the keyboard. */
  private readonly sources: MutationObserver | null = null;
  /** The attributes this module added to each draggable element, to take off again. */
  private readonly prepared = new Map<Element, string[]>();
  private hint: HTMLElement | null = null;
  /** After the keyboard's drag ends: where the focus goes once Swift's answer has changed the page. */
  private keeper: {
    source: Element;
    token: string;
    text: string;
    target: Element | null;
    observer: MutationObserver;
    timer: unknown;
  } | null = null;
  private live: HTMLElement | null = null;
  private readonly hintId: string;
  private static sessions = 0;

  constructor(root: Element, environment?: DragEnvironment) {
    this.root = root;
    this.document = root.ownerDocument;
    this.environment = environment ?? pageEnvironment(this.document);
    Drags.sessions += 1;
    this.hintId = `spar-drag-hint-${Drags.sessions}`;
    const view = this.document.defaultView;
    this.listen(root, "pointerdown", (event) => this.pointerdown(event as PointerEvent), { capture: true });
    this.listen(this.document, "pointermove", (event) => this.pointermove(event as PointerEvent), { capture: true });
    this.listen(this.document, "pointerup", (event) => this.pointerup(event as PointerEvent), { capture: true });
    this.listen(this.document, "pointercancel", (event) => this.pointercancel(event as PointerEvent), { capture: true });
    // Once a finger's drag starts, the page must not also scroll. The listener has to be there
    // before the finger goes down for the engine to wait on it, so the root keeps one.
    this.listen(root, "touchmove", (event) => this.touchmove(event), { capture: true, passive: false });
    // An image or a link inside a draggable view would start the browser's own drag.
    this.listen(root, "dragstart", (event) => this.nativeDragstart(event), { capture: true });
    this.listen(root, "click", (event) => this.click(event), { capture: true });
    this.listen(root, "contextmenu", (event) => this.contextmenu(event), { capture: true });
    this.listen(this.document, "keydown", (event) => this.keydown(event as KeyboardEvent), { capture: true });
    this.listen(root, "focusout", (event) => this.focusout(event as FocusEvent), { capture: true });
    if (view !== null) {
      this.listen(view, "blur", () => this.cancel(), {});
    }
    if (typeof MutationObserver !== "undefined") {
      this.sources = new MutationObserver((records) => this.sourcesChanged(records));
      this.sources.observe(root, { subtree: true, childList: true, attributes: true, attributeFilter: ["data-spar-drag"] });
    }
    for (const source of root.querySelectorAll?.(SOURCE) ?? []) {
      this.prepare(source);
    }
  }

  /**
   * Called when a drag has ended, after its events, with a test of whether the pointer is now
   * over an element: by a hit test at the last pointer position, or, after a keyboard drag, by
   * the page's own hover state.
   */
  onEnd: ((isOver: (element: Element) => boolean) => void) | null = null;

  /** Whether a drag is in progress, from the pointer or the keyboard. */
  get isDragging(): boolean {
    return this.drag !== null;
  }

  /** Ends any drag, and removes every listener and element this module added. */
  close(): void {
    this.cancel();
    this.clearPress();
    for (const [target, type, listener, options] of this.listeners) {
      target.removeEventListener(type, listener, options);
    }
    this.listeners.length = 0;
    this.sources?.disconnect();
    for (const element of [...this.prepared.keys()]) {
      this.unprepare(element);
    }
    this.stopKeepingFocus();
    this.hint?.remove();
    this.hint = null;
    this.live?.remove();
    this.live = null;
  }

  private listen(target: EventTarget, type: string, listener: (event: Event) => void, options: AddEventListenerOptions): void {
    target.addEventListener(type, listener, options);
    this.listeners.push([target, type, listener, options]);
  }

  // MARK: Pointer

  private pointerdown(event: PointerEvent): void {
    this.swallowClickUntil = Number.NEGATIVE_INFINITY;
    if (this.drag !== null || event.button !== 0 || event.isPrimary === false) {
      return;
    }
    const source = isElement(event.target) ? (event.target.closest(SOURCE) as HTMLElement | null) : null;
    if (source === null || !this.root.contains(source) || this.isUnavailable(source)) {
      return;
    }
    this.clearPress();
    this.press = {
      source,
      pointerId: event.pointerId,
      pointerType: event.pointerType,
      x: event.clientX,
      y: event.clientY,
      hold: null,
    };
    if (event.pointerType === "touch") {
      const press = this.press;
      press.hold = this.environment.set(() => {
        press.hold = null;
        if (this.press === press) {
          this.begin(press, press.x, press.y);
        }
      }, this.token("--spar-drag-hold", "ms") ?? DEFAULT_HOLD);
    }
  }

  private pointermove(event: PointerEvent): void {
    const press = this.press;
    if (press !== null && event.pointerId === press.pointerId) {
      const distance = Math.hypot(event.clientX - press.x, event.clientY - press.y);
      if (press.pointerType === "touch") {
        if (distance > TOUCH_SLOP) {
          this.clearPress();
        }
        return;
      }
      if (distance >= (this.token("--spar-drag-threshold", "px") ?? DEFAULT_THRESHOLD)) {
        this.begin(press, event.clientX, event.clientY);
      }
      return;
    }
    const pointer = this.drag?.pointer;
    if (pointer === undefined || pointer === null || event.pointerId !== pointer.id) {
      return;
    }
    event.preventDefault();
    pointer.x = event.clientX;
    pointer.y = event.clientY;
    this.follow();
    this.startScrolling();
  }

  private pointerup(event: PointerEvent): void {
    if (this.press !== null && event.pointerId === this.press.pointerId) {
      this.clearPress();
      return;
    }
    const drag = this.drag;
    if (drag?.pointer === null || drag?.pointer === undefined || event.pointerId !== drag.pointer.id) {
      return;
    }
    drag.pointer.x = event.clientX;
    drag.pointer.y = event.clientY;
    this.retarget();
    const target = drag.target;
    if (target === null) {
      this.end("cancelled");
      return;
    }
    if (drag.refused.has(target)) {
      this.end("refused");
      return;
    }
    const box = target.getBoundingClientRect();
    this.end("dropped", { x: event.clientX - box.left, y: event.clientY - box.top });
  }

  private pointercancel(event: PointerEvent): void {
    if (this.press !== null && event.pointerId === this.press.pointerId) {
      this.clearPress();
    } else if (this.drag?.pointer?.id === event.pointerId) {
      this.cancel();
    }
  }

  private touchmove(event: Event): void {
    if (this.drag?.pointer !== null && this.drag?.pointer !== undefined && event.cancelable) {
      event.preventDefault();
    }
  }

  private nativeDragstart(event: Event): void {
    if (isElement(event.target) && event.target.closest(SOURCE) !== null) {
      event.preventDefault();
    }
  }

  private click(event: Event): void {
    if (this.environment.now() <= this.swallowClickUntil) {
      this.swallowClickUntil = Number.NEGATIVE_INFINITY;
      event.preventDefault();
      event.stopImmediatePropagation();
    }
  }

  private contextmenu(event: Event): void {
    if (this.drag?.pointer !== null && this.drag?.pointer !== undefined) {
      // A long press during a finger's drag is part of the drag.
      event.preventDefault();
      event.stopImmediatePropagation();
    } else if (this.press?.pointerType === "touch") {
      // The engine's long press came first: it is a context menu, not a drag.
      this.clearPress();
    }
  }

  private clearPress(): void {
    if (this.press?.hold !== null && this.press?.hold !== undefined) {
      this.environment.clear(this.press.hold);
    }
    this.press = null;
  }

  /** A press became a drag. */
  private begin(press: Press, x: number, y: number): void {
    this.clearPress();
    const source = press.source;
    const token = source.getAttribute("data-spar-drag");
    if (token === null || !this.root.contains(source)) {
      return;
    }
    try {
      source.setPointerCapture?.(press.pointerId);
    } catch {
      // A pointer the page didn't see go down (a synthetic one) can't be captured; the
      // document still hears its moves.
    }
    const box = source.getBoundingClientRect();
    const preview = this.preview(source, box);
    this.drag = {
      source,
      token,
      target: null,
      pointer: { id: press.pointerId, x, y, dx: press.x - box.left, dy: press.y - box.top, preview },
      places: [],
      refused: new Map(),
    };
    this.document.documentElement?.classList.add(ACTIVE);
    this.document.getSelection?.()?.removeAllRanges();
    this.mark(source, DRAGGING);
    source.dispatchEvent(new CustomEvent("spar-dragstart"));
    this.follow();
  }

  /** A copy of the source's box that follows the pointer, in the top layer. */
  private preview(source: HTMLElement, box: DOMRect): HTMLElement {
    const preview = source.cloneNode(true) as HTMLElement;
    for (const element of [preview, ...preview.querySelectorAll("*")]) {
      for (const name of ["id", "data-spar-drag", "data-spar-drop", "data-spar-help", "tabindex", "aria-describedby", "aria-roledescription"]) {
        element.removeAttribute(name);
      }
    }
    preview.classList.remove(DRAGGING, TARGETED, REFUSED);
    preview.classList.add(PREVIEW);
    preview.setAttribute("aria-hidden", "true");
    preview.setAttribute("popover", "manual");
    preview.inert = true;
    // The copy sits outside the source's ancestors, so it takes the text style it inherited
    // from them with it.
    const computed = this.document.defaultView?.getComputedStyle(source);
    for (const property of INHERITED_TEXT) {
      const value = computed?.getPropertyValue(property);
      if (value) {
        preview.style.setProperty(property, value);
      }
    }
    preview.style.width = `${box.width}px`;
    preview.style.height = `${box.height}px`;
    preview.style.left = `${box.left}px`;
    preview.style.top = `${box.top}px`;
    // In a modal dialog, the rest of the page is inert; the preview goes where the source is.
    const home = (source.closest("dialog") as HTMLElement | null) ?? this.document.body ?? this.root;
    home.append(preview);
    try {
      preview.showPopover?.();
    } catch {
      // Without a top layer the preview still shows, fixed above the page.
    }
    return preview;
  }

  /** Moves the preview to the pointer and finds the destination under it. */
  private follow(): void {
    const pointer = this.drag?.pointer;
    if (pointer === null || pointer === undefined) {
      return;
    }
    pointer.preview.style.left = `${pointer.x - pointer.dx}px`;
    pointer.preview.style.top = `${pointer.y - pointer.dy}px`;
    this.retarget();
  }

  private retarget(): void {
    const drag = this.drag;
    if (drag?.pointer === null || drag?.pointer === undefined) {
      return;
    }
    const elements = this.environment.elementsAt(drag.pointer.x, drag.pointer.y).filter((element) => !drag.pointer?.preview.contains(element));
    this.target(destinationAt(elements, drag.token, this.root));
  }

  /** Highlights `target`, if it isn't already, and tells Swift about the change. */
  private target(target: Element | null): void {
    const drag = this.drag;
    if (drag === null || drag.target === target) {
      return;
    }
    const previous = drag.target;
    drag.target = target;
    if (previous !== null) {
      this.unmark(previous, TARGETED);
      previous.dispatchEvent(new CustomEvent("spar-dragleave"));
    }
    if (target !== null) {
      this.mark(target, TARGETED);
      target.dispatchEvent(new CustomEvent("spar-dragenter"));
    }
    this.showRefusing();
  }

  /**
   * Swift's verdicts on the drag in progress: each destination with the reason it refuses the
   * drag, or `null` when it takes it again. Ignored when no drag runs, and for an element that
   * is not a destination of the drag's token.
   */
  refuse(verdicts: readonly { element: Element; reason: string | null }[]): void {
    const drag = this.drag;
    if (drag === null) {
      return;
    }
    for (const { element, reason } of verdicts) {
      if (reason === null) {
        this.unrefuse(drag, element);
        continue;
      }
      if (element.getAttribute("data-spar-drop") !== drag.token) {
        continue;
      }
      const description = drag.refused.get(element)?.description ?? element.getAttribute("aria-description");
      drag.refused.set(element, { reason, description });
      element.setAttribute("aria-description", reason);
      this.mark(element, REFUSED);
      if (element === drag.target && drag.pointer === null) {
        this.announce(refusalText(element, reason));
      }
    }
    this.showRefusing();
  }

  /** Takes a destination's refusal off, putting back the description it had. */
  private unrefuse(drag: Drag, element: Element): void {
    const refused = drag.refused.get(element);
    if (refused === undefined) {
      return;
    }
    drag.refused.delete(element);
    this.unmark(element, REFUSED);
    if (refused.description === null) {
      element.removeAttribute("aria-description");
    } else {
      element.setAttribute("aria-description", refused.description);
    }
  }

  /** Shows the cursor that says no while a pointer drag is over a refusing destination. */
  private showRefusing(): void {
    const drag = this.drag;
    const refusing = drag !== null && drag.pointer !== null && drag.target !== null && drag.refused.has(drag.target);
    this.document.documentElement?.classList.toggle(REFUSING, refusing);
  }



  /** Scrolls a scroller under the pointer while the pointer is near its edge. */
  private startScrolling(): void {
    if (this.scrollFrame !== null) {
      return;
    }
    const step = () => {
      this.scrollFrame = null;
      const pointer = this.drag?.pointer;
      if (pointer === null || pointer === undefined || !this.scrollAtEdge(pointer.x, pointer.y)) {
        return;
      }
      this.retarget();
      this.scrollFrame = this.environment.frame(step);
    };
    this.scrollFrame = this.environment.frame(step);
  }

  /** Scrolls the nearest scroller under the point whose edge it is near; returns whether one moved. */
  private scrollAtEdge(x: number, y: number): boolean {
    const view = this.document.defaultView;
    const under = this.environment.elementsAt(x, y).find((element) => !this.drag?.pointer?.preview.contains(element));
    for (let at: Element | null = under ?? null; at !== null && at !== this.document.body; at = at.parentElement) {
      if (at === this.document.documentElement || view === null) {
        break;
      }
      const style = view.getComputedStyle(at);
      const box = at.getBoundingClientRect();
      const scroller = at as HTMLElement;
      const scrollsY = /auto|scroll/.test(style.overflowY) && scroller.scrollHeight > scroller.clientHeight;
      const scrollsX = /auto|scroll/.test(style.overflowX) && scroller.scrollWidth > scroller.clientWidth;
      const dy = scrollsY ? edgeStep(y, box.top, box.bottom) : 0;
      const dx = scrollsX ? edgeStep(x, box.left, box.right) : 0;
      if (dx === 0 && dy === 0) {
        continue;
      }
      const before = [scroller.scrollLeft, scroller.scrollTop];
      scroller.scrollLeft += dx;
      scroller.scrollTop += dy;
      if (scroller.scrollLeft !== before[0] || scroller.scrollTop !== before[1]) {
        return true;
      }
    }
    return false;
  }

  // MARK: Ending

  /** Ends a drag without a drop. */
  private cancel(): void {
    if (this.drag !== null) {
      this.end("cancelled");
    }
  }

  /**
   * Ends the drag: a drop on the destination, with where it landed, or none; then
   * `spar-dragend` on the source. A destination still highlighted after a cancel or a refusal
   * is left first. Every refusal comes off.
   */
  private end(how: "dropped" | "cancelled" | "refused", at?: { x: number; y: number }): void {
    const drag = this.drag;
    if (drag === null) {
      return;
    }
    this.drag = null;
    if (this.scrollFrame !== null) {
      this.environment.cancelFrame(this.scrollFrame);
      this.scrollFrame = null;
    }
    this.classWatch?.disconnect();
    this.classWatch = null;
    if (drag.pointer !== null) {
      drag.pointer.preview.remove();
      this.document.documentElement?.classList.remove(ACTIVE);
      try {
        drag.source.releasePointerCapture?.(drag.pointer.id);
      } catch {
        // Captured nowhere, or released already.
      }
      this.swallowClickUntil = this.environment.now() + CLICK_WINDOW;
    }
    drag.source.classList.remove(DRAGGING);
    for (const element of [...drag.refused.keys()]) {
      this.unrefuse(drag, element);
    }
    this.document.documentElement?.classList.remove(REFUSING);
    const target = drag.target;
    if (target !== null) {
      target.classList.remove(TARGETED);
      if (how === "dropped" && at !== undefined) {
        target.dispatchEvent(new CustomEvent("spar-drop", { detail: { x: at.x, y: at.y } }));
      } else {
        target.dispatchEvent(new CustomEvent("spar-dragleave"));
      }
    }
    const outcome = how === "refused" ? (target !== null ? "refused" : "cancelled") : target !== null && at !== undefined ? how : "cancelled";
    drag.source.dispatchEvent(new CustomEvent("spar-dragend", { detail: outcome }));
    if (this.onEnd !== null) {
      const last = drag.pointer === null ? null : { x: drag.pointer.x, y: drag.pointer.y };
      this.onEnd((element) =>
        last === null ? element.matches(":hover") : this.environment.elementsAt(last.x, last.y).includes(element),
      );
    }
  }

  // MARK: Keyboard

  private keydown(event: KeyboardEvent): void {
    if (event.isComposing) {
      return;
    }
    const drag = this.drag;
    if (drag?.pointer !== null && drag?.pointer !== undefined) {
      if (event.key === "Escape") {
        // One Escape ends the drag and nothing else, so a dialog under it stays open.
        event.preventDefault();
        event.stopPropagation();
        this.cancel();
      }
      return;
    }
    if (drag !== null) {
      this.keyboardStep(drag, event);
      return;
    }
    const source = event.target;
    if (
      (event.key !== " " && event.key !== "Enter") ||
      typeof (source as Partial<Element> | null)?.matches !== "function" ||
      event.altKey || event.ctrlKey || event.metaKey || event.shiftKey ||
      !isElement(source) || !source.matches(SOURCE) || !this.root.contains(source) ||
      isControl(source) || this.isUnavailable(source)
    ) {
      return;
    }
    event.preventDefault();
    event.stopPropagation();
    this.pickUp(source as HTMLElement);
  }

  private pickUp(source: HTMLElement): void {
    const token = source.getAttribute("data-spar-drag");
    if (token === null) {
      return;
    }
    const places = [...this.root.querySelectorAll(DESTINATION)].filter(
      (element) => element.getAttribute("data-spar-drop") === token && this.isReachable(element),
    );
    this.drag = { source, token, target: null, pointer: null, places, refused: new Map() };
    this.mark(source, DRAGGING);
    source.dispatchEvent(new CustomEvent("spar-dragstart"));
    const count = places.length === 1 ? "1 place" : `${places.length} places`;
    this.announce(
      places.length === 0
        ? "Picked up. There is no place to drop it. Escape cancels."
        : `Picked up, ${count} to drop. Arrow keys choose a place, Enter drops, Escape cancels.`,
    );
  }

  private keyboardStep(drag: Drag, event: KeyboardEvent): void {
    const forward = ["ArrowDown", "ArrowRight"];
    const backward = ["ArrowUp", "ArrowLeft"];
    let step = 0;
    if (forward.includes(event.key) || (event.key === "Tab" && !event.shiftKey)) {
      step = 1;
    } else if (backward.includes(event.key) || (event.key === "Tab" && event.shiftKey)) {
      step = -1;
    }
    if (step !== 0) {
      event.preventDefault();
      event.stopPropagation();
      if (drag.places.length === 0) {
        return;
      }
      const index = drag.target === null ? -1 : drag.places.indexOf(drag.target);
      const next = index < 0
        ? (step > 0 ? 0 : drag.places.length - 1)
        : (index + step + drag.places.length) % drag.places.length;
      const place = drag.places[next] ?? null;
      this.target(place);
      if (place !== null) {
        scrollWithinNearest(place as unknown as ScrollBox, "nearest");
        const name = destinationName(place);
        const refused = drag.refused.get(place);
        const where = `drop place ${next + 1} of ${drag.places.length}`;
        this.announce(
          refused !== undefined
            ? `${refusalText(place, refused.reason)}, ${where}`
            : `${name ? `${name}, ` : ""}${where}`,
        );
      }
      return;
    }
    if (event.key === " ") {
      // Space picked it up; pressed again it does nothing, and doesn't scroll the page.
      event.preventDefault();
      event.stopPropagation();
      return;
    }
    if (event.key === "Enter") {
      event.preventDefault();
      event.stopPropagation();
      const target = drag.target;
      if (target === null) {
        return;
      }
      const refused = drag.refused.get(target);
      if (refused !== undefined) {
        const message = `Not dropped. ${refusalText(target, refused.reason)}.`;
        this.end("refused");
        this.keepFocus(drag.source, null);
        this.announce(message);
        return;
      }
      const box = target.getBoundingClientRect();
      const name = destinationName(target);
      this.end("dropped", { x: box.width / 2, y: box.height / 2 });
      this.keepFocus(drag.source, target);
      this.announce(name ? `Dropped on ${name}.` : "Dropped.");
      return;
    }
    if (event.key === "Escape") {
      event.preventDefault();
      event.stopPropagation();
      this.cancel();
      this.keepFocus(drag.source, null);
      this.announce("Cancelled.");
    }
  }

  /**
   * Keeps the keyboard's focus once the drag has ended, whatever Swift's answer does to the
   * page: when the frame that answers takes the focus away, the focus goes to the dragged
   * element if it is still in the page, or else to a draggable element of the same type and
   * text that the frame added, the item in its new place, preferring one in the destination,
   * or else to the destination itself. Watching ends when the focus lands, when something else
   * takes it, or after a while with no answer.
   */
  private keepFocus(source: Element, target: Element | null): void {
    this.stopKeepingFocus();
    if (typeof MutationObserver === "undefined") {
      return;
    }
    const observer = new MutationObserver((records) => this.restoreFocus(records));
    observer.observe(this.root, { childList: true, subtree: true });
    this.keeper = {
      source,
      token: source.getAttribute("data-spar-drag") ?? "",
      text: (source.textContent ?? "").trim(),
      target,
      observer,
      timer: this.environment.set(() => this.stopKeepingFocus(), KEEP_FOCUS_WINDOW),
    };
  }

  private stopKeepingFocus(): void {
    if (this.keeper === null) {
      return;
    }
    this.keeper.observer.disconnect();
    this.environment.clear(this.keeper.timer);
    this.keeper = null;
  }

  private restoreFocus(records: MutationRecord[]): void {
    const keeper = this.keeper;
    if (keeper === null) {
      return;
    }
    const active = this.document.activeElement;
    if (active !== null && active !== this.document.body && active !== this.document.documentElement) {
      // The focus is still on the element, or the user moved it on: nothing to restore.
      if (active !== keeper.source) {
        this.stopKeepingFocus();
      }
      return;
    }
    if (keeper.source.isConnected) {
      (keeper.source as HTMLElement).focus();
      this.stopKeepingFocus();
      return;
    }
    const added: Element[] = [];
    for (const record of records) {
      for (const node of record.addedNodes) {
        if (!isElement(node)) {
          continue;
        }
        if (node.matches(SOURCE)) {
          added.push(node);
        }
        added.push(...node.querySelectorAll(SOURCE));
      }
    }
    const same = added.filter(
      (element) =>
        element.isConnected &&
        element.getAttribute("data-spar-drag") === keeper.token &&
        (element.textContent ?? "").trim() === keeper.text,
    );
    const moved = same.find((element) => keeper.target?.contains(element) ?? false) ?? same[0];
    if (moved !== undefined) {
      (moved as HTMLElement).focus();
    } else if (keeper.target?.isConnected === true) {
      this.focusDestination(keeper.target as HTMLElement);
    }
    this.stopKeepingFocus();
  }

  /** Focuses a destination, giving it a `tabindex` of -1 for as long as it has the focus. */
  private focusDestination(target: HTMLElement): void {
    if (!target.hasAttribute("tabindex")) {
      target.setAttribute("tabindex", "-1");
      target.addEventListener("blur", () => target.removeAttribute("tabindex"), { once: true });
    }
    target.focus();
  }

  /** The keyboard's drag ends when its source loses the focus, as to a click elsewhere. */
  private focusout(event: FocusEvent): void {
    const drag = this.drag;
    if (drag !== null && drag.pointer === null && event.target === drag.source) {
      this.cancel();
      this.announce("Cancelled.");
    }
  }

  private announce(text: string): void {
    if (this.live === null) {
      const live = this.document.createElement("div");
      live.className = "spar-visually-hidden";
      live.setAttribute("role", "status");
      live.setAttribute("aria-live", "polite");
      (this.document.body ?? this.root).append(live);
      this.live = live;
    }
    // A change of text is what a live region reads; the same text twice is cleared first.
    this.live.textContent = "";
    this.live.textContent = text;
  }

  // MARK: Draggable elements

  private sourcesChanged(records: MutationRecord[]): void {
    for (const record of records) {
      if (record.type === "attributes" && isElement(record.target)) {
        if (record.target.hasAttribute("data-spar-drag")) {
          this.prepare(record.target);
        } else {
          this.unprepare(record.target);
        }
        continue;
      }
      for (const node of record.addedNodes) {
        if (!isElement(node)) {
          continue;
        }
        if (node.matches(SOURCE)) {
          this.prepare(node);
        }
        for (const source of node.querySelectorAll(SOURCE)) {
          this.prepare(source);
        }
      }
      for (const node of record.removedNodes) {
        if (isElement(node) && !this.root.contains(node)) {
          for (const element of this.prepared.keys()) {
            if (element === node || node.contains(element)) {
              this.prepared.delete(element);
            }
          }
        }
      }
    }
  }

  /**
   * Makes a draggable element reachable from the keyboard: focusable when it isn't already a
   * control, described as draggable, and pointing at the shared hint.
   */
  private prepare(element: Element): void {
    if (this.prepared.has(element)) {
      return;
    }
    const added: string[] = [];
    const set = (name: string, value: string) => {
      if (!element.hasAttribute(name)) {
        element.setAttribute(name, value);
        added.push(name);
      }
    };
    if (!isControl(element)) {
      set("tabindex", "0");
    }
    set("aria-roledescription", "draggable");
    set("aria-describedby", this.hintElement().id);
    this.prepared.set(element, added);
  }

  private unprepare(element: Element): void {
    for (const name of this.prepared.get(element) ?? []) {
      element.removeAttribute(name);
    }
    this.prepared.delete(element);
  }

  private hintElement(): HTMLElement {
    if (this.hint === null) {
      const hint = this.document.createElement("div");
      hint.id = this.hintId;
      hint.hidden = true;
      hint.textContent = "Press Space or Enter to pick it up, then the arrow keys to choose a place.";
      (this.document.body ?? this.root).append(hint);
      this.hint = hint;
    }
    return this.hint;
  }

  // MARK: Helpers

  private isUnavailable(element: Element): boolean {
    return element.getAttribute("aria-disabled") === "true" || element.hasAttribute("disabled") || element.closest("[inert]") !== null;
  }

  /** Whether a destination is on screen to choose: rendered, and not behind a modal dialog. */
  private isReachable(element: Element): boolean {
    return element.getClientRects().length > 0 && element.closest("[inert]") === null;
  }

  /**
   * Adds one of the page's classes, and keeps it: a frame from Swift sets the whole class
   * list, and would otherwise take it off mid-drag.
   */
  private mark(element: Element, name: string): void {
    element.classList.add(name);
    if (typeof MutationObserver === "undefined") {
      return;
    }
    this.classWatch ??= new MutationObserver(() => this.restoreClasses());
    this.classWatch.observe(element, { attributes: true, attributeFilter: ["class", "aria-description"] });
  }

  private unmark(element: Element, name: string): void {
    element.classList.remove(name);
  }

  private restoreClasses(): void {
    const drag = this.drag;
    if (drag === null) {
      return;
    }
    if (!drag.source.classList.contains(DRAGGING)) {
      drag.source.classList.add(DRAGGING);
    }
    if (drag.target !== null && !drag.target.classList.contains(TARGETED)) {
      drag.target.classList.add(TARGETED);
    }
    for (const [element, refused] of drag.refused) {
      if (!element.classList.contains(REFUSED)) {
        element.classList.add(REFUSED);
      }
      // Swift set a description of its own mid-drag: it comes back when the drag ends.
      const description = element.getAttribute("aria-description");
      if (description !== refused.reason) {
        refused.description = description;
        element.setAttribute("aria-description", refused.reason);
      }
    }
  }

  private token(name: string, unit: "ms" | "px"): number | null {
    const view = this.document.defaultView;
    if (typeof view?.getComputedStyle !== "function") {
      return null;
    }
    return parseDragToken(view.getComputedStyle(this.root).getPropertyValue(name), unit);
  }
}
