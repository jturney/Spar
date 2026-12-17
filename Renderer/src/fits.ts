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
 *
 * Measuring never makes the page shorter or narrower, even for that moment: a scroll view
 * around it would clamp its offset to the shorter page and keep it. The container holds its
 * height while its candidates are out of the flow, and the candidate that holds the focus stays
 * visible, so it keeps it.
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
    const view = container.ownerDocument.defaultView;
    // Not rendered (on a hidden screen, say): keep the choice made, since there's nothing to measure.
    if (view === null || container.getClientRects().length === 0) {
      return;
    }
    const axes = parseFitAxes(container.getAttribute("data-spar-fits"));
    const candidates = Array.from(container.children).filter((child): child is HTMLElement => isElement(child) && !child.classList.contains(PROBE));
    if (candidates.length === 0) {
      return;
    }
    // The candidate that holds the focus is never hidden while it is measured, so it keeps it.
    const active = container.ownerDocument.activeElement;
    const focused = active === null ? undefined : candidates.find((candidate) => candidate.contains(active));
    const computed = view.getComputedStyle(container);
    const size = { width: Number.parseFloat(computed.width), height: Number.parseFloat(computed.height) };
    const chain = axes.vertical ? ancestorHeights(container) : [];
    // While it measures, the container holds its height, so no scroll view around it has its
    // offset clamped by a page that is briefly shorter.
    let releaseHeight = setStyles(container, [["min-height", `${size.height}px`]]);
    // The space offered across is the container's width with no candidate in the flow: with one,
    // a candidate wider than its share of a row would hold the container at its own width and
    // keep fitting. Its width is free for this read only.
    const width = axes.horizontal ? emptyWidth(container, view, candidates, focused) : null;
    // Then it holds its width too, so nothing around it moves while the rest is measured.
    const releaseWidth = setStyles(container, [["min-width", `${size.width}px`]]);
    try {
      let height: number | null = null;
      if (axes.vertical) {
        releaseHeight();
        height = this.offeredHeight(container, view, size, chain, focused);
        releaseHeight = setStyles(container, [["min-height", `${size.height}px`]]);
      }
      // The probe is as tall as the container only where its height is offered.
      this.probes.get(container)?.classList.toggle(`${PROBE}-tall`, height !== null);
      const ideals = candidates.map((candidate) => this.ideal(candidate, view, candidate === focused));
      const chosen = chooseFit(ideals, { width, height }, axes);
      candidates.forEach((candidate, index) => {
        if (candidate.hidden !== (index !== chosen)) {
          candidate.hidden = index !== chosen;
        }
      });
    } finally {
      releaseHeight();
      releaseWidth();
    }
    // A browser that let the focus go while the candidate was measured gets it back, as long as
    // the candidate is still the one shown.
    if (focused !== undefined && !focused.hidden && active !== null && active.isConnected && container.ownerDocument.activeElement !== active) {
      (active as HTMLElement).focus?.({ preventScroll: true });
    }
  }

  /**
   * The height a vertically measured container is offered: its height with nothing in it, or
   * `null` where nothing gives it room. The container's own height is free here; `chain` is the
   * height of each element around it, read before anything changed.
   */
  private offeredHeight(container: HTMLElement, view: Window, size: { width: number; height: number }, chain: readonly (readonly [HTMLElement, number])[], focused: HTMLElement | undefined): number | null {
    // Grow the container by a pixel and see how far out that goes. Where a vertical scroll view's
    // content, or the page, grows with it, nothing gives it room: the content of a scroll view is
    // as tall as what it holds. The first element around it that keeps its height gives it room.
    // Growing never shortens the page, so no scroll offset is clamped.
    const releaseGrowth = setStyles(container, [["min-height", `${size.height + 1}px`]]);
    let bound: HTMLElement | null = null;
    for (const [element, before] of chain) {
      if (element.getBoundingClientRect().height <= before + TOLERANCE) {
        bound = element;
        break;
      }
      if (element.classList.contains("spar-scroll-content") && element.parentElement?.classList.contains("spar-scroll-y") === true) {
        break;
      }
    }
    releaseGrowth();
    if (bound === null) {
      return null;
    }
    // It has room: the space offered is its height with nothing in it, with its width held. The
    // bound keeps its height, so nothing outside it moves. The candidates are out of the flow but
    // not hidden, so what they overflow stays as far as it reached.
    const restores = Array.from(container.children)
      .filter((child): child is HTMLElement => isElement(child) && !child.classList.contains(PROBE) && !child.hidden)
      .map((candidate) => measuring(candidate, view, candidate === focused));
    const height = container.getBoundingClientRect().height;
    for (const restore of restores) {
      restore();
    }
    return height > TOLERANCE ? height : null;
  }

  /** A candidate's max-content size, measured out of the flow, and unseen unless it holds the focus. */
  private ideal(candidate: HTMLElement, view: Window, focused: boolean): { width: number; height: number } {
    const wasHidden = candidate.hidden;
    if (wasHidden) {
      candidate.hidden = false;
    }
    const restore = measuring(candidate, view, focused);
    const rect = candidate.getBoundingClientRect();
    restore();
    if (wasHidden) {
      candidate.hidden = true;
    }
    return { width: rect.width, height: rect.height };
  }
}

/**
 * Sets inline styles for a measurement and returns what puts the element's own back. A property
 * in `kept` that the element sets itself keeps its value.
 */
function setStyles(element: HTMLElement, properties: readonly (readonly [string, string])[], kept: ReadonlySet<string> = new Set()): () => void {
  const style = element.style;
  const hadStyle = element.hasAttribute("style");
  const saved = properties.map(([name]) => [name, style.getPropertyValue(name), style.getPropertyPriority(name)] as const);
  for (const [name, value] of properties) {
    if (!kept.has(name) || style.getPropertyValue(name) === "") {
      style.setProperty(name, value);
    }
  }
  return () => {
    for (const [name, value, priority] of saved) {
      if (value === "") {
        style.removeProperty(name);
      } else {
        style.setProperty(name, value, priority);
      }
    }
    if (!hadStyle && element.getAttribute("style") === "") {
      element.removeAttribute("style");
    }
  };
}

/**
 * Takes a shown candidate out of the flow at its max-content size, and returns what puts it
 * back. One that holds the focus stays visible, since a hidden element loses it.
 */
function measuring(candidate: HTMLElement, view: Window, focused: boolean): () => void {
  // A context menu's or popover's anchor has no box of its own; its content is measured as a column.
  const contents = view.getComputedStyle(candidate).display === "contents";
  const properties = [
    ...MEASURING.filter(([name]) => !focused || name !== "visibility"),
    ...(contents ? ([["display", "flex"], ["flex-direction", "column"]] as const) : []),
  ];
  return setStyles(candidate, properties, KEPT);
}

/** Each element around `element` that has a box, with its height, innermost first. */
function ancestorHeights(element: HTMLElement): (readonly [HTMLElement, number])[] {
  const result: (readonly [HTMLElement, number])[] = [];
  for (let ancestor = element.parentElement; ancestor !== null; ancestor = ancestor.parentElement) {
    if (ancestor.getClientRects().length > 0) {
      result.push([ancestor, ancestor.getBoundingClientRect().height]);
    }
  }
  return result;
}

/** A container's width with its shown candidates out of the flow, or `null` if it has none. */
function emptyWidth(container: HTMLElement, view: Window, candidates: readonly HTMLElement[], focused: HTMLElement | undefined): number | null {
  const restores = candidates.filter((candidate) => !candidate.hidden).map((candidate) => measuring(candidate, view, candidate === focused));
  const width = container.getBoundingClientRect().width;
  for (const restore of restores) {
    restore();
  }
  return width > TOLERANCE ? width : null;
}
