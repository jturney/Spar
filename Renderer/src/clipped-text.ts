/** The class a Text with a line limit above it, or the limit itself, carries. */
const LIMITED = ".spar-line-limited";
const MEASURING = "spar-line-measuring";

/**
 * Whether a limit cut the element's text. A one-line limit cuts by width. A larger one cuts by
 * height, which the element hides, so it is measured against the element with no limit.
 */
export function isCut(text: HTMLElement): boolean {
  if (text.scrollWidth > text.clientWidth) {
    return true;
  }
  const clipped = text.getBoundingClientRect().height;
  text.classList.add(MEASURING);
  const full = text.getBoundingClientRect().height;
  text.classList.remove(MEASURING);
  return full > clipped;
}

/**
 * Gives a Text under the pointer whose line limit cut it the full text as its title, so hovering
 * shows it; a Text that fits loses a title this gave it. Nothing is observed: the check runs
 * when the pointer arrives, which is when a title can be read.
 */
export class ClippedText {
  /** The texts this set a title on. */
  private readonly titled = new WeakSet<Element>();
  private readonly listener = (event: Event): void => this.pointerOver(event);

  private readonly document: Document;

  constructor(document: Document) {
    this.document = document;
    document.addEventListener("pointerover", this.listener, true);
  }

  close(): void {
    this.document.removeEventListener("pointerover", this.listener, true);
  }

  private pointerOver(event: Event): void {
    const target = event.target as Element | null;
    const text = target?.closest?.<HTMLElement>(".spar-text");
    if (text === null || text === undefined || text.closest(LIMITED) === null) {
      return;
    }
    const style = text.ownerDocument.defaultView?.getComputedStyle(text);
    const clips = style !== undefined && style.overflowX === "hidden";
    if (clips && isCut(text)) {
      text.title = text.textContent ?? "";
      this.titled.add(text);
    } else if (this.titled.has(text)) {
      text.removeAttribute("title");
      this.titled.delete(text);
    }
  }
}
