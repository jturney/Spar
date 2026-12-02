/** The events a view's `onHover` listens to. They don't bubble, so each view hears its own. */
export const HOVER_EVENTS: ReadonlySet<string> = new Set(["pointerenter", "pointerleave"]);

/**
 * Whether a `pointerenter` or `pointerleave` goes to Swift.
 *
 * A finger fires both as it presses and lifts, which would call `onHover(true)` on every tap, so
 * only a mouse or pen is heard. While a drag runs the pointer is captured, so the events would
 * report the source alone; none are sent until the drag ends.
 */
export function hoverIsHeard(event: Event, dragging: boolean): boolean {
  return !dragging && (event as PointerEvent).pointerType !== "touch";
}
