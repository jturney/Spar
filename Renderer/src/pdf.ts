/**
 * PDF viewers: the page draws a PDF with the platform's own viewer, in a frame it makes inside the
 * element Swift marks with `data-spar-pdf` ("PDF viewers" in docs/protocol.md is the contract).
 *
 * Swift sends the document's bytes as chunks, with `loadPDF` calls on the element. The page keeps
 * (a call with no bytes and a total of 0 takes the document away). The page keeps
 * the chunks until it has all of them, makes a `blob:` URL typed `application/pdf` from them, and
 * shows it in a frame, with `#page=N` when the attribute's value names a page. The attribute alone
 * changing moves the frame to the new page without sending the bytes again. The page revokes the
 * URL when the bytes are replaced and when the element goes, so a document lives in the page only
 * as long as it is shown. The page can reach only what Swift sent.
 */

/** The media type of the blob, which the platform's viewer is chosen by. */
export const PDF_TYPE = "application/pdf";

/** The attribute that marks a PDF viewer; its value is the page it opens at, or empty. */
export const PDF_ATTRIBUTE = "data-spar-pdf";

/** The class of the frame the page makes. */
export const PDF_FRAME_CLASS = "spar-pdf-frame";

/** What a page may offer for making blob URLs. */
interface BlobURLs {
  createObjectURL(blob: unknown): string;
  revokeObjectURL(url: string): void;
}

/** The window's parts a PDF viewer uses; a page's own, or the globals where a test has none. */
interface PDFWindow {
  Blob?: new (parts: BlobPart[], options: { type: string }) => unknown;
  URL?: BlobURLs;
}

/** One viewer: the chunks arriving, and the document shown. */
interface Viewer {
  /** The chunks of the document that is arriving. */
  chunks: Uint8Array[];
  /** How many bytes of it have come, and how many there will be. */
  received: number;
  total: number;
  /** The blob URL of the document shown, once it is whole. */
  url: string | null;
  /** The frame showing it. */
  frame: Element | null;
}

/** The page a viewer's attribute names: a positive whole number, or none. */
export function pdfPage(value: string | null): number | null {
  if (value === null || !/^[0-9]+$/.test(value)) {
    return null;
  }
  const page = Number(value);
  return Number.isSafeInteger(page) && page >= 1 ? page : null;
}

/** The URL a frame shows: the blob, at the page if there is one. */
export function pdfFrameURL(url: string, page: number | null): string {
  return page === null ? url : `${url}#page=${page}`;
}

/** The PDF viewers of one page. */
export class PDFViewers {
  private readonly document: Document;
  private readonly viewers = new Map<Element, Viewer>();

  constructor(root: Element) {
    this.document = root.ownerDocument;
  }

  /**
   * Takes a chunk of an element's document: `offset` 0 starts a document, replacing one that was
   * arriving, and the chunk that brings `offset` plus its length to `total` completes it. A chunk
   * that doesn't follow the last one drops what has arrived, since the sender never does that.
   */
  load(element: Element, offset: number, total: number, bytes: Uint8Array): void {
    if (total === 0) {
      this.clear(element);
      return;
    }
    let viewer = this.viewers.get(element);
    if (viewer === undefined) {
      viewer = { chunks: [], received: 0, total: 0, url: null, frame: null };
      this.viewers.set(element, viewer);
    }
    if (offset === 0) {
      viewer.chunks = [];
      viewer.received = 0;
    } else if (offset !== viewer.received) {
      viewer.chunks = [];
      viewer.received = 0;
      return;
    }
    viewer.total = total;
    // The chunk is copied: the decoder's view may be into a buffer that is reused.
    viewer.chunks.push(bytes.slice());
    viewer.received += bytes.length;
    if (viewer.received < total) {
      return;
    }
    const view = (this.document.defaultView ?? {}) as PDFWindow;
    const Make = view.Blob ?? Blob;
    const urls = view.URL ?? URL;
    const url = urls.createObjectURL(new Make(viewer.chunks as BlobPart[], { type: PDF_TYPE }));
    viewer.chunks = [];
    const old = viewer.url;
    viewer.url = url;
    this.show(element, viewer);
    if (old !== null) {
      urls.revokeObjectURL(old);
    }
  }

  /** The element's page attribute changed: the frame goes to the page, with no new bytes. */
  page(element: Element): void {
    const viewer = this.viewers.get(element);
    if (viewer === undefined || viewer.url === null) {
      return;
    }
    const wanted = pdfFrameURL(viewer.url, pdfPage(element.getAttribute(PDF_ATTRIBUTE)));
    if (viewer.frame?.getAttribute("src") === wanted) {
      return;
    }
    this.show(element, viewer);
  }

  /** Takes an element's document away, leaving it empty, as Swift does when the new one can't be shown. */
  private clear(element: Element): void {
    const viewer = this.viewers.get(element);
    if (viewer === undefined) {
      return;
    }
    viewer.chunks = [];
    viewer.received = 0;
    viewer.frame?.remove();
    viewer.frame = null;
    this.revoke(viewer.url);
    viewer.url = null;
  }

  /** Revokes an element's document, as the element goes. */
  forget(element: Element): void {
    const viewer = this.viewers.get(element);
    if (viewer === undefined) {
      return;
    }
    this.viewers.delete(element);
    viewer.frame?.remove();
    this.revoke(viewer.url);
  }

  /** Revokes every document, as the session ends. */
  close(): void {
    for (const element of [...this.viewers.keys()]) {
      this.forget(element);
    }
  }

  /**
   * Puts a new frame in the element, showing the document at the page. A frame is made anew for
   * every move, since a viewer doesn't reliably follow a change of the fragment alone, and the
   * old one goes in the same step.
   */
  private show(element: Element, viewer: Viewer): void {
    if (viewer.url === null) {
      return;
    }
    const frame = this.document.createElement("iframe");
    frame.setAttribute("class", PDF_FRAME_CLASS);
    frame.setAttribute("title", "PDF document");
    frame.setAttribute("src", pdfFrameURL(viewer.url, pdfPage(element.getAttribute(PDF_ATTRIBUTE))));
    viewer.frame?.remove();
    element.append(frame);
    viewer.frame = frame;
  }

  private revoke(url: string | null): void {
    if (url === null) {
      return;
    }
    const view = (this.document.defaultView ?? {}) as PDFWindow;
    (view.URL ?? URL).revokeObjectURL(url);
  }
}
