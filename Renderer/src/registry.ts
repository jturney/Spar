/**
 * The plugin renderers this renderer can load, by namespace.
 *
 * A namespaced kind such as `charts/line` belongs to the `charts` plugin. No plugins exist yet,
 * so every namespaced kind is rejected with `unknownPlugin`.
 */
export class PluginRegistry {
  private readonly loaded = new Set<string>();

  /** The namespaces announced in the `hello` message. */
  get namespaces(): string[] {
    return [...this.loaded].sort();
  }

  /** Whether a namespace has a renderer. */
  has(namespace: string): boolean {
    return this.loaded.has(namespace);
  }
}
