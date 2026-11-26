# Extensions

An extension is an isolated plugin, loaded at run time: it runs its own Spar runtime and renders into a slot an app gives it.
Its elements take a `Codable` input and send `Codable` events, and nothing else crosses between the app and the extension: no bindings, closures or environment.
That suits self-contained pieces, such as a report or a tool panel; pieces that compose with an app's own views, such as form fields, are modules (`docs/plugins.md`).

In the browser, each extension is a Wasm module of its own; on macOS, it's a signed helper process.
Either way, it loads the first time one of its slots appears, once for all of them.

## Writing one

An extension is an executable whose `@main` type conforms to `Extension`:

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
4. checks what the module says it is, when it starts: an extension (not an app), with the id the index gave, speaking the page's protocol version.

Each extension loads once for all its slots.
Modules start one at a time, since each finds its host object at `globalThis.__sparHost` while it starts.
A failure at any step fails every slot of that extension, with the reason in its status, for example `extension "stamps" speaks protocol 1...1, but this app speaks 2`.

Then the page opens a session for each slot, as "Extension instance sessions" in `docs/protocol.md` describes, rendering into a `div.spar-extension-root` it adds inside the slot.
The app's own runtime never sees the instance's frames.

An exception thrown when the page hands an extension a message, such as a trap in its Wasm, marks the extension crashed: every one of its slots fails, and new ones fail at once, while the app keeps working.

## On the desktop

An extension is a bundle, `<id>.sparextension`, holding its helper executable and `manifest.json`:

```text
stamps.sparextension/
  Contents/
    Info.plist                 CFBundleExecutable names the helper; package type BNDL
    MacOS/Stamps               the helper
    Resources/manifest.json    { "id": "stamps", "protocol": [2, 2], "elements": ["card"], "executable": "Stamps" }
```

It's a bundle so that its signature seals the manifest along with the helper's code, and so that macOS's strict signature check and notarization accept an app that ships it in `Contents/PlugIns/`; a plain folder there fails both.
`scripts/package-macos.sh --extension` builds and signs one (`docs/packaging.md`).

The host looks for it in the app's `Contents/PlugIns/`, for extensions shipped with the app, then in `~/Library/Application Support/<App>/Extensions/`, for those installed later.
When the page first asks for an extension, at `app://spar/extensions/<id>.json`, the host:

1. checks the bundle's code signature, which covers the helper and every file beside it, against a requirement: by default, signed by the app's own team (`anchor apple generic and certificate leaf[subject.OU] = "<team>"`), so an app that isn't signed by a team runs no extensions; nothing in the bundle is read before this check passes;
2. checks the manifest's protocol range against its own;
3. launches the helper, which says what it is, and checks that against the manifest;
4. answers with what the helper said, or with status 403 or 404 and the reason.

The reasons name the extension and the problem: it isn't signed, isn't signed by the app's team, or has an invalid signature because its helper or manifest changed after it was signed; or it speaks another protocol, or isn't installed.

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

## Building them

`npm run example -- <Product>` builds the extensions an example uses, listed in `Renderer/scripts/example.ts`, into the example's `web/extensions/<id>/`, and writes `web/extensions.json` with each module's SHA-256.
Atlas uses Stamps.
In release builds, each extension's compressed size is budgeted in `Examples/wasm-size-budget.json`, as an app's is.
