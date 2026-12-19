# Plugins

Spar has two kinds of plugin.

- **Modules** are Swift packages linked into the app, on both backends, whose views compose with the app's like any view, bindings included: forms, data grids and charts are modules.
  Their renderer code is a JavaScript module the page loads the first time one of their elements appears.
- **Extensions** are loaded at runtime and isolated: each runs its own Spar runtime and renders into a slot the app gives it.
  `docs/extensions.md` describes them.

This page describes modules.
`SparForms` (`docs/forms.md`), `SparDataGrid` (`docs/datagrid.md`), `SparCharts` (`docs/charts.md`), `SparMath` (`docs/math.md`) and `SparDiagrams` (`docs/diagrams.md`) are modules: each a library product of its own, with its renderer in `Renderer/src/plugins/`.
An app that uses a module depends on its product and lists its plugin type in `App.plugins`; modules aren't switched on with package traits, since a trait can only gate dependencies and code, and a module with no dependencies of its own gains nothing from one.

## A module's Swift side

A module's views are primitives conforming to `PluginElement`, each with a kind `namespace/name`, and a type conforming to `FrameworkPlugin` registers them:

```swift
public struct LineChart: PluginElement {
    public static let kind = "charts/line"
    let points: [Double]

    public func describe(into element: inout PluginElementDescription) {
        element.properties["points"] = .string(points.map(String.init).joined(separator: " "))
        element.actions["select"] = { event in ... }
        element.fillsWidth = true
    }
}

public enum ChartsPlugin: FrameworkPlugin {
    public static let id = "charts"
    public static let protocolVersions = 2...9
    public static func register(in registry: inout PluginRegistry) {
        registry.addElement(LineChart.self)
    }
}
```

An element describes its attributes, its DOM properties, the events it handles, any views inside it, and whether it fills the width or height it's offered.

An app lists its modules in `App.plugins`:

```swift
@main
struct Workspace: App {
    static var plugins: [any FrameworkPlugin.Type] { [ChartsPlugin.self] }
    var body: some Scene { ... }
}
```

- A module whose `protocolVersions` doesn't include the runtime's is refused, with an error naming both: `plugin "charts" speaks protocol 1...1, but this runtime speaks 2`.
- An element whose plugin isn't registered, or whose kind its plugin didn't add, renders nothing and reports a warning once, naming the plugin to add.
- When the renderer says `hello`, the runtime reports any registered plugin whose renderer the page can't load.

## A module's renderer

The renderer is `Renderer/src/plugins/<namespace>.ts`, which defines a custom element for each kind: `charts/line` is `<spar-charts-line>`.
Extending `SparElement` (from the renderer bundle) and calling `adoptProperties` keeps properties Swift set before the module loaded:

```ts
import { SparElement } from "../plugin.ts";

class LineChart extends SparElement {
  set points(value: string) { ... }
  connectedCallback() {
    this.adoptProperties("points");
  }
}
customElements.define("spar-charts-line", LineChart);
```

The renderer creates a plugin's elements at once and applies every patch to them, then upgrades them in place when the module defines them, so nothing waits except calls to the element's own methods, which run in order once it's defined.
An element can send Swift events of its own as `CustomEvent`s: a string `detail` arrives as the event's `value`.
See "Plugin elements" in `docs/protocol.md`.

## Where renderers are served

`npm run build` builds each plugin renderer into `Sources/SparNative/Web/plugins/<namespace>.js`, which the desktop host serves from `app://spar/plugins/` and lists in `app://spar/plugins.json`; the page reads that list before it starts the renderer.
The server serves the same files at `/plugins/` and lists them in `/plugins.json`.
The example script builds them into each example's `web/plugins/` and passes the list to `startSpar`.
A module's renderer is downloaded only when one of its elements first appears: an app that never shows a chart never downloads the charts code.

## A module's stylesheet, fonts and chunks

A module that wraps a library may ship more than its script.
Everything it ships sits under `plugins/` and is fetched only when the module is, and none of it is a plugin of its own: the list names only the top-level `<namespace>.js` files.

- **A stylesheet.**
  A renderer that imports a stylesheet gets it built beside its script as `plugins/<namespace>.css`, and the fonts the stylesheet names as `plugins/<namespace>/<name>.woff2`, which the stylesheet refers to by relative paths.
  The script links the stylesheet itself, from `new URL("<namespace>.css", import.meta.url)`, and waits for it before it defines its elements, so no element is drawn without it.
  They are served from the page's own origin (`'self'` on the server, `app:` on the desktop), which the content security policy already allows for styles and fonts.
  A stylesheet that is Spar's own, such as a plugin element's layout, goes in `Renderer/css/` as it does for charts.
- **Chunks.**
  A renderer that loads code with `import()` is split by esbuild: each piece is a chunk in `plugins/<namespace>/`, which the browser fetches when the script first needs it.
  Mermaid is built this way, so a flowchart loads the flowchart's code and not the sequence diagram's.
- **What is served.**
  A plugin's files are `<namespace>.js`, `<namespace>.css`, and the `.js` and `.woff2` files directly in the folder `<namespace>/`.
  The desktop host, the server and `spar-web` serve those and nothing else under `plugins/`: names are plain, a path has at most one folder, and a file of another type is a 404.
  `Tests/SparServerTests/PageAssetsTests` and `Tests/SparNativeTests/AppAssetsTests` check the paths and their types.

## Tests

- `PluginTests` and `RendererConnectionTests`: registration, refusal, unregistered kinds, and an element's attributes, properties, events and content.
- `Renderer/test/plugins.test.ts`: custom element names, one load per plugin, calls that wait for the definition, call validation, and `pluginLoadFailed`.
- `Renderer/browser/plugins.spec.ts`, with the test plugin in `Renderer/test-plugins/`: in Chromium and WebKit, the module isn't requested before its element appears, is requested once, and gets the properties and calls sent before it loaded.
- `Renderer/browser/math-diagrams.spec.ts`: a plugin's stylesheet, fonts and chunks load, in both engines, under the server's own policy.
- `DesktopHostTests`: a plugin renderer loads over `app://` in a real window, once for two elements.
