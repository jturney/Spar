# Desktop host

On macOS, a Spar app runs as a native process: Swift drives a `WKWebView` in a window of its own, and the same renderer as in the browser draws the page.
`swift run Counter` opens Counter this way.

## Pieces

- **`DesktopHost`** (`SparHost`) owns the web view, serves the page, and carries frames and messages.
  `DesktopHost.run(title:_:)` opens the window and runs the app; `App.main()` calls it on macOS.
- **`RendererConnection`** (`SparRuntime`) is the transport-neutral half: it waits for `hello`, checks the protocol version, mounts the app, dispatches events, and reports renderer errors.
  The Wasm bridge uses the same connection, so the handshake can't differ between backends.
- **`startDesktop`** (`Renderer/src/desktop.ts`) is the page side, bundled as `spar-desktop.js`.

## The app:// scheme

The web view loads only `app://spar/`, which the host serves itself; nothing comes from `file://` or the network.

- `index.html` and `page.css` are written by hand.
  `spar-desktop.js`, `spar.css` and the font are written into `Sources/SparHost/Web/` by `npm run build` and committed; a renderer test fails, and CI fails, if they differ from a fresh build.
- Only plain file names in that folder are served, so a request can't reach anything else.
- Every response carries a Content Security Policy that allows nothing but `app:`, and the page repeats it in a meta tag: no inline scripts or styles, no `eval`, no network.
  The renderer sets styles through the CSSOM, which the policy allows.
- The navigation delegate cancels any navigation that isn't `app://spar/`, including links that would open a new window.
- Web Inspector is enabled in debug builds only.

## Transport

- **Messages to Swift** are the JSON messages in `docs/protocol.md`, sent with `webkit.messageHandlers.spar.postMessage`.
- **Frames to the page** travel as binary over a fetch the renderer keeps open: it fetches `app://spar/frames`, the host holds the request until frames are ready, and answers with every ready frame back to back.
  The renderer splits them by the payload length in each header, applies them in order, and fetches again.
  There's never more than one fetch open; a second one ends the first with an empty answer, and an empty answer ends the stream.

### Why a held fetch

The alternative is base64 text through `evaluateJavaScript`.
Both were measured on 2026-11-25: mean time per round trip in microseconds, from the page asking Swift for a payload to the bytes being in a `Uint8Array`, over three runs.
That was a release build in an offscreen `WKWebView` on an Apple-silicon MacBook Air running macOS 27, on AC power.

| Frame size | Held fetch | base64 |
| --- | --- | --- |
| 200 B | 117–143 | 50–53 |
| 4 KB | 100–107 | 67–70 |
| 64 KB | 117–123 | 110–113 |
| 1 MB | 260–270 | 700–720 |

Every case is far inside a 16 ms frame.
base64 is about 70 µs faster for the small frames typing and clicks produce, which can't be seen; the fetch is 2.7 times faster at 1 MB, where large tables and charts mount, and base64 also copies each frame into a string a third larger on both sides.
Mixing the two by size would be fastest everywhere, but the two channels don't keep order between them, so frames would need their own sequencing.
Jet chose the held fetch: one binary path that is fast where frames are large.

## Tests

`Tests/SparHostTests` drives real, offscreen web views under `swift test` on macOS:

- an app mounts and answers clicks;
- fast typing over real IPC, with the host delaying each answer by a few milliseconds, never loses a keystroke: the page checks before every keystroke that the field still holds everything typed, and the final value and cursor are checked too;
- navigation and new windows outside the app are blocked;
- the page runs under the policy: `eval`, network requests and path escapes fail.

Removing the renderer's `seq` rule fails the typing test every time, so this is where the rule is guarded against real latency.
