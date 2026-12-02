/** The events a view's `onHover` listens to. They don't bubble, so each view hears its own. */
export const HOVER_EVENTS: ReadonlySet<string> = new Set(["pointerenter", "pointerleave"]);

/**
 * Whether a `pointerenter` or `pointerleave` goes to Swift now.
 *
 * A finger fires both as it presses and lifts, which would call `onHover(true)` on every tap, so
 * only a mouse or pen is heard. While a drag runs the pointer is captured, so the events would
 * report the source alone; none are sent until the drag ends, when `HoverReports` tells Swift
 * what they changed.
 */
export function hoverIsHeard(event: Event, dragging: boolean): boolean {
  return !dragging && (event as PointerEvent).pointerType !== "touch";
}

type HoverKind = "pointerenter" | "pointerleave";

/**
 * What Swift has been told of each listening element, so a hover event held back during a drag
 * is not lost: when the drag ends, an element whose state differs from what Swift last heard
 * is reported then.
 */
export class HoverReports {
  private readonly senders = new WeakMap<Element, Partial<Record<HoverKind, () => void>>>();
  /** Whether Swift thinks the pointer is over each element; absent means not. */
  private readonly told = new WeakMap<Element, boolean>();
  /** The elements that heard a hover event while a drag ran. */
  private readonly held = new Set<Element>();

  /** Starts reporting `kind` on `element` with `send`, replacing an earlier one. */
  listen(element: Element, kind: string, send: () => void): void {
    const senders = this.senders.get(element) ?? {};
    senders[kind as HoverKind] = send;
    this.senders.set(element, senders);
  }

  /** Stops reporting `kind` on `element`. */
  unlisten(element: Element, kind: string): void {
    const senders = this.senders.get(element);
    if (senders !== undefined) {
      delete senders[kind as HoverKind];
    }
  }

  /**
   * An event of `kind` on `element` that is due now. Returns whether Swift should hear it: not
   * when it says what Swift already knows, as the browser's own enter or leave after a drag
   * that `reconcile` has reported.
   */
  report(element: Element, kind: string): boolean {
    const over = kind === "pointerenter";
    if (over === (this.told.get(element) ?? false)) {
      return false;
    }
    this.told.set(element, over);
    return true;
  }

  /** An event on `element` that a drag kept from Swift. */
  hold(element: Element): void {
    this.held.add(element);
  }

  /**
   * The drag ended: tells Swift what the held events changed. An element no longer in the page
   * is left alone, since the runtime has already told the view that is gone.
   */
  reconcile(isOver: (element: Element) => boolean): void {
    const held = [...this.held];
    this.held.clear();
    for (const element of held) {
      if (!element.isConnected) {
        continue;
      }
      const over = isOver(element);
      if (over === (this.told.get(element) ?? false)) {
        continue;
      }
      const send = this.senders.get(element)?.[over ? "pointerenter" : "pointerleave"];
      if (send !== undefined) {
        this.told.set(element, over);
        send();
      }
    }
  }
}
