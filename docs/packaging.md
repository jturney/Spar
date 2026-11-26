# Packaging for macOS

`scripts/package-macos.sh` turns an example into a signed macOS app, `.build/apps/<Product>.app`, from the same Swift code that runs in the browser.

```sh
scripts/package-macos.sh Workspace --name "Field Stations" --symbol cloud.sun.rain
scripts/check-app.sh Workspace
```

## What's in the app

| Path | What |
| --- | --- |
| `Contents/MacOS/<Product>` | The release executable |
| `Contents/Resources/Spar_SparHost.bundle` | The host's page, renderer, stylesheet, font and plugin renderers, as SwiftPM builds them; the graph inspector's renderer is left out |
| `Contents/Resources/AppIcon.icns` | The icon: an SF Symbol in white on the accent color, drawn by `scripts/make-icon.swift` |
| `Contents/Frameworks/` | Frameworks the product links, such as Sparkle, with an rpath to find them |
| `Contents/PlugIns/<id>.sparextension` | Extension bundles, from `--extension <Product>=<id>:<element>,...` (`docs/extensions.md`) |
| `Contents/Info.plist` | Name, bundle id, version and build, minimum macOS 14, and the update feed when there is one |

The script records each app's size, its executable and the whole app on disk, in `Examples/desktop-size.json`.
The sizes are recorded, not budgeted.

## Signing

Everything is signed from the inside out with the hardened runtime: Sparkle's helpers, the frameworks, each extension bundle, then the app; then `codesign --verify --deep --strict` checks the result.

- **By default**, the identity is the Mac's **Apple Development** certificate, found by its team in the keychain and never named in the repository.
  That's enough to run the app here, and for its extensions to pass the host's check that they're signed by the app's own team.
- **With no identity**, the app is signed ad hoc: it runs, but it checks no extensions, so it runs none.
- **For distribution**, `--developer-id` signs with a **Developer ID Application** identity, with a secure timestamp, and `--notarize <profile>` submits the app to Apple's notary service with `notarytool`'s keychain profile, waits, and staples the ticket.

**Blocked:** this Mac has no Developer ID Application identity yet, so the distribution steps can't run: `--developer-id` fails and says so, and without it the script reports the app as not notarized.
Once Jet's Developer ID is set up, `xcrun notarytool store-credentials <profile>` once, then `--developer-id --notarize <profile>`.

## The launch check

`scripts/check-app.sh <Product>` launches the packaged app, waits for its window, and fails if it quits or the host reports an error or warning, such as a file the page asked for that the bundle doesn't have.
It shows the window briefly and quits the app.

## Updates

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
