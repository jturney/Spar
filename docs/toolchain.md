# Toolchain

Spar builds with one pinned toolchain on every platform.
CI fails if the Swift compiler it runs does not match `.swift-version`.

| Tool | Version | Where it is pinned |
| --- | --- | --- |
| Swift | 6.4.2 | `.swift-version`; the `swift:6.4.2-noble` image in CI |
| Swift package tools | 6.4 | `Package.swift` |
| Swift language mode | 6, complete strict concurrency | `Package.swift` |
| macOS deployment target | 14 | `Package.swift` |
| swift-format | ships with the Swift toolchain | `.swift-format` holds the configuration |
| Node | 24 (LTS) | `Renderer/.nvmrc` and `engines` in `Renderer/package.json` |
| TypeScript | 7.0.2 | `Renderer/package.json` |
| esbuild | 0.28.2 | `Renderer/package.json` |
| Playwright | 1.65.1, with its Chromium and WebKit builds | `Renderer/package.json` |
| @types/node | 24.19.2 | `Renderer/package.json` |
| JavaScriptKit | 0.63.0 (Wasm bridge and event loop; only on WASI) | `Package.swift` |
| uwasi | 1.5.2 (WASI shim bundled into the example pages) | `Renderer/package.json` |
| Inter | 4.1, the variable `woff2` (SIL Open Font License) | `Renderer/fonts/` |
| Swift SDK for WebAssembly | 6.4.2, SHA-256 `83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5` | `.github/workflows/ci.yml` |
| Binaryen `wasm-opt` | version_133, SHA-256 pinned per platform | `Renderer/scripts/example.ts` |
| Wasm link settings | a 1 MB stack placed first in memory | `Examples/wasm-toolset.json`, passed with `--toolset` |
| swift-crypto | 5.1.1 (Ed25519 for extension bundles' signatures off Apple's platforms; CryptoKit on them) | `Package.swift` |
| WebView2 SDK | 1.0.4314.35, SHA-256 `90778deb1b77e36292828b4b5833c9255c27533f40e0ddd55891ae718944edc4` (Windows host only) | `scripts/fetch-webview2.ps1` |

## Installing Swift

Install Swift with [swiftly](https://www.swift.org/install/).
Run `swiftly install` in the repo root and it picks up `.swift-version`.
On macOS, the Swift that ships with Xcode also works when its version matches `.swift-version`.

The Swift SDK for WebAssembly must match the compiler version exactly.
Install it from swift.org when you need the Wasm build; `swift sdk list` shows its id.
The SDK's checksum above is of the bundle whose swift.org signature (the "Swift 6.x Release Signing Key", `EF80A866B47A981F`) was verified when it was pinned:

```
swift sdk install https://download.swift.org/swift-6.4.2-release/wasm-sdk/swift-6.4.2-RELEASE/swift-6.4.2-RELEASE_wasm.artifactbundle.tar.gz \
  --checksum 83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5
```

Linking Wasm needs swift.org's toolchain: Xcode's has no `swift-autolink-extract`.
On macOS, install swiftly and the pinned version (`swiftly install 6.4.2`) without changing the default `swift` (`swiftly init --no-modify-profile`); the example script runs it through `swiftly run`.
Native builds keep using whichever `swift` is first on the path.

### On Windows

Install Swift with swift.org's Windows installer for the version in `.swift-version`, with Visual Studio's C++ build tools, as swift.org describes.
The Windows host builds against Microsoft's WebView2 SDK, which isn't kept in the repo: run `pwsh scripts/fetch-webview2.ps1` once, and again after its pin changes.
It downloads the pinned NuGet package, checks its SHA-256, and keeps the headers, the loader DLL for x64 and arm64, and Microsoft's license and notices in `Vendor/WebView2`, which git ignores.
Building on Windows leaves out JavaScriptKit, whose build plugin doesn't compile there; nothing builds for WebAssembly from Windows.
Visual Studio 18's C++ library refuses any clang older than 22, and Swift 6.4.2's is 21, while swift-crypto's BoringSSL has C++ files; so build with Microsoft's switch for that check, until a Swift release brings clang 22:

```
swift build -Xcxx -D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH
```

A package that uses Spar on Windows needs the switch too.

## Changing a version

Bump `.swift-version` and the container tag in `.github/workflows/ci.yml` together.
To move the WebView2 SDK, change the version and SHA-256 in `scripts/fetch-webview2.ps1`, and `SPAR_TARGET_BROWSER_VERSION` in `Sources/CWebView2/webview2.c` to the one its `WebView2EnvironmentOptions.h` defines.
For the renderer, pin exact versions (no `^` or `~`) and commit the updated `package-lock.json`.

## Install scripts

The renderer's `package.json` denies install scripts for every dependency (`allowScripts`).
esbuild's postinstall only validates the platform binary, which npm already installs as an optional dependency, so the build does not need it.

## Renderer tests

`npm test` runs `test/**/*.test.ts` with Node's built-in test runner, which strips the TypeScript types.
`npm run build` type-checks `src/` against the browser's types, then the tests, browser tests and scripts against Node's (`tsconfig.test.json`, with `@types/node` pinned to the Node 24 line).

## Browser tests

`npm run test:browser` runs `browser/*.spec.ts` with Playwright in Chromium and WebKit, against the built `dist/` files, so run `npm run build` first.
Install the browsers once with `npx playwright install chromium webkit`; they go to Playwright's cache outside the repo (`~/Library/Caches/ms-playwright` on macOS), about 900 MB for both.
CI installs them with `--with-deps`, which also installs the system libraries they need on Ubuntu.
