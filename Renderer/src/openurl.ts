/**
 * URLs the app's Swift opens through the page (`docs/protocol.md`, "Opening a URL"): Swift asks
 * with an `openURL` call on the root, and the page answers with a `sparopen` event on the root
 * whose detail is the answer's JSON text, `{"id":<n>,"opened":<bool>}`.
 *
 * The page opens a new tab, with no `opener` and no referrer, only for `http`, `https` and
 * `mailto` URLs and only while the user's click or key press is still fresh, which the browser
 * says with `navigator.userActivation`; without that it answers `false`, so the app can show the
 * address as text instead of triggering the browser's popup blocker. A page in a desktop app
 * hands the request to the app (`URLOptions.host`), whose system opens it with no popup blocker.
 */

/** The schemes a page may open: what any browser can hand to a tab or a mail app. */
const OPENABLE = new Set(["http:", "https:", "mailto:"]);

/** Where URL requests go when not to a tab of this page: the desktop app the page is in. */
export interface URLHost {
  /** Asks the desktop app to open `url`; it answers through `answer`. */
  open(id: number, url: string): void;
  /** Where the host's answers go, set by the page. */
  answer?: (answer: { id: number; opened: boolean }) => void;
}

/** How a page's URL requests run, when not only as new tabs of this page. */
export interface URLOptions {
  /** Hands the requests to this instead of opening a tab. */
  host?: URLHost;
}

/** The part of a window the gate needs. */
interface ActivationWindow {
  navigator: { userActivation?: { isActive: boolean } };
  open(url: string, target: string, features: string): unknown;
}

/** The URL requests Swift has made of one page. */
export class PageURLs {
  private readonly root: Element;
  private readonly options: URLOptions;
  /** The requests the desktop app hasn't answered yet. */
  private readonly pending = new Set<number>();

  constructor(root: Element, options: URLOptions = {}) {
    this.root = root;
    this.options = options;
    if (options.host !== undefined) {
      options.host.answer = (answer) => {
        // An answer to nothing asked, or to a request already answered, isn't passed on.
        if (this.pending.delete(answer.id)) {
          this.answer(answer.id, answer.opened);
        }
      };
    }
  }

  /** Opens `address` if it may be, and answers whether it was. */
  call(id: number, address: string): void {
    let url: URL;
    try {
      url = new URL(address);
    } catch {
      this.answer(id, false);
      return;
    }
    if (!OPENABLE.has(url.protocol)) {
      this.answer(id, false);
      return;
    }
    const host = this.options.host;
    if (host !== undefined) {
      this.pending.add(id);
      host.open(id, url.href);
      return;
    }
    this.answer(id, this.openTab(url.href));
  }

  /** The page is going away: each request the desktop app hasn't answered is answered not opened. */
  close(): void {
    const unanswered = [...this.pending];
    this.pending.clear();
    for (const id of unanswered) {
      this.answer(id, false);
    }
  }

  /**
   * Opens a tab now, if the browser would let a page: its user activation must be live. A tab
   * opened with `noopener` gives the page nothing back, so there is no telling a popup blocker's
   * refusal from success: the activation is the gate, and a window that throws is a refusal.
   */
  private openTab(href: string): boolean {
    const window = this.root.ownerDocument.defaultView as unknown as ActivationWindow | null;
    if (window === null) {
      return false;
    }
    const activation = window.navigator.userActivation;
    // A browser without the API can't be asked, so it's tried; the rest only while it's live.
    if (activation !== undefined && !activation.isActive) {
      return false;
    }
    try {
      window.open(href, "_blank", "noopener,noreferrer");
      return true;
    } catch {
      return false;
    }
  }

  /** Answers a request with a `sparopen` event on the root, after the frame that asked has been applied. */
  private answer(id: number, opened: boolean): void {
    const view = this.root.ownerDocument.defaultView;
    queueMicrotask(() => {
      const event = new (view?.CustomEvent ?? CustomEvent)("sparopen", { detail: JSON.stringify({ id, opened }) });
      this.root.dispatchEvent(event);
    });
  }
}
