/**
 * Scroll views at the page's end. Every scroll view has padding of the focus ring's extent and an
 * equal negative margin, so a ring at its edge isn't clipped (docs/layout.md, "ScrollView"). The
 * negative margin puts the box past its place in the layout, which is harmless inside a container
 * but, where the place reaches the root's block or inline end, makes the page larger than the
 * window and lets it scroll. Only the end sides count: what lies past the top or the start of the
 * page never scrolls it.
 *
 * The renderer measures each scroll view and names the ends of the root its place reaches in
 * `data-spar-page-end` (`block`, `inline`, or both), and the stylesheet takes the ring room away
 * on those sides. Swift never sets the attribute, so this owns it. Nothing in the layout moves:
 * padding and margin go together, so the place stays the same, and so does the measurement.
 *
 * It decides in a mutation observer's callback (a microtask, before the frame is rendered), and
 * again as the window is resized and as fonts load.
 */

/** The edges of a box, in the page's coordinates. */
export interface Edges {
  top: number;
  right: number;
  bottom: number;
  left: number;
}

/** How far short of the root's end a place may stop and still reach it: layout units are 1/64 px. */
const TOLERANCE = 1 / 32;

const ATTRIBUTE = "data-spar-page-end";
const SCROLL = ".spar-scroll";

/**
 * The ends of the root a scroll view's place reaches: `block` for the bottom, `inline` for the
 * right, or the left where the text runs right to left. A place past the end reaches it too.
 */
export function pageEnds(place: Edges, root: Edges, rightToLeft: boolean): string[] {
  const ends: string[] = [];
  if (place.bottom >= root.bottom - TOLERANCE) {
    ends.push("block");
  }
  if (rightToLeft ? place.left <= root.left + TOLERANCE : place.right >= root.right - TOLERANCE) {
    ends.push("inline");
  }
  return ends;
}

/** A computed margin as pixels. */
function pixels(value: string): number {
  const parsed = Number.parseFloat(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

export class ScrollEdges {
  private readonly root: Element;
  private readonly mutations: MutationObserver | null;
  private readonly listener = (): void => this.settle();
  private closed = false;

  constructor(root: Element) {
    this.root = root;
    const view = root.ownerDocument.defaultView;
    this.mutations = view?.MutationObserver === undefined ? null : new view.MutationObserver(() => this.settle());
    this.mutations?.observe(root, {
      subtree: true,
      childList: true,
      characterData: true,
      attributes: true,
      attributeFilter: ["class", "style", "hidden", "dir"],
    });
    view?.addEventListener?.("resize", this.listener);
    root.ownerDocument.fonts?.addEventListener?.("loadingdone", this.listener);
  }

  /** Stops watching, as the session closes. */
  close(): void {
    this.closed = true;
    this.mutations?.disconnect();
    this.root.ownerDocument.defaultView?.removeEventListener?.("resize", this.listener);
    this.root.ownerDocument.fonts?.removeEventListener?.("loadingdone", this.listener);
  }

  /** Measures every scroll view in the root and marks the ends of the root each reaches. */
  private settle(): void {
    if (this.closed) {
      return;
    }
    const view = this.root.ownerDocument.defaultView;
    const scrolls = Array.from(this.root.querySelectorAll<HTMLElement>(SCROLL));
    if (view === null || scrolls.length === 0 || this.root.getClientRects().length === 0) {
      return;
    }
    const root = this.root.getBoundingClientRect();
    for (const scroll of scrolls) {
      // A scroll view in the top layer (a sheet, a popover) never makes the page larger; one that
      // isn't rendered keeps what it had, since there is nothing to measure.
      if (scroll.closest("dialog, [popover]") !== null || scroll.getClientRects().length === 0) {
        continue;
      }
      const box = scroll.getBoundingClientRect();
      const style = view.getComputedStyle(scroll);
      // The place in the layout is the box less its margin: the same with ring room or without.
      const place = {
        top: box.top - pixels(style.marginTop),
        right: box.right + pixels(style.marginRight),
        bottom: box.bottom + pixels(style.marginBottom),
        left: box.left - pixels(style.marginLeft),
      };
      const ends = pageEnds(place, root, style.direction === "rtl").join(" ");
      if (ends === "") {
        scroll.removeAttribute(ATTRIBUTE);
      } else if (scroll.getAttribute(ATTRIBUTE) !== ends) {
        scroll.setAttribute(ATTRIBUTE, ends);
      }
    }
  }
}
