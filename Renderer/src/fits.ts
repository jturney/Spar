/**
 * `ViewThatFits`: the renderer shows the first of a container's children that fits the space it
 * is offered. "View that fits" in docs/layout.md and docs/protocol.md is the contract.
 *
 * - A container is an element with `data-spar-fits`, whose value names the axes it measures:
 *   `horizontal`, `vertical`, or both separated by a space. Its children are the candidates.
 * - A candidate fits when its ideal size (its max-content size) on each measured axis is at most
 *   the space offered on that axis. An axis with no bound always fits. The first that fits is
 *   shown; if none does, the last.
 * - The others get the `hidden` attribute. Swift never sets it, so this owns it.
 *
 * It decides in the page, never in Swift, and never between a change and the next paint: the
 * choice is made in a mutation observer's callback (a microtask, before the frame is rendered)
 * or a resize observer's (after layout, before paint), and measuring takes the candidates out
 * of the flow only for the duration of the synchronous measurement.
 */

/** A size, or `null` on an axis with no bound. */
export interface Extent {
  width: number | null;
  height: number | null;
}

/** The axes a container measures. */
export interface FitAxes {
  horizontal: boolean;
  vertical: boolean;
}

/** How much larger than the space a size may be and still fit: layout units are 1/64 px. */
const TOLERANCE = 1 / 32;

/**
 * Which candidate to show: the index of the first whose ideal size fits on every measured axis,
 * or the last when none does, or -1 with no candidates. An axis offered `null` always fits.
 */
export function chooseFit(ideals: readonly { width: number; height: number }[], offered: Extent, axes: FitAxes): number {
  if (ideals.length === 0) {
    return -1;
  }
  const index = ideals.findIndex((ideal) => {
    const wide = !axes.horizontal || offered.width === null || ideal.width <= offered.width + TOLERANCE;
    const tall = !axes.vertical || offered.height === null || ideal.height <= offered.height + TOLERANCE;
    return wide && tall;
  });
  return index >= 0 ? index : ideals.length - 1;
}

/** Reads `data-spar-fits`: the axes it names, both when it names none. */
export function parseFitAxes(value: string | null): FitAxes {
  const names = (value ?? "").split(/\s+/);
  const horizontal = names.includes("horizontal");
  const vertical = names.includes("vertical");
  return horizontal || vertical ? { horizontal, vertical } : { horizontal: true, vertical: true };
}

const CONTAINER = "[data-spar-fits]";

/** The styles a candidate has while it is measured. */
const MEASURING: readonly (readonly [string, string])[] = [
  ["position", "absolute"],
  ["visibility", "hidden"],
  ["pointer-events", "none"],
  ["inset-inline-start", "0"],
  ["inset-block-start", "0"],
  ["width", "max-content"],
  ["max-width", "none"],
];

/** Of those, the styles a candidate keeps if it has them itself: a frame's own width, say. */
const KEPT = new Set(["width", "max-width"]);

/** The class of the element that watches a container's size; see `ViewsThatFit.probe`. */
const PROBE = "spar-fits-probe";

function isElement(node: Node): node is HTMLElement {
  return node.nodeType === 1;
}

/** The containers the elements of a record are in, innermost first, the element's own included. */
function containersAround(node: Node): HTMLElement[] {
  const result: HTMLElement[] = [];
  let element: Element | null = isElement(node) ? node : node.parentElement;
  while (element !== null) {
    const container: HTMLElement | null = element.closest<HTMLElement>(CONTAINER);
    if (container === null) {
      break;
    }
    result.push(container);
    element = container.parentElement;
  }
  return result;
}

export class ViewsThatFit {
  private readonly root: Element;
  private readonly mutations: MutationObserver | null;
  private readonly resizes: ResizeObserver | null;
  private readonly watched = new Set<HTMLElement>();
  /**
   * The element each container is watched through. A container is not observed itself: deciding
   * can change its height, which a resize observer's callback may not do to what it observes
   * without a "loop completed with undelivered notifications" error. A probe is an empty, hidden
   * child as wide as the container, and as tall only where the height is offered, so the choice
   * never changes its size.
   */
  private readonly probes = new Map<Element, HTMLElement>();
  private readonly fontListener = (): void => this.evaluateAll();
  private closed = false;

  constructor(root: Element) {
    this.root = root;
    const view = root.ownerDocument.defaultView;
    this.mutations =
      view?.MutationObserver === undefined ? null : new view.MutationObserver((records) => this.mutated(records));
    this.mutations?.observe(root, {
      subtree: true,
      childList: true,
      characterData: true,
      attributes: true,
      attributeFilter: ["data-spar-fits", "class", "style"],
    });
    this.resizes = view?.ResizeObserver === undefined ? null : new view.ResizeObserver((entries) => this.resized(entries));
    root.ownerDocument.fonts?.addEventListener?.("loadingdone", this.fontListener);
  }

  /** Stops watching, as the session closes. Candidates keep the state they were left in. */
  close(): void {
    this.closed = true;
    this.mutations?.disconnect();
    this.resizes?.disconnect();
    this.root.ownerDocument.fonts?.removeEventListener?.("loadingdone", this.fontListener);
    for (const container of this.watched) {
      for (const child of Array.from(container.children)) {
        child.removeAttribute("hidden");
      }
      this.probes.get(container)?.remove();
    }
    this.watched.clear();
    this.probes.clear();
  }

  private mutated(records: readonly MutationRecord[]): void {
    this.settle(this.collect(records));
  }

  /** The containers the records touch, and each one in a subtree they add. */
  private collect(records: readonly MutationRecord[]): Set<HTMLElement> {
    const dirty = new Set<HTMLElement>();
    for (const record of records) {
      for (const container of containersAround(record.target)) {
        dirty.add(container);
      }
      for (const added of Array.from(record.addedNodes)) {
        if (!isElement(added)) {
          continue;
        }
        for (const inner of Array.from(added.querySelectorAll<HTMLElement>(CONTAINER))) {
          dirty.add(inner);
        }
        for (const container of containersAround(added)) {
          dirty.add(container);
        }
      }
    }
    return dirty;
  }

  private resized(entries: readonly ResizeObserverEntry[]): void {
    const dirty = new Set<HTMLElement>();
    for (const entry of entries) {
      const container = entry.target.parentElement;
      if (container !== null && this.watched.has(container)) {
        dirty.add(container);
      }
    }
    this.settle(dirty);
  }

  private evaluateAll(): void {
    if (!this.closed) {
      this.settle(new Set(this.watched));
    }
  }

  /** Decides each dirty container, innermost first, then discards what deciding itself changed. */
  private settle(dirty: Set<HTMLElement>): void {
    if (this.closed) {
      return;
    }
    // A record still pending is a real change, not one of ours: read it before measuring.
    for (const container of this.collect(this.mutations?.takeRecords() ?? [])) {
      dirty.add(container);
    }
    for (const container of this.watched) {
      if (!container.isConnected) {
        this.watched.delete(container);
        const probe = this.probes.get(container);
        if (probe !== undefined) {
          this.resizes?.unobserve(probe);
          this.probes.delete(container);
        }
      }
    }
    const ordered = [...dirty].filter((container) => container.isConnected);
    // A container inside another is decided first: it decides what its outer container measures.
    ordered.sort((a, b) => (a.contains(b) ? 1 : b.contains(a) ? -1 : 0));
    for (const container of ordered) {
      if (!this.watched.has(container)) {
        this.watched.add(container);
        const probe = container.ownerDocument.createElement("div");
        probe.className = PROBE;
        probe.setAttribute("aria-hidden", "true");
        container.append(probe);
        this.probes.set(container, probe);
        this.resizes?.observe(probe);
      }
      this.decide(container);
    }
    this.mutations?.takeRecords();
  }

  private decide(container: HTMLElement): void {
    // Not rendered (on a hidden screen, say): keep the choice made, since there's nothing to measure.
    if (container.getClientRects().length === 0) {
      return;
    }
    const axes = parseFitAxes(container.getAttribute("data-spar-fits"));
    const candidates = Array.from(container.children).filter((child): child is HTMLElement => isElement(child) && !child.classList.contains(PROBE));
    if (candidates.length === 0) {
      return;
    }
    // The space offered is the container's own size with nothing in it: it takes the space it is
    // offered on a measured axis. Where it has none, because nothing around it gives it any (a
    // vertical scroll view's height, an unbounded parent), it is empty and has no size: unbounded.
    for (const candidate of candidates) {
      candidate.hidden = true;
    }
    const box = container.getBoundingClientRect();
    const offered: Extent = {
      width: axes.horizontal && box.width > TOLERANCE ? box.width : null,
      height: axes.vertical && box.height > TOLERANCE ? box.height : null,
    };
    // The probe is as tall as the container only where its height is offered.
    this.probes.get(container)?.classList.toggle(`${PROBE}-tall`, offered.height !== null);
    const ideals = candidates.map((candidate) => this.ideal(candidate));
    const chosen = chooseFit(ideals, offered, axes);
    candidates.forEach((candidate, index) => {
      candidate.hidden = index !== chosen;
    });
  }

  /** A candidate's max-content size, measured out of the flow and unseen. */
  private ideal(candidate: HTMLElement): { width: number; height: number } {
    const view = candidate.ownerDocument.defaultView;
    const style = candidate.style;
    const hadStyle = candidate.hasAttribute("style");
    candidate.hidden = false;
    // A context menu's or popover's anchor has no box of its own; its content is measured as a column.
    const contents = view?.getComputedStyle(candidate).display === "contents";
    const properties = [...MEASURING, ...(contents ? ([["display", "flex"], ["flex-direction", "column"]] as const) : [])];
    const saved = properties.map(([name]) => [name, style.getPropertyValue(name), style.getPropertyPriority(name)] as const);
    for (const [name, value] of properties) {
      if (!KEPT.has(name) || style.getPropertyValue(name) === "") {
        style.setProperty(name, value);
      }
    }
    const rect = candidate.getBoundingClientRect();
    for (const [name, value, priority] of saved) {
      if (value === "") {
        style.removeProperty(name);
      } else {
        style.setProperty(name, value, priority);
      }
    }
    if (!hadStyle && candidate.getAttribute("style") === "") {
      candidate.removeAttribute("style");
    }
    candidate.hidden = true;
    return { width: rect.width, height: rect.height };
  }
}
