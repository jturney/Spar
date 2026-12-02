/**
 * The layout overlay, a development aid Swift turns on with the root's `data-spar-overlay`.
 *
 * It outlines every Spar element, and for the one under the pointer shows its size, the size its
 * parent offers (the parent's content box, the most it could take), the axes it fills, which
 * the runtime marks with `spar-fill-h` and `spar-fill-v`, and whether it compresses, which the
 * runtime marks with `spar-compress-h`: a row whose children don't fit takes width from those. It never takes the pointer and is
 * hidden from assistive technology, so the page works as usual underneath. Dialogs in the top
 * layer draw above it.
 */

/** The SwiftUI-side name for each element class, for the label. */
const NAMES: Record<string, string> = {
  "spar-root": "root",
  "spar-vstack": "VStack",
  "spar-hstack": "HStack",
  "spar-text": "Text",
  "spar-button": "Button",
  "spar-toggle": "Toggle",
  "spar-textfield": "TextField",
  "spar-texteditor": "TextEditor",
  "spar-spacer": "Spacer",
  "spar-divider": "Divider",
  "spar-padding": "padding",
  "spar-frame": "frame",
  "spar-split": "NavigationSplitView",
  "spar-split-sidebar": "sidebar",
  "spar-split-detail": "detail",
  "spar-measured": "SizeReader",
  "spar-sheet": "sheet",
  "spar-alert": "alert",
};

/** What the label says about an element. */
export function describe(element: Element): string {
  const classes = [...element.classList];
  const name = classes.map((each) => NAMES[each]).find((each) => each !== undefined) ?? element.localName;
  const rect = element.getBoundingClientRect();
  const size = `${Math.round(rect.width)}×${Math.round(rect.height)}`;
  const parent = element.parentElement;
  let offered = "—";
  if (parent !== null) {
    const style = getComputedStyle(parent);
    const width = parent.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
    const height = parent.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
    offered = `${Math.round(width)}×${Math.round(height)}`;
  }
  const fillsWidth = classes.includes("spar-fill-h");
  const fillsHeight = classes.includes("spar-fill-v");
  const fills = fillsWidth && fillsHeight ? "both" : fillsWidth ? "width" : fillsHeight ? "height" : "—";
  const compresses = classes.includes("spar-compress-h") ? " · compresses width" : "";
  return `${name} ${size} · offered ${offered} · fills ${fills}${compresses}`;
}

export class LayoutOverlay {
  private readonly root: Element;
  private readonly layer: HTMLElement;
  private readonly canvas: HTMLCanvasElement;
  private readonly highlight: HTMLElement;
  private readonly label: HTMLElement;
  private pointer: { x: number; y: number } | null = null;
  private frame = 0;
  private readonly onPointer = (event: PointerEvent) => {
    this.pointer = { x: event.clientX, y: event.clientY };
  };
  private readonly onLeave = () => {
    this.pointer = null;
  };

  constructor(root: Element) {
    this.root = root;
    const document = root.ownerDocument;
    this.layer = document.createElement("div");
    this.layer.className = "spar-layout-overlay";
    this.layer.setAttribute("aria-hidden", "true");
    this.canvas = document.createElement("canvas");
    this.highlight = document.createElement("div");
    this.highlight.className = "spar-layout-overlay-highlight";
    this.label = document.createElement("div");
    this.label.className = "spar-layout-overlay-label";
    this.layer.append(this.canvas, this.highlight, this.label);
    document.body.append(this.layer);
    document.addEventListener("pointermove", this.onPointer, { capture: true, passive: true });
    document.documentElement.addEventListener("pointerleave", this.onLeave);
    this.draw();
  }

  /** Removes the overlay and stops drawing. */
  remove(): void {
    cancelAnimationFrame(this.frame);
    const document = this.root.ownerDocument;
    document.removeEventListener("pointermove", this.onPointer, { capture: true });
    document.documentElement.removeEventListener("pointerleave", this.onLeave);
    this.layer.remove();
  }

  /** Redraws every frame while shown, so it follows layout, scrolling and resizing. */
  private draw(): void {
    const view = this.root.ownerDocument.defaultView;
    if (view === null) {
      return;
    }
    const ratio = view.devicePixelRatio;
    const width = view.innerWidth;
    const height = view.innerHeight;
    if (this.canvas.width !== width * ratio || this.canvas.height !== height * ratio) {
      this.canvas.width = width * ratio;
      this.canvas.height = height * ratio;
    }
    const context = this.canvas.getContext("2d");
    if (context !== null) {
      context.setTransform(ratio, 0, 0, ratio, 0, 0);
      context.clearRect(0, 0, width, height);
      context.strokeStyle = getComputedStyle(this.layer).color;
      context.lineWidth = 1;
      for (const element of this.root.querySelectorAll("[class*='spar-']")) {
        const rect = element.getBoundingClientRect();
        if (rect.width > 0 || rect.height > 0) {
          context.strokeRect(rect.x + 0.5, rect.y + 0.5, Math.max(rect.width - 1, 0), Math.max(rect.height - 1, 0));
        }
      }
    }
    this.showHovered();
    this.frame = view.requestAnimationFrame(() => this.draw());
  }

  private showHovered(): void {
    const hit = this.pointer === null ? null : this.root.ownerDocument.elementFromPoint(this.pointer.x, this.pointer.y);
    const element = hit?.closest("[class*='spar-']") ?? null;
    if (element === null || !this.root.contains(element) || element === this.root) {
      this.highlight.hidden = true;
      this.label.hidden = true;
      return;
    }
    const rect = element.getBoundingClientRect();
    Object.assign(this.highlight.style, {
      left: `${rect.x}px`,
      top: `${rect.y}px`,
      width: `${rect.width}px`,
      height: `${rect.height}px`,
    });
    this.highlight.hidden = false;
    this.label.textContent = describe(element);
    this.label.hidden = false;
    // Above the element when there's room, otherwise below it.
    const above = rect.y - this.label.offsetHeight;
    Object.assign(this.label.style, {
      left: `${Math.max(rect.x, 0)}px`,
      top: `${above >= 0 ? above : rect.bottom}px`,
    });
  }
}
