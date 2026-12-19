/**
 * What a formula element does as its properties change, apart from the DOM and KaTeX, which
 * the plugin passes in.
 *
 * A formula is drawn again when its TeX or its display style changes, and not when a property
 * is set to the value it has. A formula that fails is reported once for that TeX, however many
 * times it is drawn again, and again only after the TeX changes.
 */
export interface MathSurface {
  /** Draws the formula, replacing what is shown; throws an `Error` whose message says what is wrong with the TeX. */
  draw(tex: string, display: boolean): void;
  /** Shows nothing. */
  clear(): void;
  /** Tells Swift the TeX can't be drawn. */
  fail(message: string): void;
}

export class MathModel {
  private tex = "";
  private display = true;
  private drawn: { tex: string; display: boolean } | undefined;
  private failedTex: string | undefined;

  private readonly surface: MathSurface;

  constructor(surface: MathSurface) {
    this.surface = surface;
  }

  /** Sets the TeX and draws if it changed. */
  setTex(tex: string): void {
    this.tex = tex;
    this.update();
  }

  /** Sets the display style and draws if it changed. */
  setDisplay(display: boolean): void {
    this.display = display;
    this.update();
  }

  private update(): void {
    if (this.drawn?.tex === this.tex && this.drawn.display === this.display) {
      return;
    }
    this.drawn = { tex: this.tex, display: this.display };
    if (this.tex === "") {
      this.failedTex = undefined;
      this.surface.clear();
      return;
    }
    try {
      this.surface.draw(this.tex, this.display);
      this.failedTex = undefined;
    } catch (error) {
      this.surface.clear();
      if (this.failedTex !== this.tex) {
        this.failedTex = this.tex;
        this.surface.fail(error instanceof Error ? error.message : String(error));
      }
    }
  }
}
