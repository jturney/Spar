# Development tools

`SparDevTools` holds the graph inspector: a panel that shows the view tree, what each view reads, why each one last rendered, and how often each has re-rendered, so a view that renders too much stands out.
It exists only in debug builds.

## Opening it

- In the browser, press Control-Option-Command-I; the layout overlay is Control-Option-Command-L.
- On the desktop, choose Debug > Show Graph Inspector, with the same keys.

The panel docks to the right edge of the page, over the app.
"Reset counts" starts every count over, and "Close" (or the shortcut again) closes it.

The layout overlay outlines every element, and labels the one under the pointer with its size, the size its parent offers, and the axes it fills.
An element that gives up width in a row whose children don't fit also says "compresses width", as `Text 96×20 · offered 480×640 · fills — · compresses width` does.

## What it shows

- **Most rendered**: re-renders by view type, most first, each with a bar against the most.
- **Views**: the tree of views, custom modifiers and elements.
  Structural nodes, such as tuples, `if`s, `ForEach` and built-in modifiers, are folded into their parents.
  Each view shows its re-renders, and a view that rendered in the latest update flashes once (not with reduced motion).
  The tree takes the keyboard as the ARIA tree pattern does: Up and Down move, Right opens a row or moves into it, Left closes it or moves to its parent, and Home and End go to the first and last rows.
- **Selected**: the selected view's re-renders and the pass it last rendered in, why it last rendered, and what it reads: each `@State` as `Owner.property` and each environment value.
  Observation doesn't say which `@Observable` properties a body read, so those reads show only as a reason, "an @Observable property it read changed".
- **Recent renders**: the last 100 render records, newest first, each with its update pass.

A count is of re-renders: a view's first render, when it mounts, isn't counted.
Counts are kept only in development builds and only once the tools are installed, which the hosts do at launch, so a closed panel costs only the counting.

## How it works

The panel is outside the app's view tree.
The runtime itself sends the ops for one element, `devtools/inspector`, appended to the root while the panel is open, and sets its `snapshot` property to the JSON below before each frame in which anything rendered.
These updates aren't renders, so inspecting an app never changes its counts.
The panel's renderer is the plugin `Renderer/src/plugins/devtools.ts`; selecting and opening rows stays in the page, and only "Reset counts" and "Close" reach Swift, as the custom events `spar-reset` and `spar-close`.

```json
{
  "pass": 9,
  "tree": [{ "id": "1.0", "name": "InboxApp", "kind": "view", "renders": 2, "lastPass": 6,
             "reasons": ["@State filter changed"], "states": ["InboxApp.filter"],
             "environment": ["colorScheme"], "children": [] }],
  "types": [{ "name": "MessageRow", "renders": 21 }],
  "log": [{ "pass": 9, "view": "MessageRow", "node": "7.0", "reasons": ["@State isRead changed"] }]
}
```

`kind` is `view`, `modifier` or `element`; an element also has `element`, its node id.

## Release builds

`SparWasm` and `SparNative` install the tools under `#if DEBUG`, and `SparDevTools`'s code is all under `#if DEBUG` too, so a release build has none of it: a type in a linked module is kept for its metadata even when nothing uses it.
The example script checks every release `.wasm` for the inspector's element kind and fails if it's there, and a release page leaves out `plugins/devtools.js`.

## In tests

`HeadlessHost(diagnostics: .development, focusedValues: nil, overlayShortcut: true)` with `DevTools.enable()` called first has the inspector and the browser's shortcut; the panel is the node of kind `devtools/inspector`, and its `.snapshot` attribute holds the JSON.
