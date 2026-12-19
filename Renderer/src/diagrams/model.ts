/**
 * What a diagram element does as its source and the colour scheme change, apart from the DOM
 * and Mermaid, which the plugin passes in.
 *
 * A diagram is drawn again when its source changes, and when the colour scheme does, since the
 * theme is part of the drawing. Drawing is asynchronous, so a drawing that is overtaken by a
 * newer one is dropped and never shown. A diagram that fails is reported once for that source,
 * however many times it is drawn again, and again only after the source changes.
 */
export type Scheme = "light" | "dark";

export interface DiagramSurface {
  /** The scheme the page is in now. */
  scheme(): Scheme;
  /** Draws the diagram's markup; rejects with a `DiagramError` when the source is wrong. */
  render(source: string, scheme: Scheme): Promise<string>;
  /** Shows the markup, replacing what is shown. */
  show(markup: string): void;
  /** Shows nothing. */
  clear(): void;
  /** Tells Swift the source can't be drawn. */
  fail(message: string): void;
}

/** Why a source can't be drawn: its syntax. Anything else that goes wrong is not one, and is thrown. */
export class DiagramError extends Error {}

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
    return this.surface.render(source, scheme).then(
      (markup) => {
        if (generation === this.generation) {
          this.failedSource = undefined;
          this.surface.show(markup);
        }
      },
      (error: unknown) => {
        if (generation !== this.generation) {
          return;
        }
        this.surface.clear();
        if (!(error instanceof DiagramError)) {
          throw error;
        }
        if (this.failedSource !== source) {
          this.failedSource = source;
          this.surface.fail(error.message);
        }
      },
    );
  }
}
