# Examples and the Wasm backend

`Examples/` holds apps that run in the browser from Swift compiled to WebAssembly:

- **Counter**: one `@State` value, a `Button` and a `Text`.
- **FormDemo**: a `TextField`, a `Toggle`, content shown only while the toggle is on, a `ForEach` list whose items slide in, out and to the top with springs (`docs/motion.md`), an "Edit name…" sheet that Escape can't close while its draft has unsaved changes, and a confirmation dialog before clearing the list; then a plan form with the Forms plugin's currency, percent and date fields (`docs/forms.md`), which Save checks.
- **Atlas**: a `NavigationSplitView` whose sidebar picks a city and whose detail is a `NavigationStack` with a typed path, links, titles, history and deep links; each city's screen lays out a few facts in a row or a column, by the width a `SizeReader` measures.
- **Ledger**: 10,000 transactions in a `Table` from the DataGrid plugin (`docs/datagrid.md`), with sorting, multiple selection and keyboard navigation, rendering only the rows in view; above it, charts from the Charts plugin (`docs/charts.md`) of each month's money in and out, and the balance.
- **Workspace** ("Field Stations"): weather stations with made-up readings, phase 2 in one app. A searchable sidebar of stations; each station's screen has a service form (Forms), a chart of daily highs and lows (Charts) and a sortable table of 1,440 hourly readings (DataGrid), and a second screen of rainfall; an edit sheet that holds unsaved changes against Escape; a Station menu on the desktop and the same buttons in the page, with keyboard shortcuts (⌥⌘N, ⌘E, ⌘⌫ with a confirmation); deep links; and stations that slide in and out. It's also packaged as a macOS app (`docs/packaging.md`).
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

It builds into `.build/wasm`, apart from native builds, and writes the page to `.build/examples/<Product>/web/`.

Plugin renderers from `Renderer/src/plugins/` are built into the page's `plugins/` folder, and the page loads each the first time one of its elements appears; see `docs/plugins.md`.

### The Wasm stack

Every Spar Wasm app needs a larger stack than wasm-ld's default of 64 KB, which has nothing below it: a deep view tree in a debug build overflowed it and silently corrupted the heap.
`Examples/wasm-toolset.json` links with a 1 MB stack placed first in memory, so there's room, and any overflow traps at once instead of corrupting data.
The script passes it with `--toolset`, which applies it to the Wasm link only, not to host tools such as macros; an app built another way needs the same toolset.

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

1. JavaScriptKit's `PackageToJS` plugin compiles the product to Wasm and generates a loader. The script bundles that loader, the renderer and the `uwasi` WASI shim into one `app.js` with esbuild, so the page loads nothing from other servers.
2. The page calls `startSpar({ root, load })`. It puts a host object at `globalThis.__sparHost`, then loads the module.
3. The module's `main` (`App.main()`) installs JavaScriptKit's event loop, which runs Swift tasks on the browser's microtasks, and registers a message handler with the host.
4. When loading is done, the renderer sends `hello`. Swift checks the protocol version and mounts the app.
5. Each frame is handed to the host as an address and a length in Wasm memory. The renderer reads it in place, without a copy, and applies it before the call returns, so no view of the memory outlives a call.
6. Events go back as the JSON messages in `docs/protocol.md`, parsed in Swift by `RendererMessage`, without Foundation.

On macOS, a native build runs the app in a window of its own (`swift run Counter`); `docs/desktop.md` describes that host.
On other platforms, `App.main()` prints that the app needs the Wasm SDK.

## Size

Release builds run Binaryen's `wasm-opt` (`-Os`, and stripping debug info).
The script downloads the pinned version into `.build/tools/` and checks its SHA-256 before using it.

`Examples/wasm-size-budget.json` budgets what a browser downloads: each example's release `.wasm` compressed with brotli at its highest quality, as a server would precompress it.
It records each example's measured compressed size, its budget (the measured size plus 10%), and its raw size for reference.
A release build over its budget fails, locally and in CI.
Most of each binary is fixed cost (the Swift standard library, the runtime and JavaScriptKit): the examples differ by tens of KB compressed, the plugins they use making most of it.
Raising a budget is a deliberate edit to that file, and a commit that grows the binaries on purpose re-baselines them, giving the cause.

What costs most in Wasm, measured:

- Foundation's `FoundationInternationalization` (date and number formatting, `KeyPathComparator`) brings ICU: a small app grows from about 1.2 MB to 11.9 MB compressed.
  Spar formats in the page instead (`docs/forms.md`, `docs/charts.md`).
- `String.contains(_:)` with a string argument, and anything else from Swift's string-processing library (regexes, `firstRange(of:)`, `split(separator:)` with a string), costs about 207 KB compressed (803 KB raw), measured in Workspace's search.
  `lowercased()` costs next to nothing.
  Workspace searches with a few lines of its own instead.

## Tests

`Renderer/browser/examples.spec.ts` drives the examples in Chromium and WebKit: clicks, the toggle, adding and removing list items, and fast typing, checking the field's value and cursor.
Build the examples first, in debug, then run `npm run test:browser`: the tests use development tools that release builds leave out, such as the layout overlay's shortcut.
In CI, the Wasm job builds them in release and checks their budgets, then builds them in debug for the Browser job to test.

In the Wasm build, an input event reaches Swift synchronously and frames follow on a microtask, so Swift never echoes stale text to a field and the typing test can't exercise the `seq` rule.
The headless test with simulated latency covers that rule.
