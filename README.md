# Spar

Spar is a SwiftUI-style declarative UI framework written in Swift.
You write views the way you would in SwiftUI, and Spar renders them through a patch stream to the DOM: in a system web view on the desktop, or as WebAssembly in the browser.
The same Swift code runs in both.

```swift
import SparUI

struct Counter: View {
    @State private var count = 0

    var body: some View {
        VStack(spacing: 12) {
            Text("Count: \(count)")
                .font(.title.monospacedDigit())
            Button("Increment") { count += 1 }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@main
struct CounterApp: App {
    var body: some Scene {
        WindowGroup("Counter") { Counter() }
    }
}
```

## Where it runs

The same app, Workspace from `Examples/`, on each platform:

| macOS | Linux |
| --- | --- |
| <img src="docs/images/workspace-macos.png" alt="Workspace in a macOS window" width="420"> | <img src="docs/images/workspace-linux.png" alt="Workspace in a GTK window on Linux" width="420"> |
| **Windows** | **Browser** |
| <img src="docs/images/workspace-windows.png" alt="Workspace in a Win32 window on Windows" width="420"> | <img src="docs/images/workspace-browser.png" alt="Workspace as WebAssembly in the browser" width="420"> |

| Platform | Host |
| --- | --- |
| macOS | AppKit with `WKWebView` |
| Linux | GTK 4 with WebKitGTK |
| Windows | Win32 with WebView2 |
| Browser | Swift compiled to WebAssembly |

On each desktop, scenes, windows, menus, sheets and file panels follow the platform's conventions.

## Trying it

Spar needs Swift 6.4.2 (see `.swift-version`).
On the desktop:

```sh
swift run Counter
```

In the browser, which also needs the Swift SDK for WebAssembly and Node.js:

```sh
cd Renderer
npm ci
npm run example -- Counter --serve
```

Then open http://localhost:8080.
`docs/examples.md` describes the other examples (forms, navigation, a data grid, charts, an extension) and `docs/toolchain.md` the toolchain setup.

## Using it

Add the package and depend on the `SparUI` product:

```swift
.package(url: "https://github.com/jturney/Spar.git", branch: "main"),
```

Optional plugins are separate products: `SparForms`, `SparDataGrid` and `SparCharts`.
`SparDevTools` adds development tools, `SparUpdates` handles macOS app updates, and `SparHeadless` renders views without a host, for tests.

To build your app for the browser, run Spar's `spar-web` command with the Swift SDK for WebAssembly; it writes a page any static file server can serve, and needs no Node.js:

```sh
swift package --swift-sdk swift-6.4.2-RELEASE_wasm --allow-writing-to-package-directory \
  spar-web --product MyApp
```

`docs/examples.md` describes its options.

To run an app's Swift on a server as well, put its `App` in a library that depends on `SparApp` (SparUI without the hosts), and run it with `SparServer` (`docs/server.md`); extensions import `SparApp` too.

## How it's built

- The core depends only on the Swift standard library, Foundation and Observation.
- Swift 6 language mode with complete strict concurrency; the view graph and runtime run on the main actor.
- Views read design tokens only, so a theme changes every component.
- The wire format between the runtime and the renderer is versioned and specified in `docs/protocol.md`.

The `docs/` folder covers each part: layout, rendering, theming, the desktop hosts, saved settings, server mode, plugins, motion, extensions, packaging and developer tools.

## Status

Spar is under active development, and its APIs may still change.

## License

Spar is licensed under the Apache License, Version 2.0. See `LICENSE`.
