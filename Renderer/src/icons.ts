import { ICON_SYMBOLS } from "./icon-sprite.ts";

const SVG_NAMESPACE = "http://www.w3.org/2000/svg";

/** The id of the page's one sprite. */
export const ICON_SPRITE_ID = "spar-icon-sprite";

/**
 * Adds the icon sprite to the page, next to the container a renderer draws in, unless the
 * page already has one. It is built from DOM nodes, not markup, and carries presentation
 * attributes only, so it needs nothing from the page's content security policy.
 *
 * The sprite is outside the container, so no frame touches it, and an `svg:use` anywhere in
 * the document, an extension's slot included, finds its symbol.
 */
export function ensureIconSprite(root: Element): void {
  const document = root.ownerDocument;
  if (document.getElementById(ICON_SPRITE_ID) !== null || root.parentNode === null) {
    return;
  }
  const sprite = document.createElementNS(SVG_NAMESPACE, "svg");
  sprite.setAttribute("id", ICON_SPRITE_ID);
  sprite.setAttribute("class", "spar-icon-sprite");
  sprite.setAttribute("aria-hidden", "true");
  sprite.setAttribute("focusable", "false");
  sprite.setAttribute("width", "0");
  sprite.setAttribute("height", "0");
  for (const symbol of ICON_SYMBOLS) {
    const element = document.createElementNS(SVG_NAMESPACE, "symbol");
    element.setAttribute("id", symbol.id);
    element.setAttribute("viewBox", "0 0 24 24");
    for (const [tag, attributes] of symbol.shapes) {
      const shape = document.createElementNS(SVG_NAMESPACE, tag);
      for (const [name, value] of Object.entries(attributes)) {
        shape.setAttribute(name, value);
      }
      // The line is the same weight at every size; `--spar-icon-stroke` is in pixels.
      shape.setAttribute("vector-effect", "non-scaling-stroke");
      element.append(shape);
    }
    sprite.append(element);
  }
  root.after(sprite);
}
