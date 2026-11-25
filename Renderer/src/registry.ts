/**
 * The plugin renderers this page can load, by namespace.
 *
 * A namespaced kind such as `charts/line` belongs to the `charts` plugin, whose renderer is a
 * JavaScript module that defines the custom element `<spar-charts-line>`. The page lists the
 * modules it has; each is imported the first time one of its elements is created, and never if
 * none is, so an app that never shows a chart never downloads the charts code.
 */
export class PluginRegistry {
  private readonly modules: ReadonlyMap<string, string>;
  private readonly importModule: (url: string) => Promise<unknown>;
  private readonly loading = new Map<string, Promise<void>>();

  /**
   * @param modules The module URL of each plugin's renderer, by namespace.
   * @param importModule Loads a module; `import()` by default.
   */
  constructor(
    modules: Record<string, string> = {},
    importModule: (url: string) => Promise<unknown> = (url) => import(/* @vite-ignore */ url),
  ) {
    this.modules = new Map(Object.entries(modules));
    this.importModule = importModule;
  }

  /** The namespaces announced in the `hello` message: the plugins this page can load. */
  get namespaces(): string[] {
    return [...this.modules.keys()].sort();
  }

  /** Whether a namespace has a renderer. */
  has(namespace: string): boolean {
    return this.modules.has(namespace);
  }

  /**
   * Loads a namespace's renderer, once; later calls get the same promise. It rejects with the
   * reason if the module can't be loaded.
   */
  load(namespace: string): Promise<void> {
    let pending = this.loading.get(namespace);
    if (pending === undefined) {
      const url = this.modules.get(namespace);
      pending =
        url === undefined
          ? Promise.reject(new Error(`no renderer for plugin ${JSON.stringify(namespace)}`))
          : this.importModule(url).then(() => undefined);
      this.loading.set(namespace, pending);
    }
    return pending;
  }
}

/** The custom element name for a plugin kind: `charts/line` is `spar-charts-line`. */
export function pluginTag(kind: string): string {
  return `spar-${kind.replace("/", "-")}`;
}
