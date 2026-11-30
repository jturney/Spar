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
  getComputedStyle(element: never): { overflowX: string; overflowY: string };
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
 * `alignment` along the block axis and nearest along the inline axis. The page and the scrollers
 * further out stay where they are. Does nothing when no ancestor scrolls.
 */
export function scrollWithinNearest(element: ScrollBox, alignment: ScrollAlignment): void {
  const scroller = nearestScroller(element);
  if (scroller === null) {
    return;
  }
  const box = element.getBoundingClientRect();
  const frame = scroller.getBoundingClientRect();
  const top = frame.top + scroller.clientTop;
  const left = frame.left + scroller.clientLeft;
  scroller.scrollTop += scrollDelta(box.top, box.bottom, top, top + scroller.clientHeight, alignment);
  scroller.scrollLeft += scrollDelta(box.left, box.right, left, left + scroller.clientWidth, "nearest");
}
