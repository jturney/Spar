# Packaging

Each desktop platform has a package script, which turns an example into an app from the same Swift code that runs in the browser, and a launch check, which runs the packaged app and fails on any problem the host reports.

## macOS

`scripts/package-macos.sh` turns an example into a signed macOS app, `.build/apps/<Product>.app`.

```sh
scripts/package-macos.sh Workspace --name "Field Stations" --symbol cloud.sun.rain
scripts/check-app.sh Workspace
```

### What's in the app

| Path | What |
| --- | --- |
| `Contents/MacOS/<Product>` | The release executable |
| `Contents/Resources/Spar_SparNative.bundle` | The page, renderer, stylesheet, font and plugin renderers, as SwiftPM builds them; the graph inspector's renderer is left out |
| `Contents/Resources/AppIcon.icns` | The icon: an SF Symbol in white on the accent color, drawn by `scripts/make-icon.swift` |
| `Contents/Frameworks/` | Frameworks the product links, such as Sparkle, with an rpath to find them |
| `Contents/PlugIns/<id>.sparextension` | Extension bundles, from `--extension <Product>=<id>:<element>,...` (`docs/extensions.md`) |
| `Contents/Info.plist` | Name, bundle id, version and build, minimum macOS 14, and the update feed when there is one |

The script records each app's size, its executable and the whole app on disk, in `Examples/desktop-size.json`.
The sizes are recorded, not budgeted.

### Signing

Everything is signed from the inside out with the hardened runtime: Sparkle's helpers, the frameworks, each extension bundle, then the app; then `codesign --verify --deep --strict` checks the result.

- **By default**, the identity is the Mac's **Apple Development** certificate, found by its team in the keychain and never named in the repository.
  That's enough to run the app here, and for its extensions to pass the host's check that they're signed by the app's own team.
- **With no identity**, the app is signed ad hoc: it runs, but it checks no extensions, so it runs none.
- **For distribution**, `--developer-id` signs with a **Developer ID Application** identity, with a secure timestamp, and `--notarize <profile>` submits the app to Apple's notary service with `notarytool`'s keychain profile, waits, and staples the ticket.

**Blocked:** this Mac has no Developer ID Application identity yet, so the distribution steps can't run: `--developer-id` fails and says so, and without it the script reports the app as not notarized.
Once Jet's Developer ID is set up, `xcrun notarytool store-credentials <profile>` once, then `--developer-id --notarize <profile>`.

### The launch check

`scripts/check-app.sh <Product>` launches the packaged app, waits for its window, and fails if it quits or the host reports an error or warning, such as a file the page asked for that the bundle doesn't have.
It shows the window briefly and quits the app.

### Updates

Apps that want updates use the `SparUpdates` module, which adds **Check for Updates…** to the app menu with Sparkle 2:

```swift
WindowGroup("Field Stations") { ... }
    .commands { UpdateCommands() }
```

In the browser the command is empty.
On macOS it's disabled, and Sparkle never starts, unless the app's `Info.plist` names a feed and its key, which the package script writes:

```sh
key=$(swift scripts/updates.swift keys .build/updates/keys)   # once; prints the public key
scripts/package-macos.sh Workspace --version 1.0.1 --build 2 \
    --feed https://example.com/workspace/appcast.xml --ed-key "$key"
swift scripts/updates.swift appcast .build/apps/Workspace.app https://example.com/workspace \
    .build/updates/keys/ed25519-private.key .build/updates/feed
swift scripts/updates.swift verify .build/updates/feed "$key"
```

- The Ed25519 key pair lives in a file, `ed25519-private.key`, never in the keychain; keep the private key secret, since it signs every update, and keep it: an app only accepts updates signed by the key it shipped with.
- `appcast` zips the app with `ditto`, signs the archive, and writes `appcast.xml` offering it; Sparkle compares `--build` numbers, so each release needs a higher one.
- `verify` checks the archive against the appcast's signature, as Sparkle does before installing.
- Automatic checks are off (`SUEnableAutomaticChecks`); checking is the user's choice from the menu.

Where the feed is hosted, and signing real releases, wait on the Developer ID: Sparkle won't install an update whose code signature doesn't match the running app's.

## Windows

`scripts/package-windows.ps1` turns an example into a Windows app: the folder `.build\apps\<Product>\`, which runs from wherever it's unzipped, and `.build\apps\<Product>.zip` of it.
It runs on Windows, with the WebView2 SDK fetched (`scripts/fetch-webview2.ps1`).

```powershell
./scripts/package-windows.ps1 Workspace -Name 'Field Stations' -Glyph E753
./scripts/package-windows.ps1 Atlas -Glyph E774 -Extension 'Stamps=stamps:card'
./scripts/check-app.ps1 Workspace
```

### What's in the folder

| Path | What |
| --- | --- |
| `<Product>.exe` | The release executable, with the icon and the version embedded |
| `Spar_SparNative.bundle\` | The page, renderer, stylesheet, font and plugin renderers, as SwiftPM builds them; the graph inspector's renderer is left out |
| `*.dll` | The DLLs the executable imports, and those they import: Swift's runtime and Foundation, from the folders on `PATH` where Swift's installer puts them, and the C++ runtime, from Visual Studio's redistributable files |
| `WebView2Loader.dll` | WebView2's loader, from the SDK |
| `extensions.pub`, `Extensions\<id>.sparextension\` | The publisher's key and the extension bundles, from `-Extension <Product>=<id>:<element>,...`; each bundle carries the DLLs its helper imports and is signed with the key (`docs/extensions.md`) |

Windows has no system Swift runtime, so the folder carries its own, found by reading each executable's import tables rather than copied wholesale.
It relies on the WebView2 Runtime, which Windows 10 and 11 install and keep up to date; without it, the host reports that the WebView2 Runtime isn't installed and where to get it.

The publisher's key pair is in `-ExtensionKeys <folder>`, by default `.build\extension-keys`, made there if there's none.
Keep the private key out of the repository and keep it: an app trusts only extensions signed by the key it was packaged with.

The script prints the executable's, the folder's and the zip's size; CI adds them to the job's summary.
They're recorded, not budgeted.

### The icon and the version

Windows reads an app's icon and version from its executable, so the script writes both into it as resources.

- **The icon** is a Segoe Fluent Icons glyph in white on the accent color, drawn by `scripts/make-icon.ps1` at each size Windows shows, from 16 to 256 pixels, as `make-icon.swift` draws an SF Symbol for macOS.
  `-Glyph` takes the glyph's code point in hex, from Microsoft's "Segoe Fluent Icons font" page, such as `E753` for Cloud; the default is `E71D`, All apps.
  On Windows 10, which lacks the font, it draws from Segoe MDL2 Assets, which has most of the same glyphs.
  The host's windows show it in the title bar, the taskbar and Alt+Tab, and `.build\apps\<Product>-icon.png` keeps the 256-pixel one.
- **The version** is `-Version` (default `1.0.0`) with `-Build` as its fourth part (default: the number of commits).
  `-Name` is the description that Task Manager and Start show, and `-Publisher` the company Explorer shows.

### Signing

The folder isn't code-signed: Windows runs it, but SmartScreen warns about a downloaded app from an unknown publisher until the publisher's reputation builds up.
An MSIX package, which installs and updates through Windows' App Installer, needs a code-signing certificate that Windows trusts.

**Not done yet:** there's no code-signing certificate yet, so neither the executables nor an MSIX are signed, and there's no MSIX.
Once there is one, an OV certificate or Azure Trusted Signing, `signtool` signs the executables and an MSIX can be made from the same folder.

### The launch check

`scripts/check-app.ps1 <Product>` launches the packaged app with `PATH` cut to Windows' own folders and a fresh `%LOCALAPPDATA%`, as on a machine that has never had Swift or the app, so a DLL the folder lacks fails it.
It waits for the page to be ready and fails if the app quits, its window lacks the app's icon, or the host reports an error or warning, such as an extension the host refused.
`-StartLink` opens it on a deep link (`docs/desktop.md`), such as a screen that shows an extension, and `-Extension <id>` then checks that the extension's helper is running from the bundle in the app's folder.
It shows the window briefly and quits the app.

CI's "Package (Windows)" job packages Workspace and Atlas, with its Stamps extension, checks both, and keeps their zips and icons as the `windows-apps` artifact.
