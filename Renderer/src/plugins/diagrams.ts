/**
 * The Diagrams plugin's renderer: `diagrams/mermaid`, a Mermaid diagram drawn as SVG.
 * `docs/diagrams.md` describes the view.
 *
 * Mermaid is split into chunks, one for each diagram type and its parts, which the browser
 * fetches the first time a diagram needs them, so a flowchart loads the flowchart's code and not
 * the sequence diagram's. The diagram is drawn in the element's shadow root, with the document's
 * stylesheets kept out and Mermaid's own, which carry its theme, in.
 *
 * The server's policy has no inline styles, and Mermaid 13 draws its theme in `style` attributes
 * and a `<style>` element. The markup is cleaned of its `style` attributes before it is parsed
 * (`diagrams/svg.ts`), their declarations are set through the CSSOM after, and the `<style>` text
 * goes into a constructed style sheet; the policy stays as it is.
 */
import mermaid from "mermaid";
import { DiagramError, DiagramModel, type Scheme } from "../diagrams/model.ts";
import { movedStyleName, renameStyleAttributes } from "../diagrams/svg.ts";
import { SparElement } from "../plugin.ts";

let nextID = 1;

/** The scheme the page is in: its `prefers-color-scheme`, as the rest of the page's styles follow. */
const dark = matchMedia("(prefers-color-scheme: dark)");

/**
 * Lays the diagram out in its shadow root: as wide as it draws, to the width the element has and
 * no more, centred, and as tall as that width makes it. Colours come from Mermaid's theme.
 */
const layout = new CSSStyleSheet();
layout.replaceSync("svg { display: block; max-width: 100%; height: auto; margin-inline: auto; }");

/** Reads a declaration list, as a `style` attribute holds it, with the browser's own parser. */
function declarations(text: string): CSSStyleDeclaration | undefined {
  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`x { ${text} }`);
  const rule = sheet.cssRules.item(0);
  return rule instanceof CSSStyleRule ? rule.style : undefined;
}

/**
 * Parses Mermaid's markup as an SVG document and returns its root, with the `<style>` elements'
 * text and every `style` attribute moved where the policy lets them be.
 */
function adopt(markup: string): { svg: SVGSVGElement; sheet: CSSStyleSheet } {
  const moved = movedStyleName();
  const parsed = new DOMParser().parseFromString(renameStyleAttributes(markup, moved), "image/svg+xml");
  const root = parsed.documentElement;
  if (root.localName !== "svg" || parsed.querySelector("parsererror") !== null) {
    throw new Error("Mermaid's markup is not an SVG document");
  }
  const sheet = new CSSStyleSheet();
  const css = [...parsed.querySelectorAll("style")].map((style) => {
    const text = style.textContent;
    style.remove();
    return text;
  });
  sheet.replaceSync(css.join("\n"));
  const svg = document.importNode(root, true) as unknown as SVGSVGElement;
  for (const element of [svg, ...svg.querySelectorAll(`[${moved}]`)]) {
    const text = element.getAttribute(moved);
    element.removeAttribute(moved);
    const style = (element as unknown as ElementCSSInlineStyle).style;
    const parsedStyle = text === null ? undefined : declarations(text);
    for (const name of parsedStyle ?? []) {
      style.setProperty(name, parsedStyle?.getPropertyValue(name) ?? "", parsedStyle?.getPropertyPriority(name) ?? "");
    }
  }
  return { svg, sheet };
}

/**
 * Mermaid draws a diagram `width="100%"` with a `max-width` of 100% (its `useMaxWidth`), which
 * fills whatever column holds it. A diagram is to be as wide as it draws, up to the column, so
 * the width is the viewBox's, and `max-width: 100%` is what scales it down to a narrower column.
 */
function sizeToContent(svg: SVGSVGElement): void {
  const natural = svg.viewBox.baseVal.width;
  if (natural > 0) {
    svg.style.setProperty("width", `${natural}px`);
    svg.style.setProperty("max-width", "100%");
  }
}

class MermaidDiagram extends SparElement {
  private readonly shadow = this.attachShadow({ mode: "open" });
  private readonly model = new DiagramModel({
    scheme: () => (dark.matches ? "dark" : "light"),
    render: (source, scheme) => this.render(source, scheme),
    show: (markup) => {
      const { svg, sheet } = adopt(markup);
      sizeToContent(svg);
      this.shadow.adoptedStyleSheets = [layout, sheet];
      this.shadow.replaceChildren(svg);
    },
    clear: () => this.shadow.replaceChildren(),
    fail: (message) => {
      queueMicrotask(() => this.dispatchEvent(new CustomEvent("failure", { detail: message })));
    },
  });
  /** What Mermaid is asked for one at a time: it keeps one configuration for every diagram. */
  private static queue: Promise<unknown> = Promise.resolve();
  private readonly onScheme = () => this.model.schemeChanged();

  set source(value: string) {
    this.model.setSource(value);
  }

  connectedCallback(): void {
    this.adoptProperties("source");
    dark.addEventListener("change", this.onScheme);
    // The scheme may have changed while the element was out of the page.
    this.model.schemeChanged();
  }

  disconnectedCallback(): void {
    dark.removeEventListener("change", this.onScheme);
  }

  private render(source: string, scheme: Scheme): Promise<string> {
    const draw = async (): Promise<string> => {
      // Read when the drawing starts, not when it is asked for: the patch that sets the source
      // may come before the patch that puts the element in the page, where it has no styles.
      const style = getComputedStyle(this.isConnected ? this : document.documentElement);
      mermaid.initialize({
        startOnLoad: false,
        securityLevel: "strict",
        suppressErrorRendering: true,
        theme: scheme === "dark" ? "dark" : "default",
        themeVariables: {
          fontFamily: style.getPropertyValue("--spar-font-family").trim(),
          fontSize: style.getPropertyValue("--spar-font-size-body").trim(),
        },
      });
      try {
        return (await mermaid.render(`spar-mermaid-${nextID++}`, source)).svg;
      } catch (error) {
        throw error instanceof Error && error.name === "MermaidError" ? new DiagramError(error.message) : error;
      }
    };
    const result = MermaidDiagram.queue.then(draw, draw);
    MermaidDiagram.queue = result.catch(() => undefined);
    return result;
  }
}

customElements.define("spar-diagrams-mermaid", MermaidDiagram);
