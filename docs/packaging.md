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
| `Contents/Resources/Assets/` | The app's images, which `Image("name")` draws (`docs/rendering.md`), copied from the `Assets` folder in the product's target's source folder (found with `swift package describe`) with links followed, so the app holds no link to the build machine |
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
`--start-link` opens it on a deep link (`docs/desktop.md`).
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
| `Assets\` | The app's images (`docs/rendering.md`), copied file by file from the `Assets` folder in the product's target's source folder (found with `swift package describe`), reading through links, so the folder holds no link to the build machine |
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

## Linux

`scripts/package-linux.sh` turns an example into a Flatpak on the GNOME runtime: `.build/apps/<Product>.flatpak`, a single-file bundle, made from the Flatpak repository `.build/flatpak/repo`.
It runs wherever `flatpak` is, with Flathub as a remote and Flathub's flatpak-builder installed (`flatpak install flathub org.flatpak.Builder`): the build runs in the GNOME SDK with Flathub's Swift extension, so the machine needs no Swift of its own.
A distribution's own `flatpak-builder` works too where its AppStream tools are new enough; Ubuntu 24.04's aren't.

```sh
scripts/package-linux.sh Workspace --name 'Field Stations' --glyph weather-overcast-symbolic
scripts/package-linux.sh Atlas --glyph mark-location-symbolic --extension 'Stamps=stamps:card'
flatpak install --user .build/apps/Workspace.flatpak
```

The script writes a manifest, `.build/flatpak/<Product>/<app-id>.json`, with one module: the repository, built by the script itself with `--stage` inside the SDK.
Building needs the network, for SwiftPM to fetch the package's dependencies; Flathub's own builders would need them vendored instead.

### What's in the app

| Path | What |
| --- | --- |
| `/app/bin/<Product>` | The release executable, with Swift's runtime and Foundation linked in (`--static-swift-stdlib`) |
| `/app/bin/Spar_SparNative.bundle/` | The page, renderer, stylesheet, font and plugin renderers, beside the executable, where SwiftPM's resource accessor looks for them; the graph inspector's renderer is left out |
| `/app/bin/Assets/` | The app's images, beside the executable where the host looks, copied from the `Assets` folder in the product's target's source folder (found with `swift package describe`) with links followed |
| `/app/bin/extensions.pub`, `/app/lib/<Product>/extensions/<id>.sparextension/` | The publisher's key and the extension bundles, from `--extension <Product>=<id>:<element>,...`, each signed with the key (`docs/extensions.md`) |
| `/app/share/applications/<app-id>.desktop` | The desktop entry, with `--name` as the name the launcher shows |
| `/app/share/icons/hicolor/scalable/apps/<app-id>.svg` | The icon |
| `/app/share/metainfo/<app-id>.metainfo.xml` | The AppStream description software centers show, with `--summary`, `--description`, `--homepage`, `--publisher`, `--license` and `--version`, checked with `appstreamcli validate`, which fails the build on a warning |

GTK 4, WebKitGTK and the rest come from the GNOME runtime, which Flatpak installs once for every app that uses it and updates on its own.
The bundle names Flathub as where to get it.

`--app-id` is the Flatpak's identifier, by default `dev.spar.examples.<Product>`, as on macOS.
Inside a Flatpak the host registers the app under it (`FLATPAK_ID`), so the desktop matches its windows to its entry and icon.

The extensions are signed after the build, in the built app, with the key in `--extension-keys <folder>` (by default `.build/extension-keys`, made there if there's none), so the private key never enters the manifest or the build's cache.
Keep the private key out of the repository and keep it: an app trusts only extensions signed by the key it was packaged with.

The script prints the Swift it built with and the executable's, the app's and the bundle's size; CI adds them to the job's summary.
They're recorded, not budgeted.

### The toolchain

Flathub's Swift extension follows the latest patch release of its Swift for each Freedesktop SDK branch, and replaces it in place, so a build can't pin a patch release.
The build requires the major and minor version in `.swift-version` and reports the patch it built with.

### The icon

The icon is an Adwaita symbolic icon in white on the accent color, drawn as an SVG by `scripts/make-icon-svg.py`, as `make-icon.swift` draws an SF Symbol for macOS and `make-icon.ps1` a Segoe Fluent Icons glyph for Windows.
`--glyph` takes the symbolic icon's name, such as `weather-overcast-symbolic`; the default is `application-x-executable-symbolic`.
`.build/apps/<Product>-icon.svg` keeps a copy.

### The sandbox

The app gets a display (Wayland, or X11 where there's no Wayland), GTK's shared memory and the GPU, and nothing else: file dialogs go through the desktop's portal, which gives the app only the files the user picks.
`--network` lets it use the network.
The menu bar item is a StatusNotifierItem on the session bus, so the manifest also gives `--talk-name=org.kde.StatusNotifierWatcher`, to register with the desktop's tray.
The sandbox can't own the well-known `org.kde.StatusNotifierItem-<pid>-<n>` name, so the item registers by its connection's unique name, which the tray's watchers accept.
The script can't tell whether the app declares a `MenuBarExtra`, since the app is built inside the SDK, so every Flatpak gets the permission; an app without one never uses it.
Without a watcher the page opens as a window, as on a desktop with no tray.

Inside the sandbox, `$XDG_DATA_HOME` is `~/.var/app/<app-id>/data`, so the extensions a user installs go in `~/.var/app/<app-id>/data/<Product>/extensions/`.

### Updates

**Not done yet:** `.build/flatpak/repo` is a Flatpak repository that can be hosted for updates, but it isn't hosted or signed with a GPG key yet.
Once it is, users add it as a remote and Flatpak updates the app with the rest of their apps.

### The launch check

`scripts/check-app.sh <Product>` on Linux installs the bundle for the user and runs it with fresh data, as on a first launch.
It needs an X display, as `xvfb-run` gives, and a D-Bus session.
It waits for the page to be ready and fails if the app quits, its window lacks the app's icon, or the host reports an error or warning.
`--start-link` opens it on a deep link, `--extension <id>` checks that the extension's helper is running from the app, and `--app-id` names a Flatpak packaged with another identifier.

CI's "Package (Linux)" job installs Flatpak and Flathub's flatpak-builder on Ubuntu, packages Workspace and Atlas, with its Stamps extension, checks both, and keeps their bundles and icons as the `linux-apps` artifact.
It needs Flathub, which has outages, so the job runs on every push to main and nightly, and on a pull request or a manual run only when the change touches this packaging (the scripts, the plugins, `Package.swift`, the packaged examples or `ci.yml`); a separate "Changes" job decides that from the diff against `origin/main`'s merge base, and a skipped job doesn't fail the run.
The job caches the Flatpak user installation (`~/.local/share/flatpak`), keyed on the GNOME and Freedesktop branches in `scripts/package-linux.sh` and the week, so a warm run installs nothing from Flathub; it sets `SPAR_FLATPAK_NO_UPDATES`, which makes the script pass `--disable-updates` to flatpak-builder.
The nightly run uses no cache and installs and updates everything from Flathub, so a Flathub or runtime change shows up within a day.

## A desktop app with its own server

A desktop app that shows a Spar server's app can start that server itself, with `RemoteApp.run`'s `server` closure (`docs/server.md`, "A server the app starts").
The package scripts package the app's executable, not a second one, so an app that ships its server beside it adds the server's executable, and SparNative's resource bundle and the `Assets` folder it needs (`scripts/package-server.sh` makes the folder), to its own package:

- **macOS**: in `Contents/Resources` or `Contents/Helpers`, signed with the app, from the inside out, under the hardened runtime.
- **Linux**: in `/app/bin` or `/app/lib/<Product>`, beside the app's executable.
- **Windows**: in the app's folder.
  SparServer doesn't run on Windows, so a Windows app's local server is another program.

The closure finds the server beside its own executable (`Bundle.main`), starts it with a pipe on its standard input that carries the secret, bound to `127.0.0.1` and port 0, reads the port it reports, and returns its address once it answers; `exitWithParent` then ends the server when the app ends, however it ends, and `onParentExit` lets the server stop anything it started first.

In a Flatpak, a server the app starts runs in the app's own sandbox, so the two share its network namespace.
Without `--network`, that namespace is the sandbox's own, which should still have a loopback interface the app can reach the server on; this hasn't been checked, and if it isn't so, the app needs `--network`.

## Servers

`scripts/package-server.sh <Server>` makes a folder to copy to the machine that runs a server (`.build/server/<Server>` unless a folder is given): the release executable (on Linux with Swift's runtime linked in), SparNative's resource bundle beside it, and the app's `Assets` folder, copied from the target's source folder with links followed.
Options after `--` go to `swift build`.
The server finds the `Assets` folder beside its executable (`docs/rendering.md`, "App assets"), so the folder runs from wherever it is put.
Like the other scripts it finds the folder with `scripts/assets-source.sh`, which asks `swift package describe` for the product's target path.
An app that still declares `Assets` as a SwiftPM resource keeps working for one release: its bundle is copied as before, and the script says it is deprecated.
