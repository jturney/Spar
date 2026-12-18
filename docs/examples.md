# Examples and the Wasm backend

`Examples/` holds apps that run in the browser from Swift compiled to WebAssembly:

- **Counter**: one `@State` value, a `Button` and a `Text`, with two pictures from its `Assets` folder (`Image("counter-mark.png")` and `Image(decorative: "counter-divider.svg")`), which every backend serves, and which its manifest excludes from resources so its Wasm build has no resource bundle (`npm run example -- Counter` fails if SwiftPM generates a resource bundle accessor for it, and `wasm-resources.test.ts` covers the check) and which CI's packaging jobs carry.
- **FormDemo**: a `TextField`, a `Toggle`, content shown only while the toggle is on, a `ForEach` list whose items slide in, out and to the top with springs (`docs/motion.md`), an "Edit name…" sheet that Escape can't close while its draft has unsaved changes, and a confirmation dialog before clearing the list; then a plan form with the Forms plugin's currency, percent and date fields (`docs/forms.md`), which Save checks; and a text file it opens and reads a few bytes at a time, and notes it saves in pieces (`docs/files.md`); and a scroll view of chapters whose binding follows the chapter at its top and scrolls to one the app sets (`docs/layout.md`, "ScrollView").
- **Atlas**: a `NavigationSplitView` whose sidebar picks a city and whose detail is a `NavigationStack` with a typed path, links, titles, history and deep links; each city's screen lays out a few facts in a row or a column, by the width a `SizeReader` measures. `AtlasServer` runs it on a server, with Stamps as a helper there (`docs/server.md`).
- **Ledger**: a subtitle in the secondary text style and the last month's change in the positive or negative one, with its arrow; a `GroupBox` for each quarter with its net total, and what came in and went out, a sparkline of its balance, and its spending as a `DisclosureGroup` that opens to show it by payee; 10,000 transactions in a `Table` from the DataGrid plugin (`docs/datagrid.md`), with sorting, multiple selection and keyboard navigation, rendering only the rows in view; above it, charts from the Charts plugin (`docs/charts.md`) of each month's money in and out, and the balance.
- **Workspace** ("Field Stations"): weather stations with made-up readings, phase 2 in one app. A searchable sidebar of stations; each station's screen has a service form (Forms), a chart of daily highs and lows (Charts) and a sortable table of 1,440 hourly readings (DataGrid), and a second screen of rainfall; a field kit screen whose pieces move between two places by dragging, or from the keyboard, where a full van refuses another piece and says why as the drag starts; an edit sheet that holds unsaved changes against Escape; a Station menu on the desktop and the same buttons in the page, with keyboard shortcuts (⌥⌘N, ⌘E, ⌘⌫ with a confirmation); deep links; and stations that slide in and out. It's also packaged as a macOS app (`docs/packaging.md`), `WorkspaceServer` runs it on a server, and `WorkspaceRemote` is a desktop app that shows it from one, or, with `--spawn-server`, from a `WorkspaceServer` it starts itself (`docs/server.md`).
- **Stamps**: an extension (`docs/extensions.md`): a card that shows the city it's given and stamps it on request, telling the app each time.
  Building Atlas builds it into Atlas's `web/extensions/`, with its index.

## Running one

```
cd Renderer
npm ci
npm run example -- Counter --serve
```

Then open http://localhost:8080.
Add `--release` for an optimized build, `--port <n>` for another port, and `--log-renders` to log each view that re-renders, and why, to the browser console.
The page is served on localhost only.

The script needs:

- the swift.org Swift toolchain at the version in `.swift-version`. Xcode's toolchain can't link Wasm because it has no `swift-autolink-extract`, so on macOS the script runs `swiftly run swift … +<version>`. Set `SPAR_SWIFT` to use another `swift` command;
- the Swift SDK for WebAssembly of the same version (`swift sdk install`; see `docs/toolchain.md`). Set `SPAR_WASM_SDK` to use another SDK id.

The script runs the `spar-web` command below, building into `.build/wasm`, apart from native builds, and writing the page to `.build/examples/<Product>/web/`.

## Building your own app for the browser

A package that depends on Spar builds any of its executable products for the browser with Spar's `spar-web` command, with no Node and no other dependency:

```
swift package --swift-sdk swift-6.4.2-RELEASE_wasm --allow-writing-to-package-directory \
  spar-web --product MyApp
```

It needs the same toolchain and SDK as the examples; on macOS, run it as `swiftly run swift package … +6.4.2`.
It writes the page to `.build/spar-web/MyApp/`, which any static file server can serve.
Its options:

- `--release`: an optimized build, without the development tools or the modules' DWARF debug information.
  The `name` section stays, so a stack trace still names Swift's functions.
- `--output <directory>`: where to write the page instead, relative to the package.
  Outside the package, also pass `--allow-writing-to-directory <directory>` to `swift package`.
- `--extension <Product>=<id>`: compiles an extension product too, into `extensions/<id>/`, and lists it with its SHA-256 in `extensions.json` (`docs/extensions.md`).
  Repeat it for each.
  The page checks each module's hash before it runs it, which needs a secure context: `localhost` or HTTPS.
- `--log-renders`: logs each view that re-renders, and why, to the browser console.

If the product's executable target has an `Assets` folder (`docs/rendering.md`, "App assets"), its plain-named images are copied to `assets/`, and `assets/assets.json` records their sizes, read from their headers, which `spar-browser.js` hands to the app so `Image("name")` lays out before it loads.
Files that are not plain-named images, and links that leave the folder, are skipped with a message.

The page is `index.html`, the app's module, `spar-browser.js`, `spar.css` with its font, and the plugin renderers in `plugins/`, which the page loads each the first time one of its elements appears (`docs/plugins.md`).
`index.html` names what the page loads in its `#spar-page` element, which `spar-browser.js` reads.
Rerunning the command replaces what it wrote, emptying only its own `plugins/` and `extensions/` folders.

`spar-browser.js` is the renderer, the `uwasi` WASI shim and JavaScriptKit's loader in one file, so the page loads nothing from other servers.
`npm run build` writes it into `Plugins/SparWeb/Page/`, and a renderer test fails if it differs from a fresh build.
The loader that JavaScriptKit's `PackageToJS` plugin generates is the same for every product but for the module's name, so Spar keeps one copy in `Renderer/vendor/javascriptkit/`; the Wasm job in CI regenerates it with `node scripts/javascriptkit-loader.ts --check` and fails if a JavaScriptKit upgrade changed it.

### How it links

`spar-web` compiles and links with JavaScriptKit's settings (the standard library linked statically, and a reactor, whose `main` the loader calls), and with a larger stack than wasm-ld's default of 64 KB, which has nothing below it: a deep view tree in a debug build overflowed it and silently corrupted the heap.
The stack is 1 MB, placed first in memory, so there's room, and any overflow traps at once instead of corrupting data.
The command passes these settings itself, so an app's package declares nothing for them.

## How it fits together

An app is a type that conforms to `App`, marked `@main`, whose `body` lists its scenes:

```swift
@main
struct CounterApp: App {
    var body: some Scene {
        WindowGroup("Counter") { Counter() }
    }
}
```

In the browser, the page shows the first `WindowGroup` without a value type.

1. `spar-web` compiles the product to Wasm and writes the page, whose `spar-browser.js` holds the renderer and JavaScriptKit's loader.
2. The page script calls `startSpar({ root, load })`. It puts a host object at `globalThis.__sparHost`, then loads the module.
3. The module's `main` (`App.main()`) installs JavaScriptKit's event loop, which runs Swift tasks on the browser's microtasks, and registers a message handler with the host.
4. When loading is done, the renderer sends `hello`. Swift checks the protocol version and mounts the app.
5. Each frame is handed to the host as an address and a length in Wasm memory. The renderer reads it in place, without a copy, and applies it before the call returns, so no view of the memory outlives a call.
6. Events go back as the JSON messages in `docs/protocol.md`, parsed in Swift by `RendererMessage`, without Foundation.

On macOS, a native build runs the app in a window of its own (`swift run Counter`); `docs/desktop.md` describes that host.
On other platforms, `App.main()` prints that the app needs the Wasm SDK.

## Size

Release builds are the Swift compiler's optimized builds, with the DWARF debug information (every `.debug_` custom section) left out; nothing else, such as Binaryen's `wasm-opt`, shrinks them.
A release build of an example fails if a debug section is left.

`Examples/wasm-size.json` records what a browser downloads: each example's release `.wasm` compressed with brotli at its highest quality, as a server would precompress it, and its raw size.
A release build updates it; sizes are recorded, not budgeted.
Most of each binary is fixed cost (the Swift standard library, the runtime and JavaScriptKit): the examples differ by tens of KB compressed, the plugins they use making most of it.

What costs most in Wasm, measured:

- Foundation's `FoundationInternationalization` (date and number formatting, `KeyPathComparator`) brings ICU: a small app grows from about 1.2 MB to 11.9 MB compressed.
  Spar formats in the page instead (`docs/forms.md`, `docs/charts.md`).
- `String.contains(_:)` with a string argument, and anything else from Swift's string-processing library (regexes, `firstRange(of:)`, `split(separator:)` with a string), costs about 207 KB compressed (803 KB raw), measured in Workspace's search.
  `lowercased()` costs next to nothing.
  Workspace searches with a few lines of its own instead.

## Tests

`Renderer/browser/examples.spec.ts` drives the examples in Chromium and WebKit: clicks, the toggle, adding and removing list items, and fast typing, checking the field's value and cursor.
Build the examples first, in debug, then run `npm run test:browser`: the tests use development tools that release builds leave out, such as the layout overlay's shortcut.
In CI, the Wasm job builds them in release, reporting their sizes, then builds them in debug for the Browser job to test.

`Renderer/browser/web-downstream.spec.ts` checks the `spar-web` command as another package uses it: `Tests/WebDownstream` is a package that depends on Spar, with an app and an extension, and the Wasm job builds it with the command for the test to open.

In the Wasm build, an input event reaches Swift synchronously and frames follow on a microtask, so Swift never echoes stale text to a field and the typing test can't exercise the `seq` rule.
The headless test with simulated latency covers that rule.
