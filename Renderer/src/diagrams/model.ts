/**
 * What a diagram element does as its source and the colour scheme change, apart from the DOM
 * and Mermaid, which the plugin passes in.
 *
 * A diagram is drawn again when its source changes, and when the colour scheme does, since the
 * theme is part of the drawing. Drawing is asynchronous, so a drawing that is overtaken by a
 * newer one is dropped and never shown. A diagram that can't be drawn, for any reason, is reported once for that source,
 * however many times it is drawn again, and again only after the source changes.
 */
export type Scheme = "light" | "dark";

export interface DiagramSurface {
  /** The scheme the page is in now. */
  scheme(): Scheme;
  /** Draws the diagram's markup; rejects when the source can't be drawn. */
  render(source: string, scheme: Scheme): Promise<string>;
  /** Shows the markup, replacing what is shown; throws when the markup can't be shown. */
  show(markup: string): void;
  /** Shows nothing. */
  clear(): void;
  /** Tells Swift the source can't be drawn. */
  fail(message: string): void;
}

/**
 * Mermaid ends the message for a type it doesn't know with advice for a developer, which is no use
 * to the person reading, so that one sentence is dropped, and nothing else is.
 */
const DEVELOPER_ADVICE = /\s*To use a plugin's diagram, register it with registerPlugins\.?\s*$/;

/** What a failure says: an error's message, or else the thing thrown as text. */
export function failureMessage(error: unknown): string {
  const message = error instanceof Error ? error.message : "";
  return message !== "" ? message : String(error);
}

export class DiagramModel {
  private source = "";
  private shownScheme: Scheme | undefined;
  private failedSource: string | undefined;
  private generation = 0;

  private readonly surface: DiagramSurface;

  constructor(surface: DiagramSurface) {
    this.surface = surface;
  }

  /** Sets the source and draws if it changed. */
  setSource(source: string): void {
    if (source === this.source) {
      return;
    }
    this.source = source;
    this.failedSource = undefined;
    this.run();
  }

  /** Draws again, if the page's colour scheme is not the one the diagram was drawn in. */
  schemeChanged(): void {
    if (this.source !== "" && this.surface.scheme() !== this.shownScheme) {
      this.run();
    }
  }

  private run(): void {
    this.draw().catch((error: unknown) => console.error("[Spar] a diagram could not be drawn:", error));
  }

  /** Draws the source; resolves once it is shown, or failed. */
  draw(): Promise<void> {
    const generation = ++this.generation;
    const source = this.source;
    const scheme = this.surface.scheme();
    if (source === "") {
      this.failedSource = undefined;
      this.shownScheme = undefined;
      this.surface.clear();
      return Promise.resolve();
    }
    this.shownScheme = scheme;
    const failed = (error: unknown): void => {
      this.surface.clear();
      if (this.failedSource !== source) {
        this.failedSource = source;
        this.surface.fail(failureMessage(error).replace(DEVELOPER_ADVICE, ""));
      }
    };
    return this.surface.render(source, scheme).then((markup) => {
      if (generation !== this.generation) {
        return;
      }
      try {
        this.surface.show(markup);
        this.failedSource = undefined;
      } catch (error) {
        failed(error);
      }
    }, (error: unknown) => {
      if (generation === this.generation) {
        failed(error);
      }
    });
  }
}
