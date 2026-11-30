import { HeldReports } from "./held-reports.ts";

/**
 * Search fields: an `input` of `type="search"` with the class `spar-search-input`, inside a
 * `div.spar-search`. "Search fields" in docs/protocol.md is the contract.
 *
 * - Clear: a click on the field's clear button, and Escape in a field that has text, set the
 *   value to empty, dispatch an ordinary `input` event and focus the field, so Swift hears an
 *   edit like any other. Escape in an empty field does nothing and goes on.
 * - Submit: Enter sends any held report, then dispatches `spar-submit` on the field, whose
 *   `detail` is its text, so Swift never hears a submit before the text it submits.
 * - Debounce: `data-spar-debounce="<ms>"` holds the field's `input` report until that much
 *   quiet time, or until anything else is about to be sent: Enter, losing focus, the page being
 *   hidden, or any other message. What is held, and the rule that `setInputValue` is dropped
 *   meanwhile, is `held-reports.ts`, shared with sliders.
 *
 * The clear button is shown and hidden by the stylesheet alone.
 */

/** The time the module uses, so a test can script it. */
export interface SearchClock {
  /** Milliseconds, on any scale that only moves forward. */
  now(): number;
  /** Calls `callback` after `milliseconds`; returns a handle for `clearTimer`. */
  setTimer(callback: () => void, milliseconds: number): number;
  clearTimer(handle: number): void;
}

function pageClock(): SearchClock {
  return {
    now: () => (typeof performance === "object" ? performance.now() : Date.now()),
    setTimer: (callback, milliseconds) => setTimeout(callback, milliseconds) as unknown as number,
    clearTimer: (handle) => clearTimeout(handle as unknown as ReturnType<typeof setTimeout>),
  };
}

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

/** Whether an element has a class, by its `class` attribute. */
function hasClass(element: Element, name: string): boolean {
  return (element.getAttribute("class") ?? "").split(" ").includes(name);
}

/** The element or its nearest ancestor with a class. */
function withClass(start: unknown, name: string): Element | null {
  for (let at = start as Node | null; at !== null && at !== undefined; at = at.parentNode) {
    if (isElement(at) && hasClass(at, name)) {
      return at;
    }
  }
  return null;
}

export class SearchFields {
  private readonly root: Element;
  private readonly document: Document;
  private readonly clock: SearchClock;
  private readonly held: HeldReports;
  /** The timer that sends each element's held report. */
  private readonly timers = new Map<Element, number>();
  private readonly listeners: [EventTarget, string, (event: Event) => void][] = [];

  constructor(root: Element, held: HeldReports, clock?: SearchClock) {
    this.root = root;
    this.document = root.ownerDocument;
    this.held = held;
    this.clock = clock ?? pageClock();
    this.listen(root, "keydown", (event) => this.keydown(event as KeyboardEvent));
    this.listen(root, "click", (event) => this.clicked(event));
    this.listen(root, "blur", (event) => this.blurred(event));
    this.listen(this.document, "visibilitychange", () => this.hidden());
  }

  /** Removes every listener and drops held reports, as the session closes. */
  close(): void {
    for (const [target, type, listener] of this.listeners) {
      target.removeEventListener(type, listener, true);
    }
    this.listeners.length = 0;
    for (const [element, timer] of this.timers) {
      this.clock.clearTimer(timer);
      this.held.drop(element);
    }
    this.timers.clear();
  }

  private listen(target: EventTarget, type: string, listener: (event: Event) => void): void {
    target.addEventListener(type, listener, true);
    this.listeners.push([target, type, listener]);
  }

  /** Whether an element is a search field's input, which this module looks after. */
  isSearch(element: unknown): element is HTMLInputElement {
    return (
      isElement(element) &&
      element.localName === "input" &&
      element.getAttribute("type") === "search" &&
      hasClass(element, "spar-search-input")
    );
  }

  /** The quiet time a field's reports wait for, in milliseconds; zero sends them at once. */
  debounce(element: Element): number {
    const text = element.getAttribute("data-spar-debounce");
    const value = text === null || text === "" ? Number.NaN : Number(text);
    return Number.isFinite(value) && value > 0 ? value : 0;
  }

  /**
   * Notes an `input` event on a search field: `send`, which reports the field's text as it is
   * when called, is held until the field has been quiet for its debounce time.
   */
  report(element: Element, send: () => void): void {
    this.held.hold(element, send);
    const earlier = this.timers.get(element);
    if (earlier !== undefined) {
      this.clock.clearTimer(earlier);
    }
    this.timers.set(
      element,
      this.clock.setTimer(() => {
        this.timers.delete(element);
        this.held.flush(element, this.clock.now());
      }, this.debounce(element)),
    );
  }

  /** Sends the element's held report now. */
  private flush(element: Element): void {
    const timer = this.timers.get(element);
    if (timer !== undefined) {
      this.clock.clearTimer(timer);
      this.timers.delete(element);
    }
    this.held.flush(element, this.clock.now());
  }

  /** Sends every held report of a search field now. */
  flushAll(): void {
    for (const element of [...this.timers.keys()]) {
      this.flush(element);
    }
  }

  private target(event: Event): HTMLInputElement | null {
    const target = event.target;
    return this.isSearch(target) && this.root.contains(target) ? target : null;
  }

  private keydown(event: KeyboardEvent): void {
    const element = this.target(event);
    if (element === null || event.isComposing || event.defaultPrevented) {
      return;
    }
    if (event.key === "Enter") {
      this.flush(element);
      element.dispatchEvent(new CustomEvent("spar-submit", { detail: element.value }));
      event.preventDefault();
    } else if (event.key === "Escape" && element.value !== "") {
      event.preventDefault();
      event.stopPropagation();
      this.clear(element);
    }
  }

  private clicked(event: Event): void {
    const button = withClass(event.target, "spar-search-clear");
    if (button === null || !this.root.contains(button)) {
      return;
    }
    const field = [...(button.parentNode?.childNodes ?? [])].find((node) => this.isSearch(node));
    if (field !== undefined) {
      this.clear(field as HTMLInputElement);
    }
  }

  /** Empties a field as the user's select-all and Delete would, and keeps the focus in it. */
  private clear(element: HTMLInputElement): void {
    element.value = "";
    element.dispatchEvent(new Event("input", { bubbles: true }));
    element.focus();
  }

  private blurred(event: Event): void {
    const element = this.target(event);
    if (element !== null) {
      this.flush(element);
    }
  }

  private hidden(): void {
    if (this.document.visibilityState === "hidden") {
      this.flushAll();
    }
  }
}
