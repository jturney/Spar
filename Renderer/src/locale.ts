/**
 * The locale a plugin element formats for: its own `locale` attribute, the host's (the desktop
 * host gives the system's as the root's `data-spar-locale`), or the page's language.
 */
export function localeOf(element: Element): string {
  return element.getAttribute("locale")
    ?? element.ownerDocument.documentElement.getAttribute("data-spar-locale")
    ?? element.ownerDocument.defaultView?.navigator.language
    ?? "en-US";
}
