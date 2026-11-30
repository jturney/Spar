/**
 * Sliders: the page owns a range input's thumb, and this module decides what Swift hears of it.
 * "Sliders" in docs/protocol.md is the contract.
 *
 * - Input reports are coalesced: the latest value is held and one report goes out per animation
 *   frame, and no more often than every 16 ms for an element, so a fast display cannot flood
 *   the connection. The report itself is the ordinary `input` message of the element's own
 *   listener, built when it is sent, so it carries the value and `seq` of that moment.
 * - A held value is flushed at once before a `change`, before an editing end, when the element
 *   loses focus and when the page is hidden.
 * - While a value is held, Swift's `setInputValue` for the element is dropped: the answer would
 *   carry the `seq` of the last report and overwrite the user's newer position.
 * - `spar-editing` custom events, with the detail `begin` or `end`, mark where a drag or a
 *   key press starts and stops, and are balanced: one end for each begin, after the flush.
 * - The element's `--spar-slider-fill` is kept in step with its value, so the filled part of
 *   the track never lags behind the thumb, however slowly Swift answers.
 */

/** The time and frames the module uses, so a test can script them. */
export interface SliderClock {
  /** Milliseconds, on any scale that only moves forward. */
  now(): number;
  /** Calls `callback` before the next frame is drawn; returns a handle for `cancelFrame`. */
  requestFrame(callback: () => void): number;
  cancelFrame(handle: number): void;
}

/** The shortest time between two reports for one element, in milliseconds. */
export const MIN_REPORT_INTERVAL = 16;

/** How long a report waits for a frame that never comes, in milliseconds. */
const FRAME_BACKSTOP = 100;

/** The keys that move a slider's thumb. */
const MOVING_KEYS = new Set(["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown", "Home", "End", "PageUp", "PageDown"]);

/** What began an editing session, which decides what ends it. */
type Source = "pointer" | "key" | "other";

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

/** The clock of a page: its window's frames, or timers where the window has none. */
function pageClock(document: Document): SliderClock {
  const view = document.defaultView;
  const now = () => (typeof performance === "object" ? performance.now() : Date.now());
  if (view !== null && typeof view.requestAnimationFrame === "function") {
    // A page that isn't being drawn, such as a web view in a window nobody can see, gets no
    // frames, so a timer stands behind each one: a report is never held for longer than that.
    const waiting = new Map<number, { frame: number; timer: ReturnType<typeof setTimeout> }>();
    let next = 1;
    return {
      now,
      requestFrame: (callback) => {
        const handle = next++;
        const run = () => {
          const entry = waiting.get(handle);
          if (entry === undefined) {
            return;
          }
          waiting.delete(handle);
          view.cancelAnimationFrame(entry.frame);
          clearTimeout(entry.timer);
          callback();
        };
        waiting.set(handle, {
          frame: view.requestAnimationFrame(run),
          timer: setTimeout(run, FRAME_BACKSTOP),
        });
        return handle;
      },
      cancelFrame: (handle) => {
        const entry = waiting.get(handle);
        if (entry !== undefined) {
          waiting.delete(handle);
          view.cancelAnimationFrame(entry.frame);
          clearTimeout(entry.timer);
        }
      },
    };
  }
  return {
    now,
    requestFrame: (callback) => setTimeout(callback, MIN_REPORT_INTERVAL) as unknown as number,
    cancelFrame: (handle) => clearTimeout(handle as unknown as ReturnType<typeof setTimeout>),
  };
}

export class Sliders {
  private readonly root: Element;
  private readonly document: Document;
  private readonly clock: SliderClock;
  /** The range inputs with a report held, and what sends it. */
  private readonly pending = new Map<Element, () => void>();
  /** When each element's last report went out. */
  private readonly lastReport = new WeakMap<Element, number>();
  /** The editing sessions that are open, and what began each. */
  private readonly sessions = new Map<Element, Source>();
  private frame: number | undefined;
  private readonly listeners: [EventTarget, string, (event: Event) => void][] = [];

  constructor(root: Element, clock?: SliderClock) {
    this.root = root;
    this.document = root.ownerDocument;
    this.clock = clock ?? pageClock(this.document);
    this.listen(root, "pointerdown", (event) => this.pointerdown(event as PointerEvent));
    this.listen(root, "keydown", (event) => this.keydown(event as KeyboardEvent));
    this.listen(root, "keyup", (event) => this.keyup(event));
    this.listen(root, "change", (event) => this.changed(event));
    this.listen(root, "blur", (event) => this.blurred(event));
    this.listen(root, "lostpointercapture", (event) => this.lostCapture(event));
    // A drag can end anywhere on the page.
    this.listen(this.document, "pointerup", () => this.endPointerSessions());
    this.listen(this.document, "pointercancel", () => this.endPointerSessions());
    this.listen(this.document, "visibilitychange", () => this.hidden());
  }

  /** Removes every listener and drops held reports, as the session closes. */
  close(): void {
    for (const [target, type, listener] of this.listeners) {
      target.removeEventListener(type, listener, true);
    }
    this.listeners.length = 0;
    if (this.frame !== undefined) {
      this.clock.cancelFrame(this.frame);
      this.frame = undefined;
    }
    this.pending.clear();
    this.sessions.clear();
  }

  private listen(target: EventTarget, type: string, listener: (event: Event) => void): void {
    target.addEventListener(type, listener, true);
    this.listeners.push([target, type, listener]);
  }

  /** Whether an element is a range input, which this module looks after. */
  isRange(element: unknown): element is HTMLInputElement {
    return isElement(element) && element.localName === "input" && element.getAttribute("type") === "range";
  }

  /** Whether a report is held for the element, so Swift's answers to it are dropped. */
  holds(element: Element): boolean {
    return this.pending.has(element);
  }

  /**
   * Notes an `input` event on a range input: the fill follows at once, and `send`, which
   * reports the element's value as it is when called, is held for the next frame.
   */
  report(element: Element, send: () => void): void {
    this.sync(element);
    if (!this.sessions.has(element)) {
      // A change with no pointer or key before it, such as an assistive technology's.
      this.begin(element, "other");
    }
    this.pending.set(element, send);
    this.schedule();
  }

  /** Brings the element's fill in step with its value, bounds and step. */
  sync(element: Element): void {
    if (!this.isRange(element)) {
      return;
    }
    const number = (text: string | null, fallback: number) => {
      const value = text === null || text === "" ? Number.NaN : Number(text);
      return Number.isFinite(value) ? value : fallback;
    };
    const minimum = number(element.getAttribute("min"), 0);
    const maximum = number(element.getAttribute("max"), 100);
    const value = number(element.value, minimum);
    const fraction = maximum > minimum ? Math.min(1, Math.max(0, (value - minimum) / (maximum - minimum))) : 0;
    element.style.setProperty("--spar-slider-fill", String(Math.round(fraction * 100_000) / 1000));
  }

  // MARK: Reports

  private schedule(): void {
    if (this.frame === undefined && this.pending.size > 0) {
      this.frame = this.clock.requestFrame(() => this.frameArrived());
    }
  }

  private frameArrived(): void {
    this.frame = undefined;
    const now = this.clock.now();
    for (const [element, send] of [...this.pending]) {
      if (!this.isLive(element)) {
        this.pending.delete(element);
      } else if (now - (this.lastReport.get(element) ?? Number.NEGATIVE_INFINITY) >= MIN_REPORT_INTERVAL) {
        this.pending.delete(element);
        this.lastReport.set(element, now);
        send();
      }
    }
    this.schedule();
  }

  /** Sends the held report for an element now. */
  private flush(element: Element): void {
    const send = this.pending.get(element);
    if (send === undefined) {
      return;
    }
    this.pending.delete(element);
    this.lastReport.set(element, this.clock.now());
    if (this.isLive(element)) {
      send();
    }
  }

  private flushAll(): void {
    for (const element of [...this.pending.keys()]) {
      this.flush(element);
    }
  }

  /** Whether an element is still in the page. A fake element has no way to say, so it is. */
  private isLive(element: Element): boolean {
    return element.isConnected !== false;
  }

  private hidden(): void {
    if (this.document.visibilityState === "hidden") {
      // Frames stop while the page is hidden, so nothing would send what is held.
      this.flushAll();
    }
  }

  // MARK: Editing

  private begin(element: Element, source: Source): void {
    this.sessions.set(element, source);
    this.announce(element, "begin");
  }

  /** Ends the element's editing session, after the held report goes out. */
  private end(element: Element): void {
    if (!this.sessions.has(element)) {
      return;
    }
    this.flush(element);
    this.sessions.delete(element);
    this.announce(element, "end");
  }

  private announce(element: Element, detail: "begin" | "end"): void {
    element.dispatchEvent(new CustomEvent("spar-editing", { detail }));
  }

  private target(event: Event): HTMLInputElement | null {
    const target = event.target;
    return this.isRange(target) && this.root.contains(target) ? target : null;
  }

  private pointerdown(event: PointerEvent): void {
    const element = this.target(event);
    if (element !== null && (event.button ?? 0) === 0 && !this.sessions.has(element)) {
      this.begin(element, "pointer");
    }
  }

  private keydown(event: KeyboardEvent): void {
    const element = this.target(event);
    if (
      element !== null &&
      MOVING_KEYS.has(event.key) &&
      !event.altKey &&
      !event.ctrlKey &&
      !event.metaKey &&
      !this.sessions.has(element)
    ) {
      this.begin(element, "key");
    }
  }

  private keyup(event: Event): void {
    const element = this.target(event);
    if (element !== null && this.sessions.get(element) === "key") {
      this.end(element);
    }
  }

  private changed(event: Event): void {
    const element = this.target(event);
    if (element === null) {
      return;
    }
    this.flush(element);
    // A key press ends with its key, so holding one down stays one session.
    if (this.sessions.get(element) !== "key") {
      this.end(element);
    }
  }

  private blurred(event: Event): void {
    const element = this.target(event);
    if (element !== null) {
      this.end(element);
    }
  }

  private lostCapture(event: Event): void {
    const element = this.target(event);
    if (element !== null && this.sessions.get(element) === "pointer") {
      this.end(element);
    }
  }

  private endPointerSessions(): void {
    for (const [element, source] of [...this.sessions]) {
      if (source === "pointer") {
        this.end(element);
      }
    }
  }
}
