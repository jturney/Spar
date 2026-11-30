/**
 * Text editors: a `textarea.spar-texteditor` grows with its text between its fewest and most
 * lines, which its CSS sets as a minimum and a maximum height.
 *
 * Where the engine has `field-sizing: content`, the CSS does it all and this module does
 * nothing. Elsewhere it sets the height from the text itself: after each edit, after Swift
 * answers one, and when the element's width changes, which wraps the text differently. The CSS
 * minimum and maximum clamp what it sets.
 */

const EDITOR = "spar-texteditor";

/** Whether the engine sizes a text field to its content by itself. */
export function supportsFieldSizing(document: Document): boolean {
  const css = document.defaultView?.CSS;
  return typeof css?.supports === "function" && css.supports("field-sizing", "content");
}

export class TextEditors {
  private readonly root: Element;
  private readonly native: boolean;
  private observer: ResizeObserver | undefined;
  /** The width each observed editor had when it was last sized. */
  private readonly widths = new WeakMap<Element, number>();
  private readonly listener = (event: Event): void => {
    const target = event.target as Element | null;
    if (this.isEditor(target)) {
      this.resize(target);
    }
  };

  /**
   * @param native Whether the engine sizes the editors itself; by default, whether it says it
   *   supports `field-sizing: content`.
   */
  constructor(root: Element, native?: boolean) {
    this.root = root;
    this.native = native ?? supportsFieldSizing(root.ownerDocument);
    if (!this.native) {
      root.addEventListener("input", this.listener, true);
    }
  }

  close(): void {
    this.root.removeEventListener("input", this.listener, true);
    this.observer?.disconnect();
    this.observer = undefined;
  }

  /** Whether the module is the one sizing the editors. */
  get sizesEditors(): boolean {
    return !this.native;
  }

  isEditor(element: Element | null): element is HTMLTextAreaElement {
    return element?.localName === "textarea" && element.classList.contains(EDITOR);
  }

  /**
   * Sizes an editor after Swift set its value, and watches its width from now on. Anything
   * that is not a textarea is ignored.
   */
  sync(element: Element): void {
    if (this.native || element.localName !== "textarea") {
      return;
    }
    if (this.observer === undefined) {
      const Observer = this.root.ownerDocument.defaultView?.ResizeObserver;
      if (Observer !== undefined) {
        this.observer = new Observer((entries) => this.widthsChanged(entries));
      }
    }
    // The class may not be on the element yet; the observer reports once it is laid out.
    this.observer?.observe(element);
    if (this.isEditor(element)) {
      this.resize(element);
    }
  }

  private widthsChanged(entries: readonly ResizeObserverEntry[]): void {
    for (const entry of entries) {
      const target = entry.target;
      const width = (entry.target as HTMLElement).clientWidth;
      // Setting the height reports a size too; only a different width changes the wrapping.
      if (this.isEditor(target) && this.widths.get(target) !== width) {
        this.resize(target);
      }
    }
  }

  /** Makes the editor as tall as its text; the stylesheet's limits clamp the result. */
  private resize(editor: HTMLTextAreaElement): void {
    const scroll = editor.scrollTop;
    editor.style.height = "auto";
    const borders = editor.offsetHeight - editor.clientHeight;
    editor.style.height = `${editor.scrollHeight + borders}px`;
    editor.scrollTop = scroll;
    this.widths.set(editor, editor.clientWidth);
  }
}
