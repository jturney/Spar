/**
 * Toolbars: the renderer moves the focus among the controls of a `role="toolbar"` element itself,
 * so the arrow keys never wait on Swift. "Toolbars" in docs/protocol.md is the contract.
 *
 * - Left and Right move to the previous or next control, wrapping around, and Home and End go to
 *   the first and last. Left and Right swap in right-to-left text.
 * - Tab keeps working: every control stays a tab stop, there is no roving `tabindex`.
 * - Only controls that don't use the arrow keys themselves take part. A text field, a
 *   `contenteditable` element, a radio, a slider, a spin button or an open menu keeps its keys, and
 *   is not a stop for the arrows either: it is reached with Tab.
 */

const TOOLBAR = '[role="toolbar"]';

/** Elements the arrow keys belong to: text entry and controls with their own arrow behavior. */
const KEEPS_ARROWS = [
  "textarea",
  "select",
  '[contenteditable]:not([contenteditable="false"])',
  '[role="textbox"]',
  '[role="searchbox"]',
  '[role="combobox"]',
  '[role="radio"]',
  '[role="slider"]',
  '[role="spinbutton"]',
  '[role="menu"]',
  '[role="menuitem"]',
  '[role="menuitemcheckbox"]',
  '[role="menuitemradio"]',
  '[role="tab"]',
  'input:not([type="checkbox"]):not([type="button"]):not([type="submit"]):not([type="reset"]):not([type="image"])',
].join(",");

/** The controls a toolbar's arrows move among, before the keeps-arrows ones are left out. */
const FOCUSABLE = ['button:not([disabled])', 'a[href]', 'input:not([disabled])', '[tabindex]:not([tabindex="-1"])'].join(
  ",",
);

/**
 * Which control a key moves to, among `count` of them, or `null` if it moves nowhere. `from` is
 * the index of the one with the focus.
 */
export function toolbarTarget(count: number, from: number, key: string, rtl: boolean): number | null {
  if (count === 0) {
    return null;
  }
  if (key === "Home") {
    return 0;
  }
  if (key === "End") {
    return count - 1;
  }
  const forward = key === (rtl ? "ArrowLeft" : "ArrowRight");
  const backward = key === (rtl ? "ArrowRight" : "ArrowLeft");
  if (!forward && !backward) {
    return null;
  }
  return (((from + (forward ? 1 : -1)) % count) + count) % count;
}

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

export class Toolbars {
  private readonly root: Element;
  private readonly listener: (event: Event) => void;

  constructor(root: Element) {
    this.root = root;
    this.listener = (event) => this.keydown(event as KeyboardEvent);
    root.addEventListener("keydown", this.listener, true);
  }

  /** Removes the listener, as the session closes. */
  close(): void {
    this.root.removeEventListener("keydown", this.listener, true);
  }

  private keydown(event: KeyboardEvent): void {
    if (event.ctrlKey || event.metaKey || event.altKey || event.shiftKey || event.defaultPrevented) {
      return;
    }
    if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key) || !isElement(event.target)) {
      return;
    }
    const target = event.target;
    const bar = target.closest(TOOLBAR);
    if (bar === null || target.closest(KEEPS_ARROWS) !== null) {
      return;
    }
    const controls = [...bar.querySelectorAll<HTMLElement>(FOCUSABLE)].filter(
      (control) =>
        control.closest(TOOLBAR) === bar &&
        control.closest("[popover]") === null &&
        control.closest(KEEPS_ARROWS) === null &&
        control.closest("[hidden]") === null,
    );
    const current = target.closest<HTMLElement>(FOCUSABLE);
    const index = current === null ? -1 : controls.indexOf(current);
    if (index < 0) {
      return;
    }
    const view = bar.ownerDocument.defaultView;
    const rtl = view?.getComputedStyle(bar).direction === "rtl";
    const next = toolbarTarget(controls.length, index, event.key, rtl);
    if (next === null) {
      return;
    }
    event.preventDefault();
    const control = controls[next];
    if (control !== undefined && control !== current) {
      control.focus();
    }
  }
}
