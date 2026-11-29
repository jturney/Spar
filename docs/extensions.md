# Extensions

An extension is an isolated plugin, loaded at run time: it runs its own Spar runtime and renders into a slot an app gives it.
Its elements take a `Codable` input and send `Codable` events, and nothing else crosses between the app and the extension: no bindings, closures or environment.
That suits self-contained pieces, such as a report or a tool panel; pieces that compose with an app's own views, such as form fields, are modules (`docs/plugins.md`).

In the browser, each extension is a Wasm module of its own; on the desktop and on a server, it's a signed helper process.
Either way, it loads the first time one of its slots appears, once for all of them.

## Writing one

An extension is an executable whose `@main` type conforms to `Extension`, importing `SparApp`, which runs it in the browser or as a helper and links no desktop toolkit, so its helper runs on a server too:

```swift
struct StampInput: Codable {
    var city: String
}

enum StampEvent: Codable {
    case stamped(city: String)
}

@main
struct Stamps: Extension {
    static let id = "stamps"

    static func register(in registry: inout ExtensionRegistry) {
        registry.addElement("card", input: StampInput.self, event: StampEvent.self) { input, emit in
            StampCard(city: input.city, onStamp: { emit(.stamped(city: input.city)) })
        }
    }
}
```

- `id` and each element's name match `[a-z][a-z0-9-]*`; an app shows the element as `stamps/card`.
- `protocolVersions` defaults to the protocol version of the Spar it's built with.
- Each slot is one instance, with its own runtime.
  It shows nothing until its first input, then the element's view for the latest input.
  A new input re-renders the same view, so its `@State` survives; the instance ends when its slot leaves the page.
- `emit` encodes an event as JSON and sends it to the app.
- Inputs and events are encoded with Spar's own JSON coding, as navigation paths are: an enum case is an object keyed by its name (`{"stamped":{"city":"Kyoto"}}`).
  A small package can define the types for both sides; an app can also read the JSON itself.

`Examples/Stamps` is a small extension: a card that shows the city it's given and stamps it on request, telling the app each time.

## Using one from an app

```swift
ExtensionView("stamps/card", input: StampInput(city: city)) { (event: StampEvent) in
    lastStamp = event
}
```

- Each `ExtensionView` is one instance.
  A new input re-renders it and keeps its state; a different element starts a new instance, and the instance ends when the view leaves.
- It fills the space it's offered, with size containment as `SizeReader` has, so what the extension shows never changes the app's layout: size it with frames.
- `onStatus` reports `.loading`, `.ready` after the instance's first frame, or `.failed(reason)`, where the reason names the extension and the problem.
- In the patch stream it's a slot, as "Extension slots" in `docs/protocol.md` describes.

## Loading them in the browser

The page loads extensions listed in an index, `extensions.json`, on its own origin:

```json
{
  "stamps": {
    "module": "extensions/stamps/Stamps.wasm",
    "sha256": "9231bfc523f04e7bce84635083c3088c2a0810786ed1295bb66f3a47043604e7"
  }
}
```

`startSpar` takes the index's URL and a function that instantiates a Spar module, as the `init` PackageToJS generates does when given `{ module }`:

```js
startSpar({
  root: document.getElementById("app"),
  load: () => init(),
  extensions: { index: "./extensions.json", instantiate: (module) => init({ module }) },
});
```

When a slot for an extension first appears, the page:

1. fetches the index, once, and refuses an extension it doesn't list, or a module on another origin;
2. fetches the module and refuses it unless its SHA-256 matches the index's;
3. compiles it and instantiates it with the page's own loader, so the only code fetched for an extension is its hashed Wasm;
4. checks what the module says it is, when it starts: an extension (not an app), with the id the index gave, speaking a protocol version the page speaks.

Each extension loads once for all its slots.
Modules start one at a time, since each finds its host object at `globalThis.__sparHost` while it starts.
A failure at any step fails every slot of that extension, with the reason in its status, for example `extension "stamps" speaks protocol 1...1, but this app speaks 2...3`.

Then the page opens a session for each slot, as "Extension instance sessions" in `docs/protocol.md` describes, rendering into a `div.spar-extension-root` it adds inside the slot.
The app's own runtime never sees the instance's frames.

An exception thrown when the page hands an extension a message, such as a trap in its Wasm, marks the extension crashed: every one of its slots fails, and new ones fail at once, while the app keeps working.

## On the desktop

An extension is a bundle, `<id>.sparextension`, holding its helper executable and `manifest.json`; on macOS:

```text
stamps.sparextension/
  Contents/
    Info.plist                 CFBundleExecutable names the helper; package type BNDL
    MacOS/Stamps               the helper
    Resources/manifest.json    { "id": "stamps", "protocol": [3, 3], "elements": ["card"], "executable": "Stamps" }
```

It's a bundle so that its signature seals the manifest along with the helper's code, and so that macOS's strict signature check and notarization accept an app that ships it in `Contents/PlugIns/`; a plain folder there fails both.
`scripts/package-macos.sh --extension` builds and signs one (`docs/packaging.md`).

The host looks for it in the app's `Contents/PlugIns/`, for extensions shipped with the app, then in `~/Library/Application Support/<App>/Extensions/`, for those installed later.
When the page first asks for an extension, at `app://spar/extensions/<id>.json`, the host:

1. checks the bundle's code signature, which covers the helper and every file beside it, against a requirement: by default, signed by the app's own team (`anchor apple generic and certificate leaf[subject.OU] = "<team>"`), so an app that isn't signed by a team runs no extensions; nothing in the bundle is read before this check passes;
2. checks the manifest's protocol range shares a version with its own (2 to 3: an extension built for v2 still runs);
3. launches the helper, which says what it is, and checks that against the manifest;
4. answers with what the helper said, or with status 403 or 404 and the reason.

The reasons name the extension and the problem: it isn't signed, isn't signed by the app's team, or has an invalid signature because its helper or manifest changed after it was signed; or it speaks another protocol, or isn't installed.
The host also reports the reason as a warning, once per extension, so it's in the app's log and the launch checks (`docs/packaging.md`) fail on it.

One helper runs per extension for the whole app, serving every window's instances.
The page's sessions reach it as `docs/desktop.md` ("Transport") describes, and the host relays them over the helper's standard input and output without reading the frames.
Each record there is a type byte, a 4-byte little-endian payload length, and the payload:

| Type | Direction | Payload |
| --- | --- | --- |
| `0x01` | helper → host | What the extension is, once at start: `{"id":…,"protocol":[low,high],"elements":[…]}` |
| `0x02` | host → helper | An instance's id, a zero byte, and a message from its renderer |
| `0x03` | helper → host | An instance's id, a zero byte, and an encoded frame for its renderer |

The helper knows each instance as `<window>-<session>`, since every page numbers its own sessions; its reports go to standard error, which the host reports as warnings.
It exits when its standard input closes, so it never outlives the app.
If it exits while it's running, every slot it serves fails with the reason, such as `extension "stamps" was killed by signal 9`, and the app keeps working; a later slot for it fails at once.

### On Linux and Windows

No OS signature covers a folder there, so an extension bundle carries a Spar bundle signature instead, and the bundle is flat:

```text
stamps.sparextension/
  manifest.json      { "id": "stamps", "protocol": [3, 3], "elements": ["card"], "executable": "Stamps.exe" }
  Stamps.exe         the helper (Stamps on Linux)
  signature.json     every other file's SHA-256, and the publisher's Ed25519 signature over that list
```

The list in `signature.json` names every file in the bundle but itself, by its path with `/` between folders, with its SHA-256; the signature is over a first line, `spar-bundle-signature-v1`, then one line per file, sorted by path, of its hash, two spaces and its path.
A link, or anything else that isn't a file or a folder, is refused.

The app is packaged with its publisher's public key, as `extensions.pub` beside its executable.
Before the host interprets anything in a bundle, it checks that the signature is valid for the list with that key, and that the list names exactly the bundle's files, each with its contents' hash; then it reads the manifest, checks the protocol range, and launches the helper, as on macOS.
The reasons name the extension and the problem: it isn't signed, isn't signed by this app's publisher, or has an invalid signature because a file was added, removed or changed after it was signed.
An app packaged without a key runs no extensions, and says why, as an app signed ad hoc does on macOS.

The host looks for extensions shipped with the app beside it, in `Extensions\` on Windows and in `../lib/<App>/extensions/` on Linux, then for those installed later in the user's data, `%LOCALAPPDATA%\<App>\Extensions\` on Windows and `$XDG_DATA_HOME/<App>/extensions/` (by default `~/.local/share/<App>/extensions/`) on Linux.
In a Flatpak, `$XDG_DATA_HOME` is the app's own `~/.var/app/<app-id>/data` (`docs/packaging.md`).

`spar-sign`, a tool in the package, makes the keys and the signatures:

```sh
swift run spar-sign keys .build/extension-keys            # once; prints the public key
swift run spar-sign sign stamps.sparextension .build/extension-keys/ed25519-private.key
swift run spar-sign verify stamps.sparextension "$public_key"
```

The private key is base64 in a file only its owner reads, kept out of the repository.
Unlike macOS, which checks a helper's signature again as it runs, the host checks the bundle just before it launches the helper: a process that can change the user's own extensions folder in between already runs as the user, and an extension shipped with the app is in its install folder, which the user can't change.

### On a server

A Spar server runs extensions as helpers too, one set per session, from a folder of flat bundles sealed with the publisher's key, on Linux and macOS servers alike; the page reaches them over its WebSocket (`docs/server.md`, "Extensions").

## Building them

`swift package spar-web --product <App> --extension <Product>=<id>` builds an extension with the app, into the page's `extensions/<id>/`, and writes `extensions.json` with each module's SHA-256 (`docs/examples.md`).
`npm run example -- <Product>` passes the extensions an example uses, listed in `Renderer/scripts/example.ts`.
Atlas uses Stamps.
In release builds, each extension's compressed size is recorded in `Examples/wasm-size.json`, as an app's is.
