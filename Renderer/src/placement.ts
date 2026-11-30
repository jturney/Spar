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
