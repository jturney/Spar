/**
 * The Math plugin's renderer: `math/tex`, a TeX formula typeset with KaTeX. `docs/math.md`
 * describes the view.
 *
 * KaTeX draws into the element itself with `katex.render`, which builds DOM nodes and sets their
 * styles through the CSSOM. It is never asked for a string of HTML to set as `innerHTML`: that
 * string carries `style` attributes, which a page whose policy is `style-src 'self'` refuses.
 * KaTeX's stylesheet and fonts are served with this module and linked when it loads, before
 * the element is defined, so no formula is drawn without them. Importing KaTeX's `copy-tex`
 * makes copying a whole formula give its TeX.
 */
import katex from "katex";
import "katex/contrib/copy-tex";
import "katex/dist/katex.min.css";
import { MathModel } from "../math/model.ts";
import { SparElement } from "../plugin.ts";

/** Links the stylesheet built beside this module, and resolves once it has loaded or failed to. */
function loadStylesheet(): Promise<void> {
  const link = document.createElement("link");
  link.rel = "stylesheet";
  link.href = new URL("math.css", import.meta.url).href;
  const loaded = new Promise<void>((resolve) => {
    link.addEventListener("load", () => resolve(), { once: true });
    link.addEventListener("error", () => resolve(), { once: true });
  });
  document.head.append(link);
  return loaded;
}

class MathTeX extends SparElement {
  private readonly model = new MathModel({
    draw: (tex, display) => {
      katex.render(tex, this, { displayMode: display, throwOnError: true });
      this.markReady();
    },
    clear: () => {
      this.replaceChildren();
      this.markReady();
    },
    fail: (message) => {
      // After the patch that set the TeX has been applied, so Swift hears it from the frame's own task.
      queueMicrotask(() => this.dispatchEvent(new CustomEvent("failure", { detail: message })));
    },
  });

  /**
   * Hides the source Swift put in the element as text, which shows until the first drawing (or
   * failure), by an attribute the stylesheet reads: Swift may add that text after this draws.
   */
  private markReady(): void {
    this.setAttribute("data-spar-ready", "");
  }

  set tex(value: string) {
    this.model.setTex(value);
  }

  set display(value: boolean) {
    this.model.setDisplay(value);
  }

  connectedCallback(): void {
    this.adoptProperties("tex", "display");
  }
}

await loadStylesheet();
customElements.define("spar-math-tex", MathTeX);
