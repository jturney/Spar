/**
 * Scroll position: the page watches the targets of a scroll view and tells Swift which one is at
 * the scroll view's anchor, with no round trip per scroll event. "Scroll position" in
 * docs/protocol.md is the contract.
 *
 * - A scroll view is a `div.spar-scroll` with `data-spar-scroll-position`, the anchor as two
 *   fractions, across then down. Its targets are the elements below it, outside any scroll view of
 *   their own, with `data-spar-scroll-target`, whose value is the key to report one by.
 * - The anchor line crosses the scroll view at the anchor, along the axis it scrolls (down, unless
 *   it scrolls across only), inside its `scroll-padding`, so a target scrolled to the start of the
 *   view is at the line.
 * - The target at the anchor is the one whose frame contains the line, the innermost when frames
 *   nest; failing that the last target before the line; failing that none, reported as an empty
 *   key.
 * - After Swift scrolls the view to a target it asked for, the next check reports whatever is
 *   at the anchor even if it is the target last reported, so Swift's value converges on the page's.
 * - It is reported as `spar-scrollposition`, whose detail is the key, on the scroll view, once
 *   after the scroll view is first seen and then only when it changes, at most once per animation
 *   frame.
 *
 * It is a scroll listener and not an intersection observer: the rule needs the last target before
 * the line when none is under it, and an observer reports a target only while it intersects.
 * The listener only schedules a check, one animation frame later, which reads the targets' boxes
 * in one pass with nothing written between, so a burst of scroll events costs one pass.
 * Mutations of the targets and resizes of the scroll view schedule the same check.
 */
import { scrollPort, type ScrollBox, type ScrollWindow } from "./scroll.ts";

const SCROLLER = ".spar-scroll[data-spar-scroll-position]";
const TARGET = "[data-spar-scroll-target]";
const POSITION = "data-spar-scroll-position";
const KEY = "data-spar-scroll-target";

/** The part of a view that a check needs, as a test can supply it. */
interface PositionWindow extends ScrollWindow {
  requestAnimationFrame(callback: () => void): number;
  cancelAnimationFrame?(handle: number): void;
  MutationObserver?: typeof MutationObserver;
  ResizeObserver?: typeof ResizeObserver;
}

/** A target's extent along the scroll axis, in the page's coordinates, with the key it reports by. */
export interface TargetExtent {
  readonly key: string;
  readonly start: number;
  readonly end: number;
}

/** How far past a boundary a line still counts as inside, for rounding in layout and scrolling. */
const TOLERANCE = 0.5;

/**
 * Where the anchor line is: `fraction` of the way from `start` to `end`, kept inside the view by a
 * pixel so that a line at the far edge is still on what ends there.
 */
export function anchorLine(start: number, end: number, fraction: number): number {
  const clamped = Number.isFinite(fraction) ? Math.min(Math.max(fraction, 0), 1) : 0;
  const line = start + clamped * (end - start);
  return end - start > 1 ? Math.min(line, end - 1) : line;
}

/**
 * The key of the target at the anchor line, or `""` for none. `targets` are in document order.
 * A target is at the line when `start <= line < end`, with half a pixel of give for rounding; the
 * last of those in document order is chosen, which is the innermost of nested ones. With none at
 * the line, it is the last target that ends at or before the line, or none when nothing is
 * before it.
 */
export function targetAtAnchor(targets: readonly TargetExtent[], line: number): string {
  const probe = line + TOLERANCE;
  let before = "";
  let at = "";
  for (const target of targets) {
    if (target.start <= probe && probe < target.end) {
      at = target.key;
    } else if (target.end <= probe) {
      before = target.key;
    }
  }
  return at !== "" ? at : before;
}

/** The anchor as `[across, down]`: two fractions, `[0, 0]` for anything unreadable. */
export function parseAnchor(value: string | null): [number, number] {
  const parts = (value ?? "").trim().split(/\s+/).map(Number.parseFloat);
  const read = (part: number | undefined) =>
    part !== undefined && Number.isFinite(part) ? Math.min(Math.max(part, 0), 1) : 0;
  return [read(parts[0]), read(parts[1])];
}

function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

export class ScrollPositions {
  private readonly root: Element;
  private readonly listener: (event: Event) => void;
  private mutations: MutationObserver | undefined;
  private resizes: ResizeObserver | undefined;
  /** The key each scroll view last reported. */
  private readonly reported = new WeakMap<Element, string>();
  /** The scroll views whose size is watched. */
  private readonly watched = new WeakSet<Element>();
  /** The scroll views that wait for a frame to be checked. */
  private readonly pending = new Set<Element>();
  private closed = false;

  constructor(root: Element) {
    this.root = root;
    // A scroll does not bubble, but a capturing listener on the root hears every scroller.
    this.listener = (event) => {
      const target = event.target;
      if (isElement(target) && target.matches(SCROLLER)) {
        this.schedule(target);
      }
    };
    root.addEventListener("scroll", this.listener, true);
    const view = this.view(root);
    if (view?.MutationObserver !== undefined) {
      this.mutations = new view.MutationObserver((records) => this.mutated(records));
      this.mutations.observe(root, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: [POSITION, KEY, "class"],
      });
    }
    this.scan(root);
  }

  /** Stops watching, as the session closes. */
  close(): void {
    this.closed = true;
    this.root.removeEventListener("scroll", this.listener, true);
    this.mutations?.disconnect();
    this.mutations = undefined;
    this.resizes?.disconnect();
    this.resizes = undefined;
    this.pending.clear();
  }

  private view(element: Element): PositionWindow | null {
    return (element.ownerDocument.defaultView as unknown as PositionWindow | null) ?? null;
  }

  /** Finds the scroll views at or below `element`, and checks each. */
  private scan(element: Element): void {
    if (element.matches?.(SCROLLER)) {
      this.watch(element);
    }
    for (const scroller of Array.from(element.querySelectorAll?.(SCROLLER) ?? [])) {
      this.watch(scroller);
    }
  }

  /** Begins to watch a scroll view's size, and checks it, which reports it the first time. */
  private watch(scroller: Element): void {
    if (!this.watched.has(scroller)) {
      this.watched.add(scroller);
      const view = this.view(scroller);
      if (view?.ResizeObserver !== undefined) {
        this.resizes ??= new view.ResizeObserver((entries) => {
          for (const entry of entries) {
            const owner = entry.target.closest(SCROLLER);
            if (owner !== null) {
              this.schedule(owner);
            }
          }
        });
        this.resizes.observe(scroller);
        // The content is what grows when targets reflow, without the scroll view changing.
        const content = scroller.firstElementChild;
        if (content !== null) {
          this.resizes.observe(content);
        }
      }
    }
    this.schedule(scroller);
  }

  private mutated(records: readonly MutationRecord[]): void {
    if (this.closed) {
      return;
    }
    for (const record of records) {
      const target = record.target;
      if (!isElement(target)) {
        // Text inside a target changes nothing about where targets are, but may reflow them.
        const owner = target.parentElement?.closest(SCROLLER);
        if (owner) {
          this.schedule(owner);
        }
        continue;
      }
      if (record.type === "attributes" && record.attributeName === "class" && !target.matches(`${SCROLLER}, ${TARGET}`)) {
        continue;
      }
      for (const added of Array.from(record.addedNodes)) {
        if (isElement(added)) {
          this.scan(added);
        }
      }
      const owner = target.closest(SCROLLER);
      if (owner !== null) {
        this.schedule(owner);
      }
    }
  }

  /**
   * Swift scrolled a scroll view to a place it asked for: forgets what was last reported, so the
   * next check reports the target at the anchor whatever it is. A target that cannot reach the
   * anchor leaves the page where the last report said, and Swift's binding holds the target it
   * asked for until told otherwise. Does nothing for a scroll view with no position.
   */
  requested(scroller: Element): void {
    if (typeof scroller.matches === "function" && scroller.matches(SCROLLER)) {
      this.reported.delete(scroller);
      this.schedule(scroller);
    }
  }

  /** Checks a scroll view in the next animation frame, once however many times it is asked. */
  schedule(scroller: Element): void {
    if (this.closed || this.pending.has(scroller)) {
      return;
    }
    this.pending.add(scroller);
    const view = this.view(scroller);
    const run = () => {
      this.pending.delete(scroller);
      if (!this.closed) {
        this.check(scroller);
      }
    };
    if (view === null) {
      queueMicrotask(run);
    } else {
      view.requestAnimationFrame(run);
    }
  }

  /** Reports the target at the scroll view's anchor when it is not the one last reported. */
  check(scroller: Element): void {
    if (!scroller.isConnected || !scroller.matches(SCROLLER)) {
      return;
    }
    const key = this.targetAt(scroller);
    if (this.reported.get(scroller) === key) {
      return;
    }
    this.reported.set(scroller, key);
    const Custom = (scroller.ownerDocument.defaultView as unknown as { CustomEvent?: typeof CustomEvent } | null)?.CustomEvent ?? CustomEvent;
    scroller.dispatchEvent(new Custom("spar-scrollposition", { detail: key }));
  }

  /** The key of the target at the anchor now, or `""`. */
  targetAt(scroller: Element): string {
    const [across, down] = parseAnchor(scroller.getAttribute(POSITION));
    const classes = (scroller.getAttribute("class") ?? "").split(/\s+/);
    const alongInline = classes.includes("spar-scroll-x") && !classes.includes("spar-scroll-y");
    const port = scrollPort(scroller as unknown as ScrollBox, this.view(scroller));
    const line = alongInline
      ? anchorLine(port.left, port.right, across)
      : anchorLine(port.top, port.bottom, down);
    const extents: TargetExtent[] = [];
    for (const target of Array.from(scroller.querySelectorAll(TARGET))) {
      // A view inside a scroll view of its own is a target of that one.
      if (target.parentElement?.closest(".spar-scroll") !== scroller) {
        continue;
      }
      if (target.getClientRects().length === 0) {
        continue;
      }
      const box = target.getBoundingClientRect();
      extents.push({
        key: target.getAttribute(KEY) ?? "",
        start: alongInline ? box.left : box.top,
        end: alongInline ? box.right : box.bottom,
      });
    }
    return targetAtAnchor(extents, line);
  }
}
