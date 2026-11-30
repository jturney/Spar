/**
 * Radio groups: the renderer moves the focus among the radios of a `role="radiogroup"` element
 * itself, so the arrow keys never wait on Swift (over a server, a round trip would show as a
 * dead keyboard). "Radio groups" in docs/protocol.md is the contract.
 *
 * - A radio is an element with `role="radio"`; `aria-disabled="true"` or `disabled` makes one
 *   unavailable.
 * - Left, Up, Right and Down move to the previous or next available radio, wrapping around, and
 *   click it, so Swift hears one `click` as for a chosen item. Left and Right swap in right-to-left
 *   text. Home and End go to the first and last.
 * - It never changes `aria-checked` or `tabindex`; Swift does, after the click.
 */

const GROUP = '[role="radiogroup"]';
const RADIO = '[role="radio"]';

/** Whether an element is a radio the user can't choose. */
function isUnavailable(radio: Element): boolean {
  return radio.getAttribute("aria-disabled") === "true" || radio.hasAttribute("disabled");
}

/**
 * Which radio a key moves to, or `null` if it moves nowhere. `available` says for each radio, in
 * order, whether it can be chosen, and `from` is the index of the one with the focus.
 *
 * From a radio that is not available, a step goes to the next available one in its direction.
 */
export function radioTarget(available: readonly boolean[], from: number, key: string, rtl: boolean): number | null {
  const first = available.indexOf(true);
  const last = available.lastIndexOf(true);
  if (first < 0) {
    return null;
  }
  if (key === "Home") {
    return first;
  }
  if (key === "End") {
    return last;
  }
  const forward = key === "ArrowDown" || key === (rtl ? "ArrowLeft" : "ArrowRight");
  const backward = key === "ArrowUp" || key === (rtl ? "ArrowRight" : "ArrowLeft");
  if (!forward && !backward) {
    return null;
  }
  const count = available.length;
  const step = forward ? 1 : -1;
  for (let offset = 1; offset <= count; offset++) {
    const index = (((from + step * offset) % count) + count) % count;
    if (available[index] === true) {
      return index;
    }
  }
  return null;
}

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

export class RadioGroups {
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
    if (event.ctrlKey || event.metaKey || event.altKey || event.shiftKey || !isElement(event.target)) {
      return;
    }
    const current = event.target.closest<HTMLElement>(RADIO);
    const group = current?.closest(GROUP);
    if (current === null || current === undefined || group === null || group === undefined) {
      return;
    }
    const radios = [...group.querySelectorAll<HTMLElement>(RADIO)].filter((radio) => radio.closest(GROUP) === group);
    const view = group.ownerDocument.defaultView;
    const rtl = view?.getComputedStyle(group).direction === "rtl";
    const index = radios.indexOf(current);
    const target = radioTarget(
      radios.map((radio) => !isUnavailable(radio)),
      index,
      event.key,
      rtl,
    );
    if (target === null) {
      return;
    }
    event.preventDefault();
    const radio = radios[target];
    if (radio === undefined || radio === current) {
      return;
    }
    radio.focus();
    radio.click();
  }
}
