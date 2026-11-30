/**
 * Lists: the keyboard and pointer of a selectable list, in the page, so an arrow key never
 * waits on Swift (over a server, a round trip would show as a dead keyboard). "Lists" in
 * docs/protocol.md is the contract.
 *
 * A selectable list is `div.spar-list[role="listbox"]` of rows `div.spar-list-row[role="option"]`
 * with `aria-selected`; `aria-multiselectable="true"` lets it select several. Swift owns
 * `aria-selected`; this module owns the focus and the `tabindex` of the rows.
 *
 * - One row takes the Tab stop: the one that last had the focus, else the first selected row,
 *   else the first row. Every other row has `tabindex="-1"`.
 * - Up and Down move the focus, Home and End go to the first and last row, and Page Up and Page
 *   Down move by a screenful. With one row selectable, the move selects the row it lands on;
 *   with several it only moves the focus, and Shift extends the selection.
 * - Space selects the focused row (or toggles it, with several selectable) and Command or
 *   Control with A selects every row. A letter moves to the next row whose text starts with it;
 *   letters typed together match the start of the text.
 * - A click selects its row; with several selectable, Command or Control toggles and Shift
 *   extends. The page sends a request as `spar-select` on the row (`selection.ts`).
 *
 * A right click selects nothing: a context menu acts on the row it opened on.
 *
 * A list with the class `spar-list-windowed` renders only the rows in view, between
 * `div.spar-list-body`, which says which rows (`data-spar-first`, `data-spar-end`) of how many
 * (`data-spar-count`) are there, and each row says its place with `aria-posinset`. The list
 * scrolls itself and every row is the height `--spar-list-row-height`, so the module works out the
 * rows in view from the scroll position and asks Swift for a new range with a `spar-range` event
 * (`windowing.ts`). A key that moves to a row not rendered scrolls to it and moves the focus,
 * and asks for the selection, once Swift has rendered it.
 */
import { nextRange, rangeKey, revealScrollTop, visibleRows } from "./windowing.ts";
import { clickMode, holdTextSelection, moveMode, requestSelect, spaceMode, type SelectMode } from "./selection.ts";

const LIST = ".spar-list";
const ROW = ".spar-list-row";
const BODY = ".spar-list-body";
const WINDOWED = "spar-list-windowed";

/** How long letters typed one after another count as one word. */
export const TYPE_AHEAD_MILLISECONDS = 700;

/** The time the module uses, so a test can script it. */
export interface ListClock {
  /** Calls `callback` after `milliseconds`; returns a handle for `clearTimer`. */
  setTimer(callback: () => void, milliseconds: number): number;
  clearTimer(handle: number): void;
}

function pageClock(): ListClock {
  return {
    setTimer: (callback, milliseconds) => setTimeout(callback, milliseconds) as unknown as number,
    clearTimer: (handle) => clearTimeout(handle as unknown as ReturnType<typeof setTimeout>),
  };
}

/**
 * The index of the row a key moves the focus to, or `undefined` for a key that moves nowhere.
 * The index stays in the rows; a move past either end stops there.
 *
 * @param from The index of the row with the focus.
 * @param count How many rows there are.
 * @param page How many rows a Page Up or Page Down moves.
 */
export function listTarget(key: string, from: number, count: number, page: number): number | undefined {
  if (count <= 0) {
    return undefined;
  }
  let target: number;
  switch (key) {
    case "ArrowUp":
      target = from - 1;
      break;
    case "ArrowDown":
      target = from + 1;
      break;
    case "PageUp":
      target = from - Math.max(1, page);
      break;
    case "PageDown":
      target = from + Math.max(1, page);
      break;
    case "Home":
      target = 0;
      break;
    case "End":
      target = count - 1;
      break;
    default:
      return undefined;
  }
  return Math.min(Math.max(target, 0), count - 1);
}

/**
 * The row type-ahead moves to, among the rows' texts, or `undefined` for none. A single letter
 * looks from the row after `from`, so the same letter again steps through the rows that start
 * with it; letters typed together look from `from` itself, so a longer word stays on a row it
 * still matches. Either way the search wraps around.
 */
export function typeAheadTarget(texts: readonly string[], from: number, typed: string): number | undefined {
  const prefix = typed.toLowerCase();
  const count = texts.length;
  if (prefix === "" || count === 0) {
    return undefined;
  }
  const start = typed.length === 1 ? from + 1 : from;
  for (let offset = 0; offset < count; offset++) {
    const index = (((start + offset) % count) + count) % count;
    if ((texts[index] ?? "").trim().toLowerCase().startsWith(prefix)) {
      return index;
    }
  }
  return undefined;
}

/**
 * The index of the row that takes the Tab stop: the one that last had the focus if it is still
 * there, else the first selected row, else the first.
 */
export function tabStopIndex(selected: readonly boolean[], active: number): number {
  if (active >= 0 && active < selected.length) {
    return active;
  }
  const first = selected.indexOf(true);
  return first >= 0 ? first : 0;
}

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

/** Whether an element has a class, by its `class` attribute. */
function hasClass(element: Element, name: string): boolean {
  return (element.getAttribute("class") ?? "").split(" ").includes(name);
}

/** A number attribute, or 0. */
function numberAttribute(element: Element, name: string): number {
  const value = Number(element.getAttribute(name));
  return Number.isFinite(value) ? value : 0;
}

/** Whether a list selects rows: a `listbox`, as opposed to a plain `list`. */
function isSelectable(list: Element): boolean {
  return list.getAttribute("role") === "listbox";
}

export class Lists {
  private readonly root: Element;
  private readonly clock: ListClock;
  private readonly listeners: [EventTarget, string, (event: Event) => void][] = [];
  private observer: MutationObserver | undefined;
  /** The row each list had the focus on last, which takes the Tab stop. */
  private readonly active = new WeakMap<Element, Element>();
  /** The letters typed so far, and the timer that forgets them. */
  private typed = "";
  private typedTimer: number | undefined;
  /** The lists whose rows changed since their tab stops were set. */
  private readonly changed = new Set<Element>();
  /** The range each windowed list last asked for. */
  private readonly lastReported = new WeakMap<Element, string>();
  /** The windowed lists that wait for a frame to check their range. */
  private readonly checking = new Set<Element>();
  /** The windowed lists whose size is watched. */
  private readonly watched = new WeakSet<Element>();
  private resizeObserver: ResizeObserver | undefined;
  /** A row to focus, and select, once Swift renders it. */
  private pending: { list: Element; index: number; mode: SelectMode | undefined } | undefined;

  constructor(root: Element, clock?: ListClock) {
    this.root = root;
    this.clock = clock ?? pageClock();
    this.listen(root, "keydown", (event) => this.keydown(event as KeyboardEvent));
    this.listen(root, "click", (event) => this.clicked(event as MouseEvent));
    this.listen(root, "mousedown", (event) => this.pressed(event as MouseEvent));
    this.listen(root, "focusin", (event) => this.focused(event));
    // A scroll does not bubble, but a capturing listener on the root hears every scroller.
    this.listen(root, "scroll", (event) => this.scrolled(event));
    const Observer = root.ownerDocument.defaultView?.MutationObserver;
    if (Observer !== undefined) {
      this.observer = new Observer((records) => this.mutated(records));
      this.observer.observe(root, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ["aria-selected", "data-spar-first", "data-spar-end", "data-spar-count"],
      });
    }
  }

  /** Removes every listener and stops watching, as the session closes. */
  close(): void {
    for (const [target, type, listener] of this.listeners) {
      target.removeEventListener(type, listener, true);
    }
    this.listeners.length = 0;
    this.observer?.disconnect();
    this.observer = undefined;
    this.resizeObserver?.disconnect();
    this.resizeObserver = undefined;
    this.checking.clear();
    this.pending = undefined;
    if (this.typedTimer !== undefined) {
      this.clock.clearTimer(this.typedTimer);
      this.typedTimer = undefined;
    }
  }

  private listen(target: EventTarget, type: string, listener: (event: Event) => void): void {
    target.addEventListener(type, listener, true);
    this.listeners.push([target, type, listener]);
  }

  // MARK: The rows

  /** The rows of a list, in order, leaving out those of a list inside one of its rows. */
  private rows(list: Element): HTMLElement[] {
    return [...list.querySelectorAll<HTMLElement>(ROW)].filter((row) => row.closest(LIST) === list);
  }

  /** The row and list of an event's target, when the list is selectable. */
  private rowOf(target: EventTarget | null): { row: HTMLElement; list: Element } | undefined {
    if (!isElement(target)) {
      return undefined;
    }
    const row = target.closest<HTMLElement>(ROW);
    const list = row?.closest(LIST);
    if (row === null || row === undefined || list === null || list === undefined || !isSelectable(list)) {
      return undefined;
    }
    return { row, list };
  }

  /** The index of a row among all the rows: its place in a windowed list, else its order. */
  private indexOf(row: Element, rows: readonly Element[]): number {
    const place = numberAttribute(row, "aria-posinset");
    return place > 0 ? place - 1 : rows.indexOf(row as HTMLElement);
  }

  /** How many rows the list holds, rendered or not. */
  private total(list: Element, rows: readonly Element[]): number {
    const body = list.querySelector(BODY);
    return body === null ? rows.length : numberAttribute(body, "data-spar-count");
  }

  /** The rendered row at an index among all the rows, if it is rendered. */
  private rowAt(rows: readonly HTMLElement[], index: number): HTMLElement | undefined {
    const first = rows[0];
    if (first === undefined || !first.hasAttribute("aria-posinset")) {
      return rows[index];
    }
    return rows.find((row) => numberAttribute(row, "aria-posinset") - 1 === index);
  }

  private isMultiple(list: Element): boolean {
    return list.getAttribute("aria-multiselectable") === "true";
  }

  // MARK: Tab stops

  private mutated(records: readonly MutationRecord[]): void {
    for (const record of records) {
      const target = record.target;
      if (isElement(target)) {
        const list = target.closest(LIST);
        if (list !== null) {
          this.changed.add(list);
        }
      }
      for (const node of record.addedNodes) {
        if (isElement(node)) {
          this.scan(node);
        }
      }
    }
    for (const list of this.changed) {
      this.updateTabStops(list);
      if (hasClass(list, WINDOWED)) {
        this.watch(list);
        this.scheduleCheck(list);
      }
    }
    this.changed.clear();
    this.focusPending();
  }

  /** Marks the lists in or around a subtree as needing their tab stops set. */
  private scan(node: Element): void {
    const around = node.closest(LIST);
    if (around !== null) {
      this.changed.add(around);
    }
    for (const list of node.querySelectorAll(LIST)) {
      this.changed.add(list);
    }
  }

  /** Gives one row of a selectable list the Tab stop and every other row none. */
  private updateTabStops(list: Element): void {
    if (!isSelectable(list)) {
      return;
    }
    const rows = this.rows(list);
    if (rows.length === 0) {
      return;
    }
    const active = this.active.get(list);
    const stop = tabStopIndex(
      rows.map((row) => row.getAttribute("aria-selected") === "true"),
      active === undefined ? -1 : rows.indexOf(active as HTMLElement),
    );
    rows.forEach((row, index) => {
      const tabIndex = index === stop ? "0" : "-1";
      if (row.getAttribute("tabindex") !== tabIndex) {
        row.setAttribute("tabindex", tabIndex);
      }
    });
  }

  private focused(event: Event): void {
    const found = this.rowOf(event.target);
    if (found === undefined) {
      return;
    }
    this.active.set(found.list, found.row);
    this.updateTabStops(found.list);
  }

  // MARK: Pointer

  private pressed(event: MouseEvent): void {
    const found = this.rowOf(event.target);
    if (found !== undefined && this.isMultiple(found.list)) {
      holdTextSelection(event, found.row);
    }
  }

  private clicked(event: MouseEvent): void {
    const found = this.rowOf(event.target);
    if (found !== undefined) {
      requestSelect(found.row, clickMode(event, this.isMultiple(found.list)));
    }
  }

  // MARK: Keyboard

  private keydown(event: KeyboardEvent): void {
    if (event.defaultPrevented || event.altKey) {
      return;
    }
    const found = this.rowOf(event.target);
    // Only the row itself: a key typed in something inside it belongs to that.
    if (found === undefined || found.row !== event.target) {
      return;
    }
    const { row, list } = found;
    const multiple = this.isMultiple(list);
    const control = event.ctrlKey || event.metaKey;
    if (control && event.key.toLowerCase() === "a") {
      if (multiple) {
        event.preventDefault();
        requestSelect(row, "all");
      }
      return;
    }
    if (event.key === " " && this.typed === "") {
      event.preventDefault();
      requestSelect(row, spaceMode(multiple));
      return;
    }
    const rows = this.rows(list);
    if (event.key.length === 1 && !control) {
      event.preventDefault();
      this.typeAhead(rows, rows.indexOf(row), event.key, multiple);
      return;
    }
    const from = this.indexOf(row, rows);
    const target = listTarget(event.key, from, this.total(list, rows), this.page(list, rows));
    if (target === undefined) {
      return;
    }
    event.preventDefault();
    this.moveTo(list, rows, from, target, event.shiftKey, multiple);
  }

  /** How many rows a screenful holds, less one so the row at the edge stays in view. */
  private page(list: Element, rows: readonly HTMLElement[]): number {
    const rowHeight = rows[0]?.getBoundingClientRect().height ?? 0;
    const view = this.scroller(list)?.clientHeight ?? 0;
    return rowHeight > 0 ? Math.floor(view / rowHeight) - 1 : 1;
  }

  /** The nearest ancestor that scrolls, the list included. */
  private scroller(list: Element): Element | undefined {
    const view = list.ownerDocument.defaultView;
    for (let at: Element | null = list; at !== null; at = at.parentElement) {
      const overflow = view?.getComputedStyle(at).overflowY;
      if ((overflow === "auto" || overflow === "scroll") && at.scrollHeight > at.clientHeight) {
        return at;
      }
    }
    return list.ownerDocument.documentElement;
  }

  /**
   * Moves the focus to the row at an index, and asks for the selection a move makes. A row that
   * is not rendered is scrolled to, and reached once Swift has rendered it.
   */
  private moveTo(
    list: Element,
    rows: readonly HTMLElement[],
    from: number,
    target: number,
    shift: boolean,
    multiple: boolean,
  ): void {
    const mode = target === from ? undefined : moveMode(shift, multiple);
    const row = this.rowAt(rows, target);
    if (row !== undefined) {
      row.focus();
      this.select(row, mode);
      return;
    }
    if (!hasClass(list, WINDOWED)) {
      return;
    }
    const height = this.rowHeight(list);
    list.scrollTop = revealScrollTop(target * height, height, list.scrollTop, list.clientHeight);
    this.pending = { list, index: target, mode };
    this.checkRange(list);
  }

  /** Focuses, and selects, the row a move scrolled to, once it is rendered. */
  private focusPending(): void {
    if (this.pending === undefined) {
      return;
    }
    const { list, index, mode } = this.pending;
    const row = this.rowAt(this.rows(list), index);
    if (row !== undefined) {
      this.pending = undefined;
      row.focus({ preventScroll: true });
      this.select(row, mode);
    }
  }

  private select(row: Element, mode: SelectMode | undefined): void {
    if (mode !== undefined) {
      requestSelect(row, mode);
    }
  }

  private typeAhead(rows: readonly HTMLElement[], from: number, letter: string, multiple: boolean): void {
    this.typed += letter;
    if (this.typedTimer !== undefined) {
      this.clock.clearTimer(this.typedTimer);
    }
    this.typedTimer = this.clock.setTimer(() => {
      this.typed = "";
      this.typedTimer = undefined;
    }, TYPE_AHEAD_MILLISECONDS);
    const target = typeAheadTarget(
      rows.map((row) => row.textContent ?? ""),
      from,
      this.typed,
    );
    if (target !== undefined) {
      const row = rows[target];
      if (row !== undefined) {
        row.focus();
        this.select(row, target === from ? undefined : moveMode(false, multiple));
      }
    }
  }

  // MARK: Windowing

  /** The height of every row of a windowed list, from its token. */
  private rowHeight(list: Element): number {
    const view = list.ownerDocument.defaultView;
    const value = parseFloat(view?.getComputedStyle(list).getPropertyValue("--spar-list-row-height") ?? "");
    return value > 0 ? value : 32;
  }

  private scrolled(event: Event): void {
    const target = event.target;
    if (isElement(target) && hasClass(target, WINDOWED)) {
      this.scheduleCheck(target);
    }
  }

  /** Watches a windowed list's size, which changes the rows in view. */
  private watch(list: Element): void {
    if (this.watched.has(list)) {
      return;
    }
    this.watched.add(list);
    const Observer = list.ownerDocument.defaultView?.ResizeObserver;
    if (Observer !== undefined) {
      this.resizeObserver ??= new Observer((entries) => {
        for (const entry of entries) {
          this.scheduleCheck(entry.target);
        }
      });
      this.resizeObserver.observe(list);
    }
  }

  private scheduleCheck(list: Element): void {
    if (this.checking.has(list)) {
      return;
    }
    this.checking.add(list);
    const view = list.ownerDocument.defaultView;
    const run = () => {
      this.checking.delete(list);
      this.checkRange(list);
    };
    if (view === null || view === undefined) {
      queueMicrotask(run);
    } else {
      view.requestAnimationFrame(run);
    }
  }

  /** Asks Swift for a new range when the rows in view near the edge of the rows rendered. */
  private checkRange(list: Element): void {
    const body = list.querySelector(BODY);
    if (body === null || !list.isConnected) {
      return;
    }
    const wanted = nextRange(
      visibleRows(list.scrollTop, list.clientHeight, this.rowHeight(list)),
      {
        first: numberAttribute(body, "data-spar-first"),
        end: numberAttribute(body, "data-spar-end"),
        count: numberAttribute(body, "data-spar-count"),
      },
      this.lastReported.get(list) ?? "",
    );
    if (wanted === undefined) {
      return;
    }
    const detail = rangeKey(wanted);
    this.lastReported.set(list, detail);
    list.dispatchEvent(new CustomEvent("spar-range", { detail }));
  }
}
