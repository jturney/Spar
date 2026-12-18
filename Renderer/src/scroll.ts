/** Where `scrollIntoView` puts the element in the scroller's view. */
export type ScrollAlignment = "start" | "center" | "end" | "nearest";

/** The values `call scrollIntoView` takes as its one optional argument. */
export const SCROLL_ALIGNMENTS: ReadonlySet<string> = new Set(["start", "center", "end", "nearest"]);

/** The part of an element that scrolling needs, so tests can stand in for real elements. */
export interface ScrollBox {
  readonly parentNode: ScrollBox | null;
  readonly ownerDocument?: {
    readonly defaultView?: ScrollWindow | null;
    readonly documentElement?: unknown;
    readonly body?: unknown;
  } | null;
  getBoundingClientRect(): { top: number; bottom: number; left: number; right: number };
  /** Optional: a scroller of a `scrollPosition` is told by its attribute and axis classes. */
  getAttribute?(name: string): string | null;
  scrollTop: number;
  scrollLeft: number;
  readonly clientTop: number;
  readonly clientLeft: number;
  readonly clientHeight: number;
  readonly clientWidth: number;
  readonly scrollHeight: number;
  readonly scrollWidth: number;
}

export interface ScrollWindow {
  getComputedStyle(element: never): {
    overflowX: string;
    overflowY: string;
    scrollPaddingTop?: string;
    scrollPaddingBottom?: string;
    scrollPaddingLeft?: string;
    scrollPaddingRight?: string;
  };
}

/** A computed scroll padding as pixels; `auto` and anything unreadable is none. */
function pixels(value: string | undefined): number {
  const parsed = Number.parseFloat(value ?? "");
  return Number.isFinite(parsed) ? parsed : 0;
}

const SCROLLING = new Set(["auto", "scroll"]);

/**
 * The nearest ancestor that scrolls: one whose overflow is `auto` or `scroll` along an axis it
 * has more content on. The page itself never counts, so nothing outside a scroll view moves.
 */
export function nearestScroller(element: ScrollBox): ScrollBox | null {
  const view = element.ownerDocument?.defaultView;
  if (!view || typeof view.getComputedStyle !== "function") {
    return null;
  }
  for (let at = element.parentNode; at !== null; at = at.parentNode) {
    if (typeof at.getBoundingClientRect !== "function") {
      continue;
    }
    // The page's own scrolling is never moved.
    if (at === element.ownerDocument?.documentElement || at === element.ownerDocument?.body) {
      break;
    }
    const style = view.getComputedStyle(at as never);
    const vertical = SCROLLING.has(style.overflowY) && at.scrollHeight > at.clientHeight;
    const horizontal = SCROLLING.has(style.overflowX) && at.scrollWidth > at.clientWidth;
    if (vertical || horizontal) {
      return at;
    }
  }
  return null;
}

/**
 * How far the scroller must move for the span `[start, end]` to take the place `alignment` names
 * in the view `[viewStart, viewEnd]`, all in the same coordinates.
 */
export function scrollDelta(
  start: number, end: number, viewStart: number, viewEnd: number, alignment: ScrollAlignment,
): number {
  switch (alignment) {
    case "start":
      return start - viewStart;
    case "end":
      return end - viewEnd;
    case "center":
      return (start + end) / 2 - (viewStart + viewEnd) / 2;
    case "nearest": {
      if (start >= viewStart && end <= viewEnd) {
        return 0;
      }
      if (end - start > viewEnd - viewStart) {
        // Larger than the view: show its start unless that edge is already inside it.
        return start >= viewStart && start < viewEnd ? 0 : start - viewStart;
      }
      return start < viewStart ? start - viewStart : end - viewEnd;
    }
  }
}

/**
 * Scrolls the nearest scrolling ancestor of `element`, and only that one, so the element is at
 * `alignment` along the block axis and nearest along the inline axis. The place an alignment
 * names is inside the scroller's `scroll-padding`, as it is for the browser's own scrolling, so
 * a row scrolled to the start sits where the first row sits unscrolled. The page and the
 * scrollers further out stay where they are. Does nothing, and returns `null`, when no ancestor
 * scrolls; otherwise returns the scroller it moved.
 */
export function scrollWithinNearest(element: ScrollBox, alignment: ScrollAlignment): ScrollBox | null {
  const scroller = nearestScroller(element);
  if (scroller === null) {
    return null;
  }
  const box = element.getBoundingClientRect();
  const port = scrollPort(scroller, element.ownerDocument?.defaultView);
  if (scrollsAlongInline(scroller)) {
    // A horizontal scroll view with a position is placed along its one axis.
    scroller.scrollLeft += scrollDelta(box.left, box.right, port.left, port.right, alignment);
    return scroller;
  }
  scroller.scrollTop += scrollDelta(box.top, box.bottom, port.top, port.bottom, alignment);
  scroller.scrollLeft += scrollDelta(box.left, box.right, port.left, port.right, "nearest");
  return scroller;
}

/** Whether a scroller has a `scrollPosition` and scrolls horizontally only. */
function scrollsAlongInline(scroller: ScrollBox): boolean {
  if (typeof scroller.getAttribute !== "function" || scroller.getAttribute("data-spar-scroll-position") === null) {
    return false;
  }
  const classes = (scroller.getAttribute("class") ?? "").split(/\s+/);
  return classes.includes("spar-scroll-x") && !classes.includes("spar-scroll-y");
}

/**
 * The place a scroller shows its content, in the page's coordinates: its padding box less its
 * `scroll-padding`, which is where an alignment puts what it scrolls to.
 */
export function scrollPort(
  scroller: ScrollBox, view: ScrollWindow | null | undefined,
): { top: number; bottom: number; left: number; right: number } {
  const style = view?.getComputedStyle(scroller as never);
  const frame = scroller.getBoundingClientRect();
  return {
    top: frame.top + scroller.clientTop + pixels(style?.scrollPaddingTop),
    bottom: frame.top + scroller.clientTop + scroller.clientHeight - pixels(style?.scrollPaddingBottom),
    left: frame.left + scroller.clientLeft + pixels(style?.scrollPaddingLeft),
    right: frame.left + scroller.clientLeft + scroller.clientWidth - pixels(style?.scrollPaddingRight),
  };
}
