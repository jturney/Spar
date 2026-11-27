# WebView2 SDK

The Windows host builds against Microsoft's WebView2 SDK, which isn't kept in the repo.
`scripts/fetch-webview2.ps1` downloads the pinned version from NuGet, checks its SHA-256, and puts here what the host uses:

- `include/`: `WebView2.h` and `WebView2EnvironmentOptions.h`, which only the `CWebView2` shim includes;
- `x64/` and `arm64/`: `WebView2Loader.dll`, which the host loads at runtime;
- `LICENSE.txt` and `NOTICE.txt`, Microsoft's license and third-party notices, which ship with any app that ships the loader;
- `VERSION`, the version fetched.

The host looks for `WebView2Loader.dll` next to the app's executable first, where a packaged app keeps it, and then here, for development and tests.
Nothing is linked, so Spar stays usable as a package dependency.
The WebView2 Runtime itself is part of Windows 11 and current Windows 10.
