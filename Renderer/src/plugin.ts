/**
 * The base class for plugin elements, for plugin renderers to extend.
 *
 * The renderer creates a plugin's element before the plugin's module has defined it, and Swift
 * may set DOM properties on it then. Such a property lands on the plain element and would hide
 * the class's setter once the element upgrades; `adoptProperties` moves each one onto the
 * setter. Call it from `connectedCallback` or the constructor with the element's properties.
 *
 * ```ts
 * class Line extends SparElement {
 *   set points(value: string) { ... }
 *   connectedCallback() { this.adoptProperties("points"); }
 * }
 * customElements.define("spar-charts-line", Line);
 * ```
 */
export class SparElement extends HTMLElement {
  /** Re-sets properties assigned before the element was defined, so the class's setters see them. */
  protected adoptProperties(...names: string[]): void {
    for (const name of names) {
      if (Object.hasOwn(this, name)) {
        const value = (this as unknown as Record<string, unknown>)[name];
        delete (this as unknown as Record<string, unknown>)[name];
        (this as unknown as Record<string, unknown>)[name] = value;
      }
    }
  }
}
