/**
 * Taps: the page decides which view a click or a finger's tap taps, with no round trip. "Taps" in
 * docs/protocol.md is the contract.
 *
 * Swift marks a view that `.onTapGesture` modifies with `data-spar-tap`, the click counts it
 * listens for separated by spaces, and listens on it for `spar-tap`. After a click with the
 * primary button has reached every handler, the page walks from where it landed up to the
 * root and dispatches `spar-tap`, whose detail is the click count, on the first marked element
 * that lists that count. The walk stops, tapping nothing, at a control: a button, link, field,
 * menu, dialog, popover, editable text, an element with a control's role, a label for a
 * control, or an element with a click handler of Swift's own. So a card stays tappable while
 * its own buttons and menus keep their clicks. The click after a drag never arrives: the drag
 * swallows it.
 */

const TAP = "data-spar-tap";

/** The elements that take a click themselves. */
const CONTROLS = new Set(["button", "a", "input", "select", "textarea", "summary", "dialog", "option"]);
/** The roles of elements that take a click themselves, or hold controls that do. */
const CONTROL_ROLES = new Set([
  "button", "link", "checkbox", "radio", "switch", "tab", "option", "menuitem", "menuitemcheckbox",
  "menuitemradio", "slider", "spinbutton", "textbox", "searchbox", "combobox", "menu", "menubar",
  "listbox", "dialog", "alertdialog",
]);

/** As much of an element as deciding a tap needs; a label also has `control`. */
export interface TapElement {
  readonly localName: string;
  readonly parentElement: TapElement | null;
  getAttribute(name: string): string | null;
  hasAttribute(name: string): boolean;
}

/** Whether an element takes a click itself, so a tap around it doesn't. */
function isControl(element: TapElement): boolean {
  if (CONTROLS.has(element.localName)) {
    return true;
  }
  if (element.localName === "label") {
    return ((element as { control?: unknown }).control ?? null) !== null;
  }
  if (element.hasAttribute("popover")) {
    return true;
  }
  const editable = element.getAttribute("contenteditable");
  if (editable !== null && editable !== "false") {
    return true;
  }
  const role = element.getAttribute("role");
  return role !== null && CONTROL_ROLES.has(role);
}

/**
 * The element a click taps: the innermost element between `target` and `root` that is marked
 * with a tap listing `count`, or `null` when a control or an element with its own click handler
 * (`heard`) comes first, or there is none. A count below 1, as from the keyboard or a script,
 * taps nothing.
 */
export function tapTarget(
  target: TapElement,
  root: TapElement,
  count: number,
  heard: (element: TapElement) => boolean,
): TapElement | null {
  if (count < 1) {
    return null;
  }
  const wanted = String(count);
  for (let element: TapElement | null = target; element !== null && element !== root; element = element.parentElement) {
    const counts = element.getAttribute(TAP);
    if (counts !== null) {
      if (counts.split(" ").includes(wanted)) {
        return element;
      }
      continue;
    }
    if (isControl(element) || heard(element)) {
      return null;
    }
  }
  return null;
}

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

export class Taps {
  private readonly root: Element;
  private readonly heard: (element: Element) => boolean;
  private readonly listener: (event: Event) => void;

  /** `heard` says whether Swift listens for clicks on an element. */
  constructor(root: Element, heard: (element: Element) => boolean) {
    this.root = root;
    this.heard = heard;
    this.listener = (event) => this.click(event as MouseEvent);
    root.addEventListener("click", this.listener);
  }

  /** Removes the listener, as the session closes. */
  close(): void {
    this.root.removeEventListener("click", this.listener);
  }

  private click(event: MouseEvent): void {
    if (event.button !== 0 || !isElement(event.target)) {
      return;
    }
    const tapped = tapTarget(
      event.target as unknown as TapElement,
      this.root as unknown as TapElement,
      event.detail,
      (element) => this.heard(element as unknown as Element),
    );
    if (tapped === null) {
      return;
    }
    const view = this.root.ownerDocument.defaultView;
    const Custom = view?.CustomEvent ?? CustomEvent;
    (tapped as unknown as Element).dispatchEvent(new Custom("spar-tap", { detail: String(event.detail) }));
  }
}
