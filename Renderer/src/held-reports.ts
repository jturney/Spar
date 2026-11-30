/**
 * Held reports: the `input` reports a control keeps back instead of sending at once, as a slider
 * does until the next frame and a debounced search field does until its quiet time. "Sliders"
 * and "Search fields" in docs/protocol.md are the contract; the rules here are shared by both:
 *
 * - A report is held as a function that builds the message when it is sent, so it carries the
 *   element's value and `seq` of that moment, and `seq` still counts only what was sent.
 * - A held report is sent before anything else the renderer sends, so Swift never hears of an
 *   event before the text or position it follows.
 * - While an element has a report held, Swift's `setInputValue` for it is dropped: the answer
 *   carries the `seq` of the last report and would overwrite what Swift has not yet heard of.
 */
export class HeldReports {
  /** The elements with a report held, and what sends it. */
  private readonly pending = new Map<Element, () => void>();
  /** When each element's last report went out, on the clock of the module that asked. */
  private readonly lastReport = new WeakMap<Element, number>();

  /** Holds a report for an element, replacing one it had. */
  hold(element: Element, send: () => void): void {
    this.pending.set(element, send);
  }

  /** Whether a report is held for the element, so Swift's answers to it are dropped. */
  holds(element: Element): boolean {
    return this.pending.has(element);
  }

  /** The elements with a report held, in the order they were first held. */
  elements(): Element[] {
    return [...this.pending.keys()];
  }

  /** When the element's last report went out, or minus infinity if none has. */
  lastSent(element: Element): number {
    return this.lastReport.get(element) ?? Number.NEGATIVE_INFINITY;
  }

  /** Sends the element's held report now, noting the time. A report for a departed element is dropped. */
  flush(element: Element, now: number): void {
    const send = this.pending.get(element);
    if (send === undefined) {
      return;
    }
    this.pending.delete(element);
    this.lastReport.set(element, now);
    if (isLive(element)) {
      send();
    }
  }

  /** Sends every held report. */
  flushAll(now: number): void {
    for (const element of this.elements()) {
      this.flush(element, now);
    }
  }

  /** Forgets the element's held report without sending it. */
  drop(element: Element): void {
    this.pending.delete(element);
  }
}

/** Whether an element is still in the page. A fake element has no way to say, so it is. */
export function isLive(element: Element): boolean {
  return element.isConnected !== false;
}
