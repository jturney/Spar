/**
 * Placement: where a floating element goes relative to an anchor, kept inside the window. It is
 * plain geometry over rectangles, so menus and the other floating controls share it and it tests
 * without a layout engine. "Menus" in docs/protocol.md names how menus use it.
 */

/** A rectangle in window coordinates, as `getBoundingClientRect` reports one. */
export interface Rect {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

/** A width and a height. */
export interface Size {
  width: number;
  height: number;
}

/** A position for the top-left corner of a `position: fixed` element. */
export interface Point {
  left: number;
  top: number;
}

/** The rectangle of a point, which is how a pointer anchors a floating element. */
export function pointRect(x: number, y: number): Rect {
  return { left: x, top: y, right: x, bottom: y };
}

/**
 * Where an element of `size` goes below `anchor`, left edges aligned: clamped inside the window
 * horizontally, and above the anchor instead when there is no room below and the anchor has room
 * above. Never above the window's top.
 */
export function placeAt(anchor: Rect, size: Size, view: Size): Point {
  const left = Math.max(0, Math.min(anchor.left, view.width - size.width));
  const below = anchor.bottom;
  const top = below + size.height <= view.height || anchor.top < size.height ? below : anchor.top - size.height;
  return { left, top: Math.max(0, top) };
}

/**
 * The height an element of `height` may keep when placed by `placeAt`: all of it when it fits
 * below the anchor or above it, and otherwise the room on the side with more, less `margin`, so
 * that it fits the window and scrolls.
 */
export function fitHeight(anchor: Rect, height: number, view: Size, margin: number): number {
  const below = view.height - anchor.bottom - margin;
  const above = anchor.top - margin;
  return height <= below || height <= above ? height : Math.max(0, Math.min(height, Math.max(below, above)));
}

/** Places a floating element below an anchor rectangle, with `position: fixed`. */
export function placeFixed(element: HTMLElement, anchor: Rect, view: Size): void {
  element.style.position = "fixed";
  element.style.margin = "0";
  const { left, top } = placeAt(anchor, element.getBoundingClientRect(), view);
  element.style.left = `${left}px`;
  element.style.top = `${top}px`;
}

/** A side of an anchor, as the screen has it. */
export type Side = "top" | "bottom" | "left" | "right";

/** How `placeBeside` spaces a floating element from its anchor and the window. */
export interface BesideOptions {
  /** The gap between the anchor and the element, which an arrow crosses. */
  gap: number;
  /** The room kept between the element and the window's edges. */
  margin: number;
  /** How far an arrow stays from the element's corners along the edge it is on. */
  arrowInset: number;
}

/** Where `placeBeside` puts an element: its corner, the side it took, and where its arrow points. */
export interface BesidePlacement extends Point {
  /** The side of the anchor the element is on: the opposite of the preferred one after a flip. */
  side: Side;
  /**
   * How far from the element's start along the edge facing the anchor the arrow's center is, so
   * that the arrow points at the middle of the anchor: from the left edge for a `top` or `bottom`
   * element, from the top edge for a `left` or `right` one.
   */
  arrow: number;
}

const OPPOSITE: Record<Side, Side> = { top: "bottom", bottom: "top", left: "right", right: "left" };

/**
 * Where an element of `size` goes beside `anchor`: on the `preferred` side or, when it would
 * leave the window there and the opposite side has more room, on that one. It is then centered
 * on the anchor along the other axis, moved back inside the window, and its arrow is set to
 * point at the anchor's center.
 */
export function placeBeside(
  anchor: Rect,
  size: Size,
  view: Size,
  preferred: Side,
  options: BesideOptions,
): BesidePlacement {
  const { gap, margin, arrowInset } = options;
  const room: Record<Side, number> = {
    top: anchor.top - gap - margin,
    bottom: view.height - anchor.bottom - gap - margin,
    left: anchor.left - gap - margin,
    right: view.width - anchor.right - gap - margin,
  };
  const need = (side: Side) => (side === "top" || side === "bottom" ? size.height : size.width);
  const opposite = OPPOSITE[preferred];
  const flips = room[preferred] < need(preferred) && (room[opposite] >= need(opposite) || room[opposite] > room[preferred]);
  const side = flips ? opposite : preferred;
  const clamp = (value: number, low: number, high: number) => Math.max(low, Math.min(value, Math.max(low, high)));
  if (side === "top" || side === "bottom") {
    const center = (anchor.left + anchor.right) / 2;
    const left = clamp(center - size.width / 2, margin, view.width - size.width - margin);
    const top = side === "bottom" ? anchor.bottom + gap : anchor.top - gap - size.height;
    return { left, top: Math.max(0, top), side, arrow: clamp(center - left, arrowInset, size.width - arrowInset) };
  }
  const center = (anchor.top + anchor.bottom) / 2;
  const top = clamp(center - size.height / 2, margin, view.height - size.height - margin);
  const left = side === "right" ? anchor.right + gap : anchor.left - gap - size.width;
  return { left: Math.max(0, left), top, side, arrow: clamp(center - top, arrowInset, size.height - arrowInset) };
}
