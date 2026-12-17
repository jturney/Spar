/**
 * Links in text that the app opens itself: "Links in text" in docs/protocol.md is the contract.
 *
 * Swift marks a link run of a Text with `data-spar-link` when the app has set its own open-URL
 * action, and listens on it for `click`. The page keeps the browser from following such a link,
 * for a click, a middle click and Enter, so only the app decides what it does; the click still
 * reaches Swift. A marked anchor with no `href`, for an address the page would refuse, is a link
 * by its role, and Enter clicks it.
 */

const MARKED = "[data-spar-link]";

/** Whether a target is an element; duck-typed, so it holds for an element of any window. */
function isElement(target: unknown): target is Element {
  return typeof target === "object" && target !== null && (target as Node).nodeType === 1;
}

export class TextLinks {
  private readonly root: Element;
  private readonly click: (event: Event) => void;
  private readonly keydown: (event: Event) => void;

  constructor(root: Element) {
    this.root = root;
    this.click = (event) => {
      if (this.marked(event.target) !== null) {
        event.preventDefault();
      }
    };
    this.keydown = (event) => {
      const keyboard = event as KeyboardEvent;
      if (keyboard.key !== "Enter" || keyboard.isComposing || keyboard.defaultPrevented) {
        return;
      }
      const link = this.marked(keyboard.target);
      if (link === null || link.hasAttribute("href")) {
        // An anchor with an href clicks itself on Enter, and the click is stopped above.
        return;
      }
      keyboard.preventDefault();
      (link as HTMLElement).click();
    };
    root.addEventListener("click", this.click, true);
    root.addEventListener("auxclick", this.click, true);
    root.addEventListener("keydown", this.keydown, true);
  }

  /** Removes the listeners, as the session closes. */
  close(): void {
    this.root.removeEventListener("click", this.click, true);
    this.root.removeEventListener("auxclick", this.click, true);
    this.root.removeEventListener("keydown", this.keydown, true);
  }

  /** The marked link a target is in, inside the root. */
  private marked(target: EventTarget | null): Element | null {
    if (!isElement(target)) {
      return null;
    }
    const link = target.closest(MARKED);
    return link !== null && this.root.contains(link) ? link : null;
  }
}
