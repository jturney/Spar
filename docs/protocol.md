# Patch protocol v9

This is the source of truth for the wire format between the Spar runtime and a renderer.
Any new op or field means a protocol version bump and Jet's approval.

Patches from Swift to the renderer are binary, because they're high-volume.
Events from the renderer to Swift are small UTF-8 JSON messages, because they're low-volume and easy to debug.
The same format is used in Wasm (shared memory), on desktop (IPC) and from a server (a WebSocket); `docs/examples.md` and `docs/desktop.md` describe how the first two carry the bytes, and "Transports" below the third.

## Frame (Swift → renderer)

```text
bytes 0-1   magic 0x55 0x49 ("UI")
byte  2     protocol version = 9 (a renderer also reads 2 to 8; see "Versioning")
byte  3     frame kind: 0x01 patch batch
bytes 4-7   payload length, u32 little-endian
payload     sequence of ops, applied in order
```

## Encoding rules

- Integers are unsigned LEB128 varints; signed integers are zigzag-encoded first.
- Every unsigned varint (ids, lengths, counts, sequence numbers) is at most 2^53 − 1, and every integer value is within ±(2^53 − 1), so a JavaScript `Number` holds each one exactly.
  A decoder rejects larger values with `varintOverflow`.
  The zigzag form of an integer value can need 54 bits, so a JavaScript decoder must not accumulate that varint in a plain `Number`.
- A varint must use the fewest bytes its value needs; a longer form is rejected with `overlongVarint`.
  With exact float bits and strict UTF-8 as well, every frame has exactly one encoding: decoding a frame and encoding the result gives back the same bytes.
- Node ids are varints assigned by Swift, unique for the session, never reused.
  Id 1 is the root mount point the renderer creates; 0 means "none".
- Strings are sent once with `defineString` and then referenced by string id (sid) for the rest of the session.
  Sids start at 1 and are assigned in order; 0 is reserved.
  A `defineString` whose sid is not the next one in order, including a redefinition, is an error.
- A **value** is a tag byte then data: `0` null (removes), `1` false, `2` true, `3` integer (zigzag varint), `4` float64 little-endian, `5` string (sid), `6` bytes (a length varint, then that many bytes, carried in place rather than in the string table).
  Only calls take bytes; a `setProp` or `setStyle` value that is bytes is `invalidValue`.
  Floats are carried bit-exact, including NaN payloads and the sign of zero.
- String bytes must be valid UTF-8.
- The renderer applies a whole frame synchronously before the browser paints, including patches to plugin elements whose renderer is still loading; see "Plugin elements".

## Ops

| Code | Op | Fields | Meaning |
| --- | --- | --- | --- |
| `0x01` | defineString | sid, byte length, UTF-8 bytes | Add to the session string table |
| `0x02` | create | node, kind (sid) | Create an element; namespaced kinds (`charts/line`) go to a plugin renderer |
| `0x03` | createText | node, text (sid) | Create a text node |
| `0x04` | setText | node, text (sid) | Replace a text node's content |
| `0x05` | setProp | node, key (sid), value | Attribute, DOM property or ARIA; null removes |
| `0x06` | setStyle | node, key (sid), value | One CSS property; null removes |
| `0x07` | setClass | node, classes (sid) | Replace the class list |
| `0x08` | insert | parent, child, before | Insert or move `child`; `before` 0 appends |
| `0x09` | remove | node | Remove and forget a node and its subtree |
| `0x0A` | listen | node, event (sid), handler | Forward this DOM event to Swift with this handler id |
| `0x0B` | unlisten | node, event (sid) | Stop forwarding |
| `0x0C` | call | node, method (sid), arg count, values | Imperative call: `focus`, `blur`, `scrollIntoView`, `select`; on a `dialog`, `showModal` and `close`; on an element with a `popover` attribute, `showPopover` and `hidePopover`; on the root, `pushHistory`, `replaceHistory`, the file calls and `openURL`; on a PDF viewer, `loadPDF` |
| `0x0D` | setInputValue | node, value (sid), seq | Set a text input's value only if `seq` is newer than the last user edit the renderer reported |
| `0x0E` | animate | scope, duration, bounce | Animate the ops that follow, within `scope`'s subtree, with a spring; scope 0 ends animation |
| `0x0F` | leave | node | Start an element leaving: it plays its exit and stays until Swift removes it |
| `0x10` | refuseDrops | count, then count × (node, reason (sid)) | Mark drop destinations that refuse the drag in progress, each with its reason; a reason of 0 takes a refusal back (v8; see "Drag and drop") |

## Messages (renderer → Swift), UTF-8 JSON

```text
{"t":"hello","protocol":[2,9],"plugins":["charts"],"platform":"apple","location":"#/[...]","timeZone":"Europe/Paris"}   sent once at start
{"t":"hello","protocol":[2,9],"plugins":[],"timeZone":"Europe/Paris","instance":"x1","element":"reports/summary"}
{"t":"input","value":"{\"year\":2026}"}
{"t":"end"}
{"t":"event","h":42,"kind":"click"}
{"t":"event","h":43,"kind":"input","value":"12,500","seq":7}
{"t":"event","h":44,"kind":"keydown","key":"Enter","mods":["meta"]}
{"t":"event","h":46,"kind":"spar-drop","x":12.5,"y":40}
{"t":"sizes","sizes":[{"h":45,"width":320.5,"height":200}]}
{"t":"left","nodes":[12,40]}
{"t":"timeZone","timeZone":"Asia/Tokyo"}
{"t":"error","code":"unknownOp","offset":312,"detail":"unknown op 0x1F at offset 312"}
```

`sizes` carries the new content-box size, in CSS pixels, of every element watched with `listen <node> "resize"` whose size changed in one rendering frame: `h` is the handler id of that `listen`, and `width` and `height` are finite and non-negative.
There is at most one `sizes` message per rendering frame, and Swift applies all of its sizes in one update pass.

`offset` is the frame-relative byte offset of the error: the offending field for decoding errors, or the first byte of the op for the errors in "Renderer semantics".
`detail` is for people and may change; code that reacts to errors uses `code` and `offset`.

### The viewer's time zone

`hello` carries `timeZone` (v6): the IANA name of the page's time zone, from `Intl.DateTimeFormat().resolvedOptions().timeZone`, such as `Europe/Paris`.
A page that can't tell sends none.
A reconnect says `hello` again, so it carries the zone again.

A browser has no event for a change of zone, so the page looks again when its window gets the focus and when its tab becomes visible, and, if the zone differs from the last one it sent, in `hello` or here, sends `{"t":"timeZone","timeZone":"<IANA name>"}`.
Extension instance sessions send the same message.

The runtime reads the name as untrusted text.
A name is taken only if it is 1 to 64 bytes of ASCII letters, digits, `/`, `_`, `-` and `+`, and the platform knows it as a zone; the runtime then uses the zone's own identifier and never the page's text again.
A name that fails, a missing one, and a field that isn't a string all give UTC, and neither refuses the message nor ends the session.
Apps read the zone as `@Environment(\.timeZone)`, and a server's code outside views as `ServerSession.timeZone`.
A `timeZone` message before `hello` is ignored.

### Event messages

Every event message has `t` (`"event"`), `h` (the handler id from `listen`) and `kind` (the DOM event name).
Some kinds carry more fields:

| Kind | Extra fields |
| --- | --- |
| `input` | `value`: the element's value after the edit. `seq`: the count of `input` events reported for this node, starting at 1. |
| `change` | `value`, and `seq`: the latest count reported, not incremented. |
| `keydown`, `keyup` | `key`: the DOM `key` value. `mods`: the held modifiers, a subset of `["alt","ctrl","meta","shift"]` in that order. |
| `popstate` | `value`: the index Swift gave the history entry now shown, as a string; for an entry Swift didn't make, such as one made by an address typed into the bar or a link to another fragment of the page, the page's location fragment (`#/...`, or whatever the fragment holds) as the browser shows it (v9). |
| `spar-drop` | `x`, `y`: where the drop landed, finite numbers in CSS pixels from the destination's top-left corner (v5; see "Drag and drop"). |
| `spar-dragend` | `value`: `dropped` or `cancelled` (v5), or `refused` (v8). |
| `pointerenter`, `pointerleave` | none; sent for a mouse or pen only, and not while a drag runs (v5; see "Hover"). |
| `spar-tap` | `value`: the click count of the tap, which is one of the counts in the element's `data-spar-tap` (v9; see "Taps"). |
| `spar-scrollposition` | `value`: the key of the target at the scroll view's anchor, or empty for none (v9; see "Scroll position"). |
| `spar-submit` | On a single-line text field (v9; see "Text fields"): none. On a search field: `value`, its text (see "Search fields"). |
| `sparopen` | On the root only: `value` is the JSON text `{"id":<n>,"opened":<bool>}`, the page's answer to an `openURL` call (v5; see "Opening a URL"). |
| any other | `value` when the event is a `CustomEvent` whose `detail` is a string, such as an extension slot's events and a plugin element's own; otherwise none |

For an `input[type=range]` (a slider), `input` reports are coalesced, and the renderer dispatches `spar-editing` events; see "Sliders" under Renderer semantics.
For an `input[type=search]` with a `data-spar-debounce` attribute, `input` reports are held, and Enter dispatches `spar-submit`; see "Search fields" under Renderer semantics.

In a server's page, `hello` also carries `"suspend":true`: the page can hide the app behind a frame when the session asks (`docs/server.md`, "Suspending a session").
`hello` also carries `location`: the page's location fragment when it loaded (`#/...`), or empty, so Swift can start on a deep link.

### Extension instance sessions

An extension instance runs its own Spar runtime and renders into a slot the app gave it, through a session of its own: its own renderer, node ids, string table and messages.
Its `hello` carries `instance`, the instance's id, unique on the page, and `element`, the element it shows, `<extension id>/<element>`, both or neither, and no `location`.
Only an instance's session sends these:

- `input` carries the JSON text of a new input for the instance.
- `end` says the instance's slot left the page; the instance ends, and the renderer ignores any later frame for it.

An app's runtime ignores both, with a warning.

### Extension slots

An element of an app's session whose `data-spar-extension` attribute is `<extension id>/<element>` is a slot for an instance of that element.
Its `data-spar-input` attribute is the JSON text of the instance's input.
The page runs the instance as `docs/extensions.md` describes and reports on the slot with DOM events, which the app hears with ordinary `listen` ops:

| Event | `value` in the event message |
| --- | --- |
| `spar-extension-status` | `loading` when the slot appears, then `ready` after the instance's first frame, or `failed: <reason>`; a crash can fail a ready slot, and nothing follows a failure |
| `spar-extension-event` | The JSON text of an event the instance sent with `emitEvent` |

A change to `data-spar-input` sends the instance an `input` message; removing the slot, or its `data-spar-extension`, ends the instance with `end`.
The page dispatches these events, and acts on slot changes, in a microtask after the frame that caused them, so no Swift code is re-entered while it's handing over a frame.

The renderer calls `preventDefault` only for the keyboard shortcuts in "Keyboard shortcuts" below.

## Decoding errors

A frame that fails to decode is rejected whole, and the renderer reports it in an `error` message.
`code` is one of the codes below, and `offset` is the byte offset from the start of the frame.
For `truncated`, the offset is where more bytes were expected, which is the end of the available bytes.
For every other code, it is the first byte of the offending field.

| Code | Meaning |
| --- | --- |
| `badMagic` | The frame does not start with `0x55 0x49` |
| `unsupportedVersion` | The version byte is not one the renderer speaks (offset 2) |
| `unknownFrameKind` | The frame kind byte is not `0x01` (offset 3) |
| `lengthMismatch` | Bytes follow the payload the header declares |
| `truncated` | The bytes end before the header, the declared payload, or an op is complete |
| `unknownOp` | An op code is not one of the ops above |
| `unknownValueTag` | A value's tag byte is not `0` to `5` |
| `varintOverflow` | A varint exceeds the limits above, or runs past eight bytes |
| `overlongVarint` | A varint uses more bytes than its value needs |
| `invalidUTF8` | A string's bytes are not valid UTF-8 |

The checks run in a fixed order, so every decoder reports the same error for the same bytes.
The frame must hold at least the eight header bytes (`truncated` otherwise), then the header is checked byte by byte, then the declared payload length against the bytes available, then each op in order.

## Renderer semantics

How the renderer applies ops that decode correctly.

**Frames are atomic.** The renderer checks every op in a frame against a staged copy of its node model before it changes anything.
If any op fails a check, nothing in the frame is applied: not the DOM, not the string table, not the listeners.
The renderer reports the first failure in one `error` message and keeps accepting frames; recovering is up to Swift.
The one exception is a DOM property assignment (a `.` key, below) that throws: it is skipped, reported as `invalidValue` after the frame, and the rest of the frame still applies.

**Nodes.** Node 1 is the container element the renderer is given.
`create` and `createText` must use an id never used before in the session, so a removed node's id is never valid again, and 0 and 1 can't be created.
`remove` forgets the node and its whole subtree; later ops that name any of them fail with `unknownNode`.
The root can't be inserted or removed.

**Kinds.** An HTML kind matches `[a-z][a-z0-9-]*`.
`svg` and kinds written `svg:<name>`, where the name matches `[a-zA-Z][a-zA-Z0-9-]*` (`svg:path`, `svg:linearGradient`), are created in the SVG namespace.
A kind containing `/` is a plugin kind, `namespace/name`, each part matching `[a-z][a-z0-9-]*` (`forbiddenKind` otherwise); its namespace must be one the page can load (`unknownPlugin` otherwise).
The kinds `script`, `iframe`, `object`, `embed`, `base`, `link`, `meta` and `style`, with or without `svg:`, are forbidden.
The frame a PDF viewer shows its document in is made by the renderer, not by an op, so `iframe` stays forbidden ("PDF viewers").

**`setProp`.** A key is an attribute name unless it starts with `.`, in which case the rest is a DOM property name (`.checked`, `.indeterminate`).
For an attribute: `true` sets it to the empty string, `false` and `null` remove it, numbers and strings set it as text.
For a property: the value is assigned as is, with strings resolved and `null` as JS `null`.
A bytes value is `invalidValue`, as a property or an attribute.
Attribute names match `[A-Za-z_:][-A-Za-z0-9_:.]*` and property names `[A-Za-z_$][A-Za-z0-9_$]*`.
Forbidden, in any letter case: names starting with `on`, `innerHTML`, `outerHTML` and `srcdoc`.
Also forbidden: a string value starting with `javascript:` for `href`, `xlink:href`, `src`, `action` or `formaction`, checked after removing ASCII whitespace and control characters, as browsers do.

**`setStyle`.** The key is a CSS property name, custom properties included.
Strings and numbers are set as text, `null` removes, and a bool or bytes is `invalidValue`.

**`setClass`** sets the `class` attribute.

**`insert`.** `parent` must be an element, and `before`, when not 0, must be a current child of `parent` other than `child`.
Inserting a node into itself or into one of its descendants is `invalidInsert`.

**`listen` and `unlisten`.** Each node has at most one handler per event name: `listen` again replaces it, and `unlisten` with no handler does nothing.
Events are forwarded as described in "Event messages".

**Keyboard shortcuts.** A `keydown` or `keyup` listener on node 1, the root, is attached to the document rather than the container, so the app hears keys when nothing has focus.
For those listeners only:

- Swift lists the shortcuts of the buttons that are mounted, disabled ones too, in the root's `data-spar-shortcuts` attribute, separated by spaces.
  A disabled button's shortcut is listed so that the key reaches Swift, which decides whether to run it from what the app has rendered once every earlier message is applied: a button enabled by text typed an instant before the key still runs, and one that stays disabled does nothing.
  What a shortcut's `.command` modifier means comes from `hello`'s `platform`: `meta` (⌘) where it's `apple`, and `ctrl` where it's `other`, where a shortcut with both `.command` and `.control` takes `ctrl+shift` instead, so it stays apart from the one with Control alone.
  The renderer names the platform from `navigator.userAgentData.platform`, or else `navigator.platform`: macOS and iOS are `apple`, everything else `other`; a page that can't tell, and a `hello` without the field, are `apple`.
  A combination is named by its held modifiers in the order `alt`, `ctrl`, `meta`, `shift`, then the key, joined with `+`: a single character lowercased, Space as `space`, and other keys by their DOM `key` value lowercased (`meta+s`, `meta+shift+n`, `enter`).
  With Option (`alt`) held, a letter or digit is named by the key pressed, from the DOM `code`, since macOS types another character for it (Option-L types `¬`, but the combination is `alt+ctrl+meta+l`).
- The renderer forwards only the combinations in that list, read when the key is pressed, and calls `preventDefault` for each one it forwards, so the browser's own action for it (such as Save for Command-S) doesn't run.
- While focus is in a text field (`input`, `textarea`, or editable content), the renderer forwards nothing the field needs: no key without Command, Control or Option, and none of the editing combinations (Command or Control with A, C, V, X, Z or Y).

**`call`.** The method must be `focus`, `blur`, `scrollIntoView` or `select` on an element, `select` only on `input` and `textarea`; `showModal` or `close` on a `dialog`, and only there; `showPopover` or `hidePopover` on an element that has the `popover` attribute, and only there (`wrongNodeType` otherwise, as the attribute stands once the frame's earlier ops are applied); `pushHistory`, `replaceHistory` or `openURL` on an app's root, node 1, and only there (`openURL` is described under "Opening a URL"); or `emitEvent` on an extension instance's root, and only there; or `loadPDF` on an element with the `data-spar-pdf` attribute, and only there (`wrongNodeType` otherwise, as the attribute stands once the frame's earlier ops are applied), which takes an offset, a total and bytes (`invalidValue` otherwise; "PDF viewers").
Arguments are passed as plain JS values.
`scrollIntoView` takes no argument or one string, `start`, `center`, `end` or `nearest` (v4), which places the element along the block axis; the inline axis is always `nearest`.
It scrolls only the nearest ancestor that scrolls (overflow `auto` or `scroll` with content beyond its size) and never the page or any scroller further out, so a scroll inside a sheet cannot move the page behind it.
With no such ancestor it does nothing.
Any other argument is an `invalidValue` error.

**Dialogs.** `showModal` opens a dialog in the page's top layer and makes the rest of the page inert; on a dialog that is already open it does nothing.
It records the dialog's opener: the focused element, or, when nothing has the focus (WebKit doesn't focus a button that is clicked), the focusable element around the last click.
`close` closes the dialog; if the focus is then nowhere or still inside the dialog, the opener gets it back.
A `cancel` listener on a dialog takes over Escape: the renderer calls `preventDefault` on the dialog's Escape `keydown` (and stops it there, so a dialog behind doesn't see it) and on any `cancel` event, and forwards one `cancel` event for each.
The browser therefore never closes a dialog by itself, even on a repeated Escape, which Chromium would otherwise honor; Swift decides, and calls `close`.
An Escape that ends an input method's composition stays with the field.

**Menus.** The renderer opens, moves through and closes menus itself, the way a browser handles a `<select>`; Swift sends their structure, in ARIA's terms, and hears only the choices, as `click` events on the items.
A menu stays open or closed in the page alone: no op opens it and no message reports it.

- A menu is an element with `role="menu"` and the `popover` attribute (`auto`), right after its button, a `button` with `aria-haspopup="menu"`.
- Its items have `role="menuitem"`, or `role="menuitemcheckbox"` or `role="menuitemradio"` with `aria-checked`; `aria-disabled="true"` makes an item unavailable.
  The renderer skips an unavailable item and stops a click on it before any listener, so Swift never hears it.
- A click, Enter, Space or Down on the button opens the menu below the button (above it when there's no room below), sets the button's `aria-expanded` to `true`, and focuses the first available item, or the checked `menuitemradio` when there is an available one; Up opens it at the last.
- In an open menu, Down, Up, Home and End move between available items, wrapping around, and a letter moves to the next item whose text starts with it.
  Enter or Space chooses the focused item.
- Choosing an item closes the menu, moves the focus, and then sends the item's `click`: to the menu's button, or, in a menu bar, to what had the focus before the bar, so that a command such as Copy acts where the user was.
- A menu is at least as wide as its button, and at most `--spar-menu-max-height` tall and never taller than the window; where it fits neither below the button nor above, it takes the room of the larger side.
  A menu taller than that scrolls, and the focused item is scrolled into view.
- Escape closes the menu and focuses its button; Tab closes it and moves on; a click outside closes it, as an `auto` popover does.
- A `role="menubar"` element holds menu buttons.
  Left and Right move between them, and in an open menu they open the next menu instead; Home and End go to the first and last.
  With a menu open, pointing at another of the bar's buttons opens its menu.
- The bar's `aria-keyshortcuts` may name `F10` and `Alt`: each moves the focus into the bar, and again back to where it was, as Escape on one of its buttons does.
  A menu button's `aria-keyshortcuts` may name `Alt+` and a letter, which opens its menu.
  In an app's session these keys work anywhere in the page; in an extension instance's, only inside its root.

**Context menus.** A menu need not have a button.
A view's context menu is an anchor, `div[data-spar-contextmenu]` with `display: contents` (class `spar-contextmenu-anchor`), that holds the view's content and, as its last child, a menu as above.
Nothing on the content changes, and no `aria-haspopup` goes on it.
The renderer opens the menu itself and Swift hears only the choices, as `click` events on the items.

- A `contextmenu` event whose target is inside an anchor opens that anchor's menu with its top left corner at the pointer, and the menu itself focused (not an item), so the first Down chooses the first item.
  The innermost anchor wins; an anchor with no menu as its last child opens nothing, and the event's default is still prevented.
  A menu is at least `--spar-menu-min-width` wide, flips above the pointer when there is no room below, stays inside the window, and scrolls under `--spar-menu-max-height` as every menu does.
- The renderer always calls `preventDefault` on a `contextmenu` event inside an anchor, so the web view's own menu never shows over the page's, except where the target is editable text (a text field, a text area, or editable content), which keeps the native editing menu.
  A `contextmenu` event on an open menu's own items is prevented and opens nothing.
- `ContextMenu` and Shift+F10 on a focused element inside an anchor open the menu below that element's bottom start corner (above it when there is no room) with the first available item focused.
  The renderer prevents that key press and swallows the `contextmenu` event the browser may send for it within 500ms, so the menu opens once.
  The keys do nothing on editable text, and a held key opens the menu once.
- Engines differ on when `contextmenu` arrives: WebKit on macOS sends it while the button is still down, WebKit on Linux may never deliver the release to the page, and a browser's light dismiss would close a popover on that release.
  The renderer therefore opens the menu at once, on `contextmenu`, at the pointer, in every engine, and sets the menu's `popover` attribute to `manual` while it is a context menu, so the browser never light-dismisses it.
  It implements the dismissal itself: a `pointerdown` outside the menu closes it, and so does Escape when the focus is outside it.
  The press that opened the menu has already gone down, so its release and click cannot dismiss it.
- The menu is a normal menu once open: Escape closes it and returns the focus to what had it before the right click (or, from the keyboard, to the element it came from), Tab closes it, a press outside dismisses it, and choosing an item closes it, returns the focus, and then sends the item's `click`.
  Another right click replaces the open menu.
  The renderer sets `data-spar-context` on the nearest `.spar-list-row` ancestor of the element that opened the menu while the menu is open, for a list to draw.
- Swift sets `showsShortcutOnly` for the items of a context menu: a shortcut is shown after the title, and is not registered as a page shortcut, so a menu per row does not put hundreds of registrations on the page.
  A `role: .destructive` button's item has the class `spar-menu-item-destructive`.
- On the desktop page (not the browser's), a `contextmenu` event that nothing prevented and whose target is not editable text is prevented too, so Reload, Back and Save As never show in a Spar window.
  A debug build marks the page with `data-spar-debug` on the root element, and skips this rule, so Inspect Element stays.
  The browser keeps its own menu outside anchors.
- Touch: no long-press handling is added; Chromium engines send `contextmenu` on a long press.

**Radio groups.** The renderer moves the focus among the radios of a group itself, so the arrow keys never wait on Swift; over a server a round trip would show as a dead keyboard.

- A radio group is an element with `role="radiogroup"` holding elements with `role="radio"`; `aria-disabled="true"` or `disabled` makes a radio unavailable.
- Left, Up, Right and Down, with no modifier, move the focus to the previous or next available radio, wrapping around, and click it, so Swift hears one `click`, as for a chosen menu item.
  Left and Right swap in right-to-left text; Up and Down do not.
  From a radio that is not available, a step goes to the next available one in its direction.
- Home and End go to the first and last available radios, and click them.
- The renderer never changes `aria-checked` or `tabindex`; Swift does, after the click.
  The focus ring moves at once and the checked mark follows a round trip later, as a `Toggle`'s does.
- Space and Enter on a radio are the browser's own click on a button.

**Toolbars.** The renderer moves the focus among the controls of a toolbar itself, so the arrow keys never wait on Swift; over a server a round trip would show as a dead keyboard.

- A toolbar is an element with `role="toolbar"` and `aria-orientation="horizontal"`; Swift names it with `aria-label` from its first principal item's text, when it has one.
  It holds up to three clusters, in this order, each present only when it has items: `spar-toolbar-leading`, `spar-toolbar-center` and `spar-toolbar-trailing`.
- Left and Right, with no modifier, move the focus to the previous or next control in the toolbar, wrapping around; Home and End go to the first and last.
  Left and Right swap in right-to-left text.
  The renderer calls `preventDefault` on a key it handles, so the page does not scroll.
- The controls are the toolbar's buttons, links and checkbox inputs, and anything else with a `tabindex` other than `-1`.
  Text entry (`input` other than a checkbox or a button, `textarea`, `select`, `contenteditable`, and the roles `textbox`, `searchbox`, `combobox`, `spinbutton`, `slider`, `radio` and `tab`) keeps the arrow keys while it has the focus, and is not a stop for them; it is reached with Tab.
  Items of a menu or a popover inside the toolbar are not controls of it, and neither are the keys while one has the focus.
- There is no roving `tabindex`: every control stays a Tab stop, so a toolbar holding a text field needs no special case.
- The renderer sends nothing and changes no attribute.
  The bar's sticky position and its clusters' layout are CSS.

**Tooltips.** The renderer shows `.help` itself: Swift sends the text as a `data-spar-help` attribute on the modified view's element, and hears nothing back.
Swift also sets the same text as `aria-description` on that element, unless an accessibility hint on it gives one, so assistive technology has the text without a hover.

**Popovers.** The renderer opens, places and dismisses popovers itself; Swift sends a popover's element, asks for it to open, and hears only that the page closed it.
A popover is not modal: the rest of the page stays live and its shortcuts keep working.

- A popover is an element with the `popover` attribute (`auto`), `role="dialog"` (no `aria-modal`) and `tabindex="-1"`, right after the element it points at, its anchor.
  Swift wraps the anchor and the popover in `div.spar-popover-anchor` (`display: contents`), and mounts the popover only while it is presented.
  Its `data-spar-edge` is `top`, `bottom`, `leading` or `trailing`, the side of the anchor it prefers; leading and trailing follow the text direction of the anchor.
  An arrow is a `div.spar-popover-arrow` with `aria-hidden`, the popover's first child.
- Swift sends `call showPopover` at the end of the frame that mounted the popover, after every insert and before any focus call, as it does `showModal`.
  `showPopover` on a popover that is open does nothing.
  The renderer records the opener (the focused element or, when nothing has the focus, the focusable element around the last click), shows the popover, places it, and moves the focus to its first focusable element (an `autofocus` one first) or else the popover itself.
- It sits on the preferred side of the anchor, `--spar-popover-offset` away, centered on it along the other axis; where it would leave the window and the opposite side has more room, it takes that side; it is then moved back inside the window, `8px` from its edges.
  The side taken is `data-spar-side` (`top`, `bottom`, `left` or `right`), and `--spar-popover-arrow-offset` is how far along the popover's edge the arrow points, at the center of the anchor.
  Both are the renderer's, so Swift never sets them.
  It places again when the window resizes, when anything that holds the anchor scrolls, and when the popover's or the anchor's size changes.
- A click outside the popover or Escape closes it, as for any `auto` popover, and so does another `auto` popover opening that is not its ancestor.
  A menu inside a popover is its descendant, so it does not close it.
  When the page closes a popover, the renderer sends a `spar-dismiss` event on it, which Swift hears with an ordinary `listen` and answers by setting the binding to `false`, which unmounts the element.
  The event is sent once and carries no value.
  A close that Swift asked for (`hidePopover`, or the element going) sends none.
- `hidePopover` on a popover that is closed does nothing.
  Swift sends it before it removes an open popover, so the focus can go back.
- Focus goes back to the opener when the popover closes, unless the focus has moved to something else, which is the rule for dialogs.
- Light dismiss runs when the pointer is released, and the click that follows on the anchor would reach a button that opens the popover.
  The renderer therefore notes a press on the anchor of an open popover and swallows that one click (capture phase on the root, `preventDefault` and `stopPropagation`), until the next press or `500ms` after the release.
  A press on anything else, or inside the popover, swallows nothing.
- A popover whose anchor is not rendered (an ancestor has `display: none`, as a hidden navigation screen does), when it opens or later, is closed and dismissed as above.
- A popover with no anchor (no element before it) opens, but is not placed.

- One element, `div.spar-tooltip[popover=manual][role=tooltip][aria-hidden=true]`, is made on first use and shared by every element with the attribute, and by a menu picker whose title is cut.
  It is hidden from assistive technology because the text is already the target's description.
  It is in the top layer, so it shows above a sheet, and showing it closes no menu or popover.
- After `--spar-tooltip-delay` (500ms) with the pointer over an element that has the attribute, or one of its descendants, it shows the text below the element, above it when there is no room below, inside the window, `--spar-popover-offset` away.
  Moving to another such element while one shows, or within 300ms of one hiding, shows the next at once.
  Touch pointers show nothing: there is no hover, and the description is a touch user's route to the text.
- Keyboard focus, as `:focus-visible` decides, shows it after the same delay; focus from a press does not.
- The pointer may move onto the tooltip without it hiding.
  It hides 150ms after the pointer leaves both the element and the tooltip, at once when the element loses focus, on a press, on any scroll, and on Escape.
  Escape hides it only when it shows, and then ends there: the key goes no further and the focus does not move, so a dialog under it stays open.
- It sits below the element, or above it when there is no room, inside the window.
  An element with `display: contents`, such as the anchor of a menu, a context menu or a popover, which a `.help` on that view marks, has no box of its own: the tooltip sits by the union of the boxes of its children, leaving out those with the `popover` attribute.
- A change to the attribute while the tooltip shows changes its text; removing the attribute or the element hides it.
- A menu picker's button (`.spar-picker-button`) with no `data-spar-help` of its own or on an ancestor has a tooltip while its title is cut: when the tooltip is about to show, the renderer compares the `scrollWidth` and `clientWidth` of its `span.spar-picker-value`, and shows the value's full text if it is wider, and nothing if it fits.
  Swift sends nothing for it, so it adds no field; the button's `aria-label` already names the full title.
  A `.help` on the picker, or on a view around it, is shown instead, as for any element.

**Sliders.** The renderer looks after every `input` element whose `type` is `range`: the page owns the thumb, and the renderer decides what Swift hears of it.

- Coalescing: an `input` event on a range input is not reported at once.
  The element's latest value is held and one `input` report goes out per animation frame, and not more often than every 16 ms for an element, so a 240 Hz display sends at most about 63 a second.
  The report is built when it is sent, so it carries the element's value and `seq` of that moment.
  `seq` still counts reports, so a coalesced stream stays consistent.
  A page that gets no frames (a window nobody can see) sends a held report after 100 ms at most.
- Flushing: a held report is sent at once before a `change` event is handled, before an editing end, when the element loses focus, when the page becomes hidden, and before any other message the renderer sends ("Search fields" shares this rule and the next).
- `setInputValue` for a node with a held report is dropped, whatever its `seq`: the answer to the last report carries a `seq` equal to the count, and would overwrite the user's newer position.
- Editing: the renderer dispatches `CustomEvent("spar-editing", { detail })` on the range input, with `detail` `begin` or `end`, which a `spar-editing` listener forwards like any other custom event, as `value`.
  Begin comes on a primary-button `pointerdown`, on the first `keydown` of ArrowLeft, ArrowRight, ArrowUp, ArrowDown, Home, End, PageUp or PageDown with no Alt, Ctrl or Meta, or, failing both, before the first report of a change that neither started (an assistive technology's).
  End comes after the held report is flushed, once for each begin: for a pointer session on `pointerup`, `pointercancel`, `lostpointercapture`, `change` or loss of focus; for a key session on `keyup` or loss of focus, so holding a key down stays one session; for any other on `change` or loss of focus.
  A press and release with no movement fires no `change`, which is why the pointer ends the session.
- Fill: the renderer sets `--spar-slider-fill` on the element, a number from 0 to 100 for the value's place between its `min` and `max`, on every `input` and after any `setInputValue`, or `min`, `max`, `step`, `type` or value property set on it.
  Swift never sets it, so a late frame cannot pull the filled part of the track from the thumb.
- A slider that leaves the page during a drag sends no `end`.

**Drag and drop.** The renderer runs a drag between views in one window itself; Swift marks the elements that take part and hears only what happened, as custom events on them, which it forwards with ordinary `listen` ops.
The payload never crosses the wire: the runtime reads it when the drag starts and hands it to the destination when the drop arrives.

- A draggable element has `data-spar-drag`, and a drop destination `data-spar-drop`, each an opaque token for a payload type that the page only compares.
  The page starts a drag only from an element with `data-spar-drag`, and a drag of token *t* targets only an element whose `data-spar-drop` is *t*: the nearest such element at or above the elements under the pointer, inside the session's root.
- A primary press on a draggable element, or inside one (the innermost wins), with no `disabled` or `aria-disabled="true"` on it and not inert, becomes a drag when a mouse or pen moves `--spar-drag-threshold` from where it went down, or when a finger stays within a few pixels for `--spar-drag-hold`.
  A finger that moves sooner is scrolling, and a press that never becomes a drag is an ordinary press and click.
  Draggable elements keep the page's panning and pinch zoom (`touch-action: manipulation`); once a finger's drag starts, the renderer prevents the touch moves that would scroll.
- When a drag starts the renderer captures the pointer, puts a preview in the top layer (a copy of the source's box, `aria-hidden` and inert, with no `data-spar-*` attribute, that follows the pointer), gives the source the class `spar-dragging`, stops text selection, and dispatches `spar-dragstart` on the source.
- As the pointer moves, the destination under it gets the class `spar-drop-targeted` at once, with no round trip, and the renderer dispatches `spar-dragleave` on the destination it leaves and `spar-dragenter` on the one it enters, only on a change.
  A scroller under the pointer scrolls while the pointer is near its edge.
- Releasing over a destination dispatches `spar-drop` on it, whose detail carries `x` and `y` from its top-left corner, then `spar-dragend` on the source with `dropped`.
  Releasing over a destination that refuses the drag (below) dispatches no `spar-drop`: it ends the drag with `spar-dragleave` on the destination, then `spar-dragend` with `refused`.
  Releasing anywhere else, a cancelled pointer, Escape (which goes no further), and the window losing the focus end the drag with `spar-dragleave` on the destination it was over, if any, then `spar-dragend` with `cancelled`.
  The click a release would cause is swallowed (capture phase on the root), until the next press or for 500ms.
- Swift may answer `spar-dragstart` with `refuseDrops` (v8), which names destinations that refuse what is dragged, each with a reason: Swift asks every mounted destination of the token as the drag starts, and sends one op listing those that refuse.
  While the drag runs it sends the op again for a destination of the token that appears, and when a destination's verdict changes, with sid 0 for one that takes the drag again.
  The renderer ignores the op when no drag runs, and skips an element whose `data-spar-drop` is not the drag's token; a node that is not an element, or a reason that is not a defined string, is an error.
- A refusing destination gets the class `spar-drop-refused` at once and the reason as its `aria-description`, in place of any it had.
  It is still targeted, with the same events, and while a pointer drag is over it the document element has the class `spar-drag-refusing`, whose cursor is `not-allowed`.
  When the drag ends the class comes off and the destination's own `aria-description` comes back.
  Until the op arrives a destination takes the drag as before, so a release can still drop on one that Swift is about to refuse; Swift judges every drop again before the app sees it.
- The classes are the renderer's; while a drag runs it puts them back if a frame replaces the element's class list, and a refusing destination's reason if a frame replaces its `aria-description`.
  The browser's own drag of an image or link inside a draggable element is prevented, so engines agree.
- The keyboard does the same: the renderer gives every draggable element that is not a control `tabindex="0"`, and every one `aria-roledescription="draggable"` and `aria-describedby` naming a shared, hidden hint, unless it has them.
  Space or Enter on the focused element dispatches `spar-dragstart` and announces in a polite live region how many destinations take it.
  The arrow keys and Tab (Shift-Tab backward) step through the matching destinations that are rendered and not inert, in the order of the page, wrapping around; each step targets one as a pointer would, with the same events, scrolls it into view in its nearest scroller, and announces its `aria-label`, or else its text, and its place.
  A refusing destination is still a step; it is announced as "*name*, refused: *reason*" before its place, and the targeted destination is announced that way when its refusal arrives.
  Enter drops on the targeted destination, at its center; Escape, or the focus leaving the element, cancels.
  Enter on a refusing destination ends the drag as `refused` and announces "Not dropped. *name*, refused: *reason*."
  The focus stays on the dragged element throughout.
  When the frame that answers a keyboard drop or cancel takes the focus away (the element was removed or moved), the renderer puts it back: on the element, if it is still in the page; else on a draggable element of the same token and text that the frame added, one inside the destination first, which is the item in its new place; else on the destination, which has `tabindex="-1"` while it has the focus.
  It waits for that answer for up to 10 seconds, and stops once the focus is somewhere other than the page's body.
- A draggable element that is itself a control (a button, a field, a link, or an element with a control's role) keeps Space and Enter for its own action, so the keyboard does not pick it up.
  The keyboard path is for other content.
  An app that wants every move reachable without dragging also offers the move as a command, such as a "Move to…" menu or button, as WCAG 2.2's success criterion 2.5.7 (Dragging Movements) asks and native apps do.

**Hover.** `.onHover` listens with ordinary `listen` ops for `pointerenter` and `pointerleave`, which are plain DOM events that do not bubble, so each element hears its own.
The message is `{"t":"event","h":<handler>,"kind":"pointerenter"}`, with no extra field.

- A v5 renderer does not send the event when its `pointerType` is `touch`: a finger fires `pointerenter` as it goes down and `pointerleave` as it lifts, so every tap would otherwise call `onHover(true)`.
  A v4 renderer sends them for touch too.
- A v5 renderer sends neither event while a drag runs, since the captured pointer would report enter and leave on the source alone.
  It remembers each element that heard one, and when the drag ends, dropped or cancelled, it compares whether the pointer is over that element (a hit test at the last pointer position, or the page's `:hover` after a keyboard drag) with what it last sent.
  It sends `pointerenter` or `pointerleave` for each element that differs, so a view hovered when a drag began is told it was left.
  It also drops an event that repeats what it last sent, such as the browser's own `pointerleave` after the drag.
  An element no longer in the page is skipped.
- A pointer resting on an element that appears under it gets no `pointerenter` until it moves; that is the DOM's behavior.
- Swift remembers which views are hovered; one removed while hovered is told `false` as it goes, since its `pointerleave` can never arrive.
- The hover look of `.hoverEffect` is CSS and sends nothing ("Hover" in `docs/theme.md`).

**PDF viewers (v9).** Swift shows a PDF with the platform's own viewer (`docs/pdf.md`).
It marks an element, a `div`, with `data-spar-pdf`, whose value is the page to open at (a whole number from 1) or empty, and sends the document's bytes to it with `loadPDF` calls.
The renderer draws a frame, an `iframe` it makes itself and puts inside the element, so `iframe` stays a forbidden kind in `create`.

`loadPDF(offset, total, bytes)` takes two integers and bytes, on an element with the attribute.
It is the only op PDF viewers add; a document is as many calls as chunks, 256 KiB each, in order.

- `total` is the document's length in bytes, and `bytes` is the part of it from `offset`.
  A chunk is non-empty and lies within the document: `offset` at least 0 and `offset` plus its length at most `total` (`invalidValue` otherwise).
- A chunk at `offset` 0 starts a document, and drops one that was still arriving.
  A chunk that doesn't begin where the last one ended drops what has arrived, and nothing is shown for it, which Swift never sends.
- The call that brings the bytes to `total` completes the document.
  The renderer makes a `Blob` of the chunks typed `application/pdf` and a `blob:` URL of it, and shows the URL in a frame in the element.
  The frame's `src` is the URL, with `#page=N` when the attribute names a page N.
  The page that arrived with the document is the one the attribute has when it completes.
- A call with an `offset` of 0, a `total` of 0 and no bytes takes the element's document away: the frame goes and the URL is revoked, which is what Swift sends when what it means to show now can't be shown.
  It does nothing for an element that has none.
- A change of the attribute alone, with `setProp`, moves the frame to the page the new value names, or to none for an empty one, without sending the bytes again: the page makes a new frame for the same URL, since a viewer doesn't reliably follow a change of the fragment, and the old one goes in the same step.
  A change before a document has arrived is the page it opens at.
- The renderer revokes the URL when the bytes change, once the new document is whole and shown, and when the element goes, with `remove` of it or of a node that holds it, and when the session ends, so the document lives in the page only as long as it is shown.
  The old frame stays until the new document is whole.
- The page holds only what Swift sent, and the frame can reach nothing else.
  A host's content security policy allows it with `frame-src blob:` (`docs/server.md`, `docs/desktop.md`).

A renderer that lacks it draws no frame, and a `loadPDF` is `unknownMethod`; a v9 renderer says it has it by speaking v9.

**Taps (v9).** The renderer decides what a click or a finger's tap taps, with no round trip, so `.onTapGesture` on a view holding controls leaves their clicks to them.
Swift marks the modified view's element with `data-spar-tap`, the click counts it listens for separated by spaces (`"1"`, or `"2 1"` for a double and a single tap on one view), and listens on it for `spar-tap`.

- The renderer hears every `click` on its root after the target's own handlers, with the primary button (`button` 0) and a click count (`detail`) of 1 or more; a click from the keyboard or from a script has a count of 0 and taps nothing.
  A finger's tap is a click with a count of 1.
- It walks from the click's target up to the root and dispatches a `spar-tap` custom event, whose detail is the click count as a string, on the first element with `data-spar-tap` that lists that count.
  A marked element that doesn't list it is passed over, so a single tap around a view with only a double tap still hears that view's first click.
- The walk stops, and nothing is tapped, at a control before it reaches a marked element: a `button`, `a`, `input`, `select`, `textarea`, `summary`, `option` or `dialog` element, an element with a `popover` attribute or editable content, a `label` that labels a control, an element whose `role` is a control's or holds controls (`button`, `link`, `checkbox`, `radio`, `switch`, `tab`, `option`, `menuitem`, `menuitemcheckbox`, `menuitemradio`, `slider`, `spinbutton`, `textbox`, `searchbox`, `combobox`, `menu`, `menubar`, `listbox`, `dialog`, `alertdialog`), or an element Swift listens on for `click`.
  So a card keeps its own buttons', menus' and links' clicks to them, and a click on an open menu's padding taps nothing.
- The click that follows a drag never reaches the root: the drag swallows it ("Drag and drop").
- A double click is two clicks, with counts 1 and 2, so an element listening for both hears both, in that order.
- A tap has no keyboard path, no cursor and no ARIA of its own, as in SwiftUI.
- Swift reads `value` and runs only the action for that count.

A renderer that lacks it dispatches no `spar-tap`, so `.onTapGesture` does nothing.

**Scroll position (v9).** The page watches a scroll view's targets and tells Swift which one is at its anchor, with no round trip per scroll event, so `.scrollPosition(id:anchor:)` can follow the reader's place however fast it scrolls.
Swift marks the scroll view's element, the `div.spar-scroll`, with `data-spar-scroll-position`, the anchor as two fractions of its size separated by a space, across then down (`"0 0"` for the default, the top leading corner; Swift clamps each to 0 to 1), and listens on it for `spar-scrollposition`.
It marks each target with `data-spar-scroll-target`, whose value is a key Swift made for the view's id.
A target is a view inside the scroll view with an `.id` or a `ForEach` id of the binding's type, outside any scroll view of its own; a view with an id of another type is not marked.

- The anchor line crosses the scroll view at the anchor, along the one axis it scrolls: down for a vertical or two-way scroll view, across for a horizontal one (the `spar-scroll-x` class without `spar-scroll-y`).
  It lies inside the view's `scroll-padding`, which is where `scrollIntoView` puts a view it scrolls to the start, and a pixel inside the far edge, so a view scrolled to the end is at it.
- The target at the anchor is the one whose frame contains the line (`start <= line < end`, with half a pixel of give for rounding), the last in document order, so the innermost, when frames nest.
  When none does, it is the last target that ends before the line; when none is before it, there is none.
  A target with no layout, as when hidden, is not one.
- The page dispatches `spar-scrollposition`, whose string `detail` is the target's key, or empty for none, on the scroll view.
  It does so once after the scroll view first appears, and afterwards only when the target at the anchor is not the one last reported.
  A check runs at most once per animation frame, however many scroll events came, so it reports where the scroll came to rest in that frame and not the places in between.
- A check is also run when a target or the scroll view's content is added, removed or changed, and when the scroll view or its content is resized.
  It is a scroll listener and not an intersection observer, because the rule needs the last target before the line when none is under it, which an observer, reporting only what intersects, cannot give.
- Swift sets its binding from `value`, and a value the page reported never scrolls back.
  A key that names no view is ignored.
  Setting the binding from Swift calls `scrollIntoView` on the target's element, the same call as `ScrollViewProxy.scrollTo`, with the alignment closest to the anchor along the scroll axis: `start` below a quarter, `end` above three quarters, else `center`.
  On a scroll view with `data-spar-scroll-position` that scrolls across only, `scrollIntoView` applies the alignment across, where for any other scroll view it only brings the target into view across.

A renderer that lacks it reports nothing, so the binding keeps the value Swift gave it and a target is never chosen.

**Links in text (v9).** A link in a `Text` that the app opens itself is an `a` element marked `data-spar-link` (empty), on which Swift listens for `click`.

- The renderer calls `preventDefault` on every `click` and `auxclick` inside a marked link, in the capture phase on its root, so the browser never follows it, in a new tab or at all; the `click` still reaches Swift's listener.
- A marked link with no `href` (its address is one the page refuses) has `role="link"` and `tabindex="0"`; Enter on it, outside an input method's composition, clicks it.
  One with an `href` clicks itself on Enter, as any link does.
- Swift runs the app's action for the link's address; an answer of `.systemAction` opens the address, or the one the app gives, through "Opening a URL", in the same turn as the click.
- A link that the platform opens has no mark, and the browser follows it as it follows a `Link`.

A renderer that lacks it lets the browser follow a marked link with an `href`, as well as telling Swift.

**Lists.** The renderer looks after the keyboard, the focus and the clicks of a selectable list, so an arrow key never waits on Swift.
A selectable list is `div.spar-list[role="listbox"]` of rows `div.spar-list-row[role="option"]`, each with `aria-selected`; `aria-multiselectable="true"` lets it select several.
A list that selects nothing is `role="list"` of `role="listitem"` rows, and the renderer does nothing for it.
Rows may sit in groups, `div.spar-list-section[role="group"]` with an `aria-label`, whose header `div.spar-list-section-header` is `aria-hidden`.

- Swift owns `aria-selected`; the renderer owns the focus and every row's `tabindex`, which is not part of what Swift sends.
  One row takes the Tab stop (`tabindex="0"`): the row that last had the focus, else the first selected row, else the first.
- Up and Down move the focus to the previous or next row, Home and End to the first and last, and Page Up and Page Down by a screenful less a row; a move stops at the ends.
  A letter moves the focus to the next row whose text starts with it, and letters typed within 700 ms of each other match the start of the text together.
- A request to select goes to Swift as a `spar-select` event on the row, a custom event whose string `detail` is the mode: `replace` selects only the row, `toggle` adds or removes it, `extend` selects from the last row selected to it, and `all` selects every row.
  The renderer never guesses the selection; under latency the focus moves at once and the highlight follows by a round trip.
- With one row selectable, every move of the focus to another row, and Space, asks to `replace`.
  With several, a plain move only moves the focus; a move with Shift asks to `extend`; Space asks to `toggle`; Command or Control with A asks for `all`.
- A click asks to `replace`; with several selectable, Command or Control asks to `toggle` and Shift asks to `extend`, and a Shift press does not select the text between rows.
  A right click asks for nothing: a context menu acts on the row it opened on and leaves the selection alone, and the row is marked `data-spar-context` while the menu is open.
- A windowed list has the class `spar-list-windowed`, scrolls itself, and renders only some rows: every row is the height `--spar-list-row-height`, so the page knows where each is without measuring.
  The rows sit in `div.spar-list-body[role="presentation"]`, which says which rows are rendered (`data-spar-first`, `data-spar-end`) of how many (`data-spar-count`), and is as tall as all of them with the rendered ones offset to where they belong; each row says its place with `aria-posinset` and `aria-setsize`.
  The page works out the rows in view from the scroll position, and sends `spar-range` on the list, a custom event whose string `detail` is `first,end`, when the view comes within half a margin of the edge of the rows rendered, past it, or when far more are rendered than needed; the margin is a screen of rows, at least ten, on each side.
  A key that moves to a row that is not rendered scrolls to it, asks for the range around it, and moves the focus and asks for the selection once the row is rendered.
  It is the datagrid's protocol, from `windowing.ts`, which both share.
  Type-ahead matches only the rows rendered.
- Keys typed in something inside a row are left to it, and only a row of a selectable list sends a request.
- `spar-select` is the event the datagrid sends too, from `selection.ts`, which both share; a mode the receiver does not know is a `replace`.

**Search fields.** The renderer looks after every `input` of `type="search"` with the class `spar-search-input`, inside a `div.spar-search` that also holds its clear button, `button.spar-search-clear`.

- Clear: a click on the clear button, or on anything inside it, sets the field's value to empty, dispatches a bubbling `input` event on it and focuses it; Escape does the same in a field that has text, and then goes no further (its default is prevented and it is not propagated), while in an empty field it does nothing and the key goes on, so a dialog's Escape still works.
  Swift hears the clearing as an ordinary edit with the next `seq`, which is correct under latency as a user's select-all and Delete is.
- Clear button: shown by the stylesheet alone, only while the field has text, as `:placeholder-shown` tells; the field's `placeholder` is never empty for that reason.
  The engines' own cancel button and decoration are hidden.
- Submit: Enter, outside text composition, sends any held `input` report and then dispatches `CustomEvent("spar-submit", { detail })` on the field, `detail` being its text, which a `spar-submit` listener forwards like any other custom event, as `value`.
  Swift therefore never hears a submit before the text it submits.
  Enter's default is prevented.
- Debounce: `data-spar-debounce="<ms>"` with a number above zero makes the renderer hold the field's `input` report until the field has been quiet for that long; each further `input` event starts the wait again.
  An absent attribute, zero, or anything that is not a positive number sends every report at once.
  The report is built when it is sent, so it carries the field's text and `seq` of that moment, and `seq` counts reports, not keystrokes.
  Typing is never delayed on screen: the DOM owns the text, and only how often Swift hears changes.
- The held-report rules are shared with sliders: a held report is sent before any other message the renderer sends (a click, a shortcut, a `change`, a slider's report, a `spar-submit`), and also when the field loses focus and when the page becomes hidden; and `setInputValue` for a node with a held report is dropped, whatever its `seq`, since applying it would overwrite typing Swift has not heard of.
- A field that leaves the page with a report held sends nothing.

**Text fields (v9).** Swift listens for `spar-submit` on an `input` that is not a search field only when an `onSubmit` applies to it; the renderer puts the listener on the element's own `keydown`.

- Submit: a `keydown` of `Enter` with no modifier held, outside text composition, sends one `spar-submit` message with no `value`, and its default is prevented.
  Composition is an `isComposing` event, or `keyCode` 229, which Safari uses for the Enter that ends a composition after it has already cleared `isComposing`.
  A field Swift does not listen on for `spar-submit` keeps Enter as it was.
- Every edit is reported as it is made, so the `input` reports of what was typed are always sent, and received, before the `spar-submit`; Swift therefore has the text in the binding when the action runs.
  No text travels with the submit, so a secure field's text is never sent by it.
- A `textarea` never listens: Enter is a newline in a text editor.
- The element is an `input` of any `type` but `search`, which has its own submit (above).

**Text editors.** A `textarea` with the class `spar-texteditor` grows with its text between a minimum and a maximum height that its CSS takes from `--spar-editor-min-lines` and `--spar-editor-max-lines`, then scrolls.
Where `CSS.supports("field-sizing", "content")` is true, the stylesheet does it and the renderer does nothing.
Otherwise the renderer sets the element's height from its `scrollHeight` after each `input`, after each `setInputValue` for it, and when its width changes, and the minimum and maximum clamp the result.
This is renderer behavior with no wire change: a renderer without it shows an editor of its minimum height that scrolls.

**History.** `pushHistory(url, index)` and `replaceHistory(url, index)` take a string and an integer (`invalidValue` otherwise).
They call `history.pushState` and `history.replaceState` with the URL and the state `{ spar: index }`.
A `popstate` listener on the root is attached to the window, and forwards the state's index in `value`, so Swift restores its own record of that entry rather than reading the URL.
An entry the renderer finds with no index of Swift's forwards the location's fragment in `value` instead.
Swift reads a fragment that begins `#/` as a path: it shows the path, records it as the entry after the current one, and re-stamps the browser's entry with `replaceHistory` so Back and Forward find it.
A path the app can't read is warned about, and `replaceHistory` gives the entry the current path's URL again, so the screen and the URL agree.

**The title.** Setting `data-spar-title` on the root also sets `document.title` to its value.

**Files.** Swift opens and saves the user's files through the page with calls on an app's root (`docs/files.md`); on any other node they're `wrongNodeType`, an extension instance's root `unknownMethod`, and other arguments `invalidValue`.
The page answers each call that has a request id with a `sparfile` event on the root, which Swift listens for: a custom event whose detail is the answer's JSON text, with the id.

| Call | Arguments | Answer |
| --- | --- | --- |
| `chooseFiles` | id, extensions (string, comma-separated; empty for any), multiple (bool) | `{"id","files":[{"file","name","size"}]}`, none if the user cancelled; `file` names the file in later calls |
| `readFile` | id, file, offset, length (ints) | `{"id","bytes"}`: up to `length` bytes from `offset`, at most 512 KiB, as base64; none at the end of the file; or `{"id","error"}` |
| `releaseFile` | file | none: the page lets the file go |
| `saveFile` | id, suggested name, extensions (strings) | `{"id","name"}`, the name the user chose, or `{"id"}` if they cancelled; the id names the save in later calls |
| `writeFile` | id, save, offset (ints), bytes | `{"id"}` once the chunk is written at `offset`, or `{"id","error"}`; a chunk that ends at or before what's written already is answered without writing it again, and one at any other offset fails |
| `finishFile` | id, save | `{"id"}` once the file is complete, or `{"id","error"}` |
| `cancelFile` | save | none: what was written is discarded |

A save goes to the file the user picks with the browser's save picker where there is one, written as chunks come; otherwise the page keeps the chunks and downloads them as the suggested name when the save finishes.

A server's page answers reads apart from its counted messages, and a page in a desktop app hands the calls to the desktop app; "Transports" below has both.

**Opening a URL (v5).** Swift opens a URL in the user's default app for it with `openURL(id, url)`, a call on an app's root: an int and a string.
On any other node it is `wrongNodeType`, on an extension instance's root `unknownMethod`, and other arguments `invalidValue`.
The page answers every call with a `sparopen` event on the root, whose detail is the JSON text `{"id":<n>,"opened":<bool>}`, after the frame that carried the call has been applied.

- The page parses the string as an absolute URL and refuses it, answering `opened: false`, unless its scheme is `http`, `https` or `mailto`.
  A `file` URL is refused, since a server's app names files on the server's machine, and so is every other scheme, so an app can't start an arbitrary handler.
- Otherwise it calls `window.open(url, "_blank", "noopener,noreferrer")`, so the new tab has no `opener` and no referrer, and answers `opened: true`.
  A browser lets a page open a tab only while the user's click or key press is still fresh, which `navigator.userActivation.isActive` says.
  When it is not, the page opens nothing and answers `opened: false`, so the browser's popup blocker never shows and the app can show the address as text.
  A browser without `navigator.userActivation` can't be asked, so the page tries and answers `opened: true` unless `window.open` throws.
- A tab opened with `noopener` gives the page nothing back, so `opened: true` means the page asked the browser while the activation was live; it can't tell a user's own popup setting from success.
- In Wasm the click, Swift's handler and the frame that carries the call run in one task of the page, so the activation is fresh.
  On a server the click travels to the session and the call travels back, so on a slow link or a busy session the activation may have run out; the answer is then `opened: false`.
- A page in a desktop app whose bridge says `openURL: true` doesn't open the tab itself: after the scheme check it hands the request to the app, with the bridge message `{"openURL":{"id":<n>,"url":"<url>"}}`, and the app answers `{"urlAnswer":{"id":<n>,"opened":<bool>}}` once the system has taken or refused it ("Transports" below).
  The system opens it with no popup blocker, so no activation is needed.
  A desktop app built before this has no `openURL` in its bridge, would never answer, and is never asked: its page opens the tab itself, under the activation rule above.
- A call the page has no answer to when it goes away is answered `opened: false`: a request the desktop app hasn't answered when the page closes, and, on the Swift side, every call still waiting when the page or session ends, and any made after.
  Each call is answered once, so a late answer is ignored.
- A `Link` view uses none of this and adds no op, field, event or call: it is an `a` element with `href`, `target="_blank"` and `rel="noopener noreferrer"`, set with `setProp`, and the browser opens the tab itself on the user's click, with no activation rule to lose.
  Swift sends an `href` only for an `http`, `https` or `mailto` address, and the `javascript:` check under `setProp` still applies.

**Extension instance sessions.** An instance's session owns only its root, not the page:

- `pushHistory` and `replaceHistory` are `unknownMethod`, and a `popstate` listener on its root never fires.
- `data-spar-title` and `data-spar-overlay` on its root are plain attributes.
- Its root's `keydown` and `keyup` listeners hear only keys pressed inside the root, with the same shortcut rules.
- `emitEvent(json)` on its root hands the app the JSON text of an event; it takes one string that parses as JSON (`invalidValue` otherwise), and on an app's root it is `unknownMethod`.
- When the session ends, the renderer removes everything it rendered, every listener it added, and the attributes and styles frames set on its root.

**Plugin elements.** A plugin kind `namespace/name` creates the custom element `spar-namespace-name` (`charts/line` is `<spar-charts-line>`).
The first time an element of a namespace is created, the renderer imports that plugin's renderer module, once; the module defines the custom element, and the browser upgrades every such element in place.
Until then the element is a plain, inert element, and every patch applies to it at once: attributes, properties, children and listeners.
A `call` on a plugin element names one of the element's own methods: an identifier that isn't a member every element has, such as `remove` (`unknownMethod` otherwise); before the element is defined, its calls wait and then run in order.
If a module fails to load, the renderer sends one `error` with code `pluginLoadFailed` and offset 0, since no frame is at fault, and that plugin's elements stay inert.
`hello`'s `plugins` lists the namespaces whose renderers the page can load, loaded or not.

**Sizes.** `listen <node> "resize"` watches the element with the renderer's one `ResizeObserver`, and `unlisten`, or removing the node, stops watching it.
The renderer sends the content-box sizes the observer reports, one `sizes` message for each of its callbacks, so at most one per rendering frame.
An element that isn't rendered, such as one inside an element with `display: none`, isn't reported, so Swift keeps its last size rather than seeing zero.

**The view that fits (v7).** An element with `data-spar-fits` holds the candidates of a `ViewThatFits`: its child elements, in order of preference.
The attribute names the axes it measures, `horizontal`, `vertical`, or both separated by a space; the runtime also gives the element the class `spar-fits`.
The renderer shows one child and sets `hidden` on the others, so they take no space and are out of the accessibility tree and the focus order; it sets and clears `hidden` itself, and a frame never does.
Swift is told nothing and sends no choice: the page decides, so there is no round trip, and a server shows the right child at once.
The renderer adds one child of its own to the element, `div.spar-fits-probe`: empty, hidden from assistive technology, out of the flow, as wide as the element (and as tall where the height is offered).
It watches the element's size through it, since a resize observer's callback may not change the size of what it observes; Swift never sees it, and its inserts are unaffected: `before` names a node Swift sent, and a child inserted with `before` 0 goes after the probe.
The candidates are the element's other children, in order.

- The space offered is the element's own content-box size on each measured axis, taken with every child hidden: the element takes all the space it is offered along a measured axis, so with nothing in it, that is the space.
  An axis on which that size is zero has no bound (a vertical scroll view's height, or a parent sized by its content), and any child fits it.
- A child's ideal size is its max-content size: its width with every line of text unwrapped, and its height at that width.
  The renderer measures each child by taking it out of the flow for the moment (absolutely positioned, `visibility: hidden`, `width: max-content`), reading its box, and restoring its styles; nothing is painted and nothing is observed to change.
- A child fits when its ideal size is no more than the space offered on every measured axis, within 1/32 px.
  The first that fits is shown, and the last when none does.
- It decides again, in the same task as the change and before the next paint, when a child is added or removed, when a text or an attribute (`class`, `style`) inside the element changes, when the probe's size changes, and when fonts finish loading.
  It never decides between a change and the paint that follows, so a different child is never seen to flash in.
- An element that isn't rendered (inside `display: none`) keeps its last choice.

**The layout overlay.** Setting `data-spar-overlay` on the root to `layout` shows the layout overlay, and removing it hides it.
The overlay is a fixed layer, `div.spar-layout-overlay`, appended to the document's body, that never takes the pointer and is hidden from assistive technology.
It outlines every element with a `spar-` class, and highlights and labels the one under the pointer: `Button 84×32 · offered 480×640 · fills —`, giving its border-box size, its parent's content-box size, and the axes it fills by its `spar-fill-h` and `spar-fill-v` classes.
An element with the `spar-compress-h` class, one that gives up width in a row whose children don't fit, adds `· compresses width`: `Text 96×20 · offered 480×640 · fills — · compresses width`.
Dialogs in the top layer draw above it.

**Motion.** `animate` opens an animated segment of the frame, which runs until the next `animate` or the frame's end.
Its scope is an element, or 0 to end the open segment without opening another.
Its duration (seconds, at least 0) and bounce are numbers, or both null to use the `--spar-motion-spring-duration` and `--spar-motion-spring-bounce` tokens (`invalidValue` otherwise).
Within a frame:

- When the renderer reaches `animate`, it measures the Swift-made elements in the scope's subtree that it hasn't measured in this frame, as they stand after the ops before it.
- An element created in this frame and inserted, in a segment, into an element that wasn't, enters: it plays its transition in.
- After the frame's last op, the renderer measures the elements again, and each whose box moved or changed size animates from its old box to its new one; a move is measured apart from its parent's.
- The spring is the segment's that measured the element, or that the element entered or left in.

`leave` starts an element leaving, outside any segment as well as in one: it becomes `inert` and `aria-hidden`, is held out of flow where it was, and plays its transition out.
Its id stays valid: Swift removes it with `remove` after the renderer reports it in a `left` message, sent once its exit ends, with every element whose exit ended in the same turn.
An `insert` of a leaving element brings it back: it is in flow again, its exit plays backwards from where it got to, and it isn't reported left.

`data-spar-transition` on an element names its transition, as effects separated by spaces: `opacity`, `scale`, `move-top`, `move-bottom`, `move-leading`, `move-trailing` and `identity`.
An effect prefixed `in:` applies only to entering and one prefixed `out:` only to leaving; without the attribute an element fades.

With `prefers-reduced-motion: reduce`, while the page is hidden, or where the page can't animate, segments animate nothing, and a leaving element is hidden at once and reported left in the same turn; when the page becomes hidden, every animation in progress ends, and its leaving elements are reported left.

**`setInputValue`** applies only to `input` and `textarea`.
The renderer counts the `input` events it reports for each node; that count is the `seq` in the event.
`setInputValue` sets the value only if its `seq` is at least the latest count reported for that node, so Swift's answer to the latest edit applies and a late answer to an earlier edit does not.
It assigns the value only when it differs from the current one, so the cursor doesn't move when nothing changed.

**Apply error codes**

| Code | Meaning |
| --- | --- |
| `unknownNode` | The op names a node that doesn't exist: never created, or removed |
| `duplicateNode` | `create` or `createText` uses an id used before, or 0 or 1 |
| `unknownString` | A sid that hasn't been defined |
| `stringOutOfOrder` | `defineString` with a sid that isn't the next one |
| `wrongNodeType` | An op on the wrong kind of node: `loadPDF` on an element with no `data-spar-pdf` attribute, `setText` on an element, an element op (including `leave`, and `animate`'s scope) on a text node, inserting into a text node, `select` or `setInputValue` on something other than `input` or `textarea`, `showPopover` or `hidePopover` on an element with no `popover` attribute |
| `invalidInsert` | Inserting, removing or leaving the root, a cycle, or a `before` that isn't another child of `parent` |
| `forbiddenKind` | A forbidden kind, or one that matches no kind pattern |
| `forbiddenProp` | A forbidden attribute or property, or a script URL |
| `unknownMethod` | A `call` method the node doesn't take |
| `invalidValue` | A malformed key or event name, a bool or bytes style, a bytes property, or a property assignment that threw |
| `unknownPlugin` | A plugin kind whose namespace has no renderer |
| `pluginLoadFailed` | Sent on its own, with offset 0, when a plugin's renderer module fails to load |

## Fixtures

`Tests/ProtocolFixtures/` holds frames with their expected decoded form or error, shared by the Swift and TypeScript tests.
Its `README.md` describes the file format.

## Transports

How a backend carries frames and messages is outside the patch protocol: it adds nothing to either, and changing it doesn't change the protocol's version.
Wasm and the desktop hosts carry them within one machine, and nothing is lost between them.
A server carries them over a network, which can drop, so its transport can resume a session.

### WebSocket (server mode)

The page opens a WebSocket to `/session` on the server that served it (`docs/server.md`).

- Each **binary** message from the server is one patch frame: the app's, which starts with the frame header's magic, or an extension instance's, marked by a zero byte, the instance's session id in UTF-8, and another zero byte before the frame.
- Each **text** message from the page is one renderer message, as above, or one of the transport's for extensions, below.
- Each **text** message from the server is JSON, never a frame: a control message from the server itself, or a message from the page's session about its extensions.

The server's control messages:

| Control message | When |
| --- | --- |
| `{"session":"<token>"}` | First, on a new session: the token the page reconnects with, 32 lowercase hexadecimal digits (128 random bits). |
| `{"resume":{"received":<n>}}` | First, on a reconnect the server accepts: it has the page's first `n` messages. |
| `{"expired":true}` | On a reconnect the server can't accept: the session has ended, or no longer has what the page missed; or when a session ends for sitting idle. The server closes the socket with 1000, and the page starts a new session. |
| `{"refused":"<reason>"}` | When the server turns the client away: its authentication hook doesn't admit it, the page's origin isn't allowed, a limit was met, or its user's sessions were ended. The server closes the socket with 1008 (policy violation); the page stops, shows the reason, and doesn't reconnect. |
| `{"refused":"<reason>","signIn":"<path>"}` | The same, when the reason is that the client isn't signed in (`You're not signed in.` or `You've been signed out.`) and the server has a sign-in (`docs/server.md`, "Signing in"). `signIn` is the path of the app's sign-in page. After showing the reason, a page that finds the path begins with a single `/`, with no backslash, space or control character, goes to `<path>?return=<its own path and query, percent-encoded>`; any other value is ignored. An older page ignores the field. |
| `{"suspend":"<path>"}` | When the session's app calls `ServerSession.suspend(toPath:)`, to every window's page, not kept for a reconnect, and as the first message on a connection to a window that is suspended, in place of `resume`. A page whose `hello` said it can suspend, if the path begins with a single `/` and has no backslash, space or control character, removes every node of the app from the document and forgets its nodes, strings and listeners, shows a frame at the path that fills the window, and closes the socket with code 4000, which the server doesn't take for leaving; it keeps the token, its window and the count of messages it received. Any other path is ignored. A page that did not say it can suspend, as an older one, doesn't understand the message, so the server ends its session instead, with `{"refused":"This page is out of date, so it can't be locked. Reload it."}`. |
| `{"navigate":"<path>"}` | When the session's app calls `ServerSession.navigate(toPath:)`; only the session's first window's page gets it, and it isn't kept for a reconnect. The page, if the path begins with a single `/` and has no backslash, space or control character, leaves on purpose as when it closes (1000), so the session ends at once, tells a desktop app the session has gone (`{"ended":true}`), and calls `location.replace(<path>)`. Any other path is ignored. An older page ignores the message and stays. |

A suspended window comes back by reconnecting as for a dropped connection, `/session?session=<token>[&window=<id>]&received=<n>`, with `&resume=1`.
The server runs the authentication hook with purpose `resume`, and a refusal answers `{"refused":…}` on that connection alone, closed with 1008, while the session stays suspended.
On admission the server answers `{"resume":{"received":<n>}}` as for any reconnect, then the window's whole tree in one frame: the runtime starts its string table again, so the frame defines every string it uses from the first id, then creates the nodes from the root down with the ids and handler ids they had, sets their properties, styles, classes, listeners, text and the text inputs hold, inserts them, and reopens the dialogs and popovers that were open.
That is what a first mount into an empty root sends, with the session's string table and the handler ids unchanged, so the runtime's own frames carry on from it.
The page starts a new node model and string table when it suspends, so it takes the frame as a first mount; it removes its frame once the frame has arrived.
The server sends the window nothing between the suspension and that frame: it holds back what the session sends until the session says the window's tree is about to go out.
A reconnect without `resume=1` to a suspended window gets `{"suspend":"<path>"}` and no frame.

Extensions run on the server, beside the page's session (`docs/server.md`, "Extensions"):

| Message | Direction | Meaning |
| --- | --- | --- |
| `{"load":"<id>"}` | page → server | Start an extension, as the desktop page asks for `app://spar/extensions/<id>.json`. |
| `{"loaded":{"id":"<id>","info":"<info>"}}` | server → page | It's running; `info` is the JSON text of what its helper says it is, as on the desktop. |
| `{"loadFailed":{"id":"<id>","reason":"<reason>"}}` | server → page | It can't run, and why. |
| `{"instance":"<session>","message":"<message>"}` | page → server | A message from an instance's renderer, as the desktop page posts it with its session. |
| `{"instanceEnded":{"session":"<session>","reason":"<reason>"}}` | server → page | The instance's helper stopped; its extension's slots fail with the reason. |

The page answers a file read (above, "Files") with `{"fileRead":"<answer>"}`, the answer's JSON text, instead of the `sparfile` event: a read's answer can be large, so it isn't counted or kept with the page's other messages, and one sent while the page is disconnected is dropped.
When a window's page returns, the session asks again for every read still unanswered, with the same id; reads change nothing, and an answer that comes twice is ignored.
The server limits the bytes of these answers (`docs/server.md`, "Limits").

A desktop app showing a server's app talks to the session through its pages (`docs/server.md`, "Desktop apps on a server"), with text messages counted as the others are:

| Message | Direction | Meaning |
| --- | --- | --- |
| `{"desktop":{"hello":{"version":1,"platform":"macOS","menus":true,"windows":true}}}` | page → server | The page is in a desktop app, on `macOS`, `linux` or `windows`, which draws the menu bar from the session's menus if `menus`, and opens windows if `windows`. Sent before the renderer's `hello`. Windows' pages draw the menu bar whatever they say. A Windows desktop app may add `"drawsBar":true`: it merges the session's menus with its own and hands the bar back (`bar`, below), so the session sends it `menus` as to a native bar, and still draws the bar in the page. Other platforms' `drawsBar` is ignored. |
| `{"desktop":{"key":<bool>}}` | page → server | The page's window became the desktop's frontmost window, or stopped being; the menus follow the frontmost window's focused values. |
| `{"desktop":{"command":"<id>"}}` | page → server | The user chose a command in the desktop app's menu bar. A command from the bar before the latest still runs, since the desktop app may still have shown it; an id from an older bar does nothing. |
| `{"desktop":{"menus":<menu bar>}}` | server → page | The whole menu bar, sent again whenever what it shows changes. |
| `{"desktop":{"bar":<menu bar>}}` | page → server | Only from a desktop app that said `drawsBar`: the session's menus merged with the app's own, with the `version` of the session's bar it was merged from. The session's items keep their ids; the app's have ids beginning `app:`, which the session never issues. Every window of the session draws it, until a newer one comes. A bar whose `version` is older than the session's latest, or than the one drawn, is dropped. An app item's shortcut that a session item has is taken away, and reported once. |
| `{"desktop":{"appCommand":"app:<id>"}}` | server → page | The user chose one of the app's items in the drawn bar, or pressed its shortcut: the page passes `{"appCommand":"app:<id>"}` to the desktop app, which runs it, and ignores an id that isn't in the last two bars it sent. |
| `{"desktop":{"openWindow":{"window":"<id>","group":"<group>","title":"<title>"}}}` | server → page | Open a window, whose page joins the session as that window; a window that's open is brought to the front. |
| `{"desktop":{"closeWindow":"<id>"}}` | server → page | Close that window. |
| `{"desktop":{"perform":"<command>"}}` | server → page | Carry out a standard command chosen in a menu bar the page draws, as on Windows: `undo`, `redo`, `cut`, `copy`, `paste`, `selectAll`, `close`, `quit` or `about`. |

A page in a desktop app also passes the app the requests of the session's app, and takes its answers, through the bridge (`docs/server.md`, "Desktop apps on a server"):

| Message | Direction | Meaning |
| --- | --- | --- |
| `{"openURL":{"id":<n>,"url":"<url>"}}` | page → desktop app | Open this `http`, `https` or `mailto` URL in the user's default app; the page has refused every other scheme already, and the app checks again. |
| `{"urlAnswer":{"id":<n>,"opened":<bool>}}` | desktop app → page | Whether the system took it; the page tells the session with a `sparopen` event. |
| `{"desktop":{"signIn":"<path>"}}` | page → desktop app | Sign this window in through the system's authentication session or default browser, starting at the server's page `<path>`, which is the page's own `location.pathname`. The bridge's `window.sparDesktop.signIn()` posts it, for the server's own pages only; the app ignores a path that doesn't begin with a single `/` or holds a query, fragment, backslash, space or control character. Unlike the others here, this one is not sent to the session. |

The desktop app starts the sign-in at `<server><path>?redirect_uri=<uri>&state=<state>&code_challenge=<challenge>&code_challenge_method=S256`, with a loopback `http://127.0.0.1:<port>/spar-callback` or, on macOS, `spar-<bundle id, lowercased>:/signin` as the redirect.
The window then loads `<server>/spar/sign-in?code=<code>&code_verifier=<verifier>` (`docs/server.md`, "Signing in").
The desktop app shows its own pages for the wait, with a `spar-remote:cancel` link (shell pages only, as `spar-remote:retry` is) that ends the attempt.
None of this changes the patch protocol's version.

A menu bar is `{"version":<n>,"menus":[{"title":"<title>","items":[<item>,…]},…]}`, and each item is one of:

- `{"command":"<n>.<index>","title":"<title>","shortcut":<shortcut>,"enabled":<bool>,"checked":<bool>}`, one of the app's commands, sent back by its id when chosen; `shortcut` is optional;
- `{"standard":"<command>","title":"<title>","shortcut":<shortcut>}`, a command the desktop app carries out itself, named as in `perform`, or `about`, `hide`, `hideOthers`, `showAll`, `minimize`, `zoom` or `bringAllToFront`;
- `{"separator":true}`.

A shortcut is `{"key":"<one character>","modifiers":["command","shift","option","control"]}`, with any of the modifiers.

A session has window `1` to start with, and at most 20 windows at once.
A window the session opens is joined, and returned to after a drop, as `/session?session=<token>&window=<id>&received=<n>`; a page joining a window for the first time sends `received=0`, and the server answers `resume` as for a return.
Each window has its own connection, counts and replay log, and the session ends when its last window has gone.

Each side counts what it has received: the page, its session's binary and text messages, but not the server's control messages; the server, the page's messages.
When the connection drops, the page opens `/session?session=<token>&received=<frames>`, with `&window=<id>` for a window other than the first.
The server answers `resume` with its count, then sends again the frames after the page's count, then carries on.
The page sends again its messages after the server's count, then the ones it queued while disconnected, then carries on.
A page that gets `expired`, or whose own queue no longer reaches back to the server's count, starts a new session.

Neither side acknowledges as it goes, so each keeps only what's recent: the server, its latest frames up to a number of bytes (8 MiB); the page, its latest 1,000 messages.
A reconnect that needs more than they kept starts a new session.

A session waits for its page to reconnect for the server's reconnect window (60 seconds by default).
A page that closes its socket with code 1000 or 1001, as a browser does when the tab closes or navigates, has left on purpose, and its window goes at once, ending the session if it was the last; any other close, or none, waits.
A page that reloads starts a new session.
When the server closes a connection, it sends the control message and a close frame, and reads on until the page answers with its own close frame, or for two seconds, before closing the socket.

## Versioning

The renderer rejects frames with a version it doesn't support and sends an `error` message.
New ops or fields mean a version bump.
Swift doesn't send patches until it has the `hello` message.

**v2** adds `pushHistory` and `replaceHistory`, the `popstate` event's `value`, the root's `data-spar-title`, and `location` in `hello`; then `showModal` and `close` on dialogs, and the handling of a dialog's `cancel` listener; then `resize` listeners, the `sizes` message, and the root's `data-spar-overlay`; then plugin elements as custom elements, calls to their own methods, the `pluginLoadFailed` error, and `hello`'s `plugins` as the loadable namespaces; then extension instance sessions: `hello`'s `instance` and `element`, the `input` and `end` messages, and `emitEvent`; then `value` for any custom event whose `detail` is a string; then `hello`'s `platform`, which decides what a shortcut's `.command` means; then motion: the `animate` and `leave` ops, the `left` message, and `data-spar-transition`; then menus, which the renderer opens and moves through itself from their ARIA structure.
v2 stays open through phase 2, collecting that phase's additions, and is frozen when phase 2 ends.

**v3** adds the bytes value (tag 6), for opening and saving files (`docs/files.md`), and the file calls on an app's root.
It only adds to v2, so a v3 renderer reads v2 frames too, and says so with `"protocol":[2,3]` in its `hello`: an extension built for v2 still runs in a v3 app, and a v3 runtime accepts any `hello` whose range includes 3.

**v4** adds renderer behavior in the places the controls need it: tooltips (`data-spar-help`, above), sliders: coalesced `input` reports for a range input, the `spar-editing` event, and `setInputValue` dropped while a report is held (above), search fields: clearing, `spar-submit`, `data-spar-debounce`, and a held report sent before any other message (above), the alignment string of `scrollIntoView` (see "`call`"), menus that hold a choice (`menuitemradio`, opening at the checked item, and a scrolling height), context menus (`data-spar-contextmenu`, above), radio groups (arrow keys that move the focus and click), toolbars (arrow keys that move the focus), lists (the keyboard, focus and `spar-select` requests of a selectable list, above), and popovers (above), which also add two `call` methods, `showPopover` and `hidePopover`, legal only on an element with a `popover` attribute.
A renderer that lacks the slider behavior would send every `input` at once and never send `spar-editing`, so `onEditingChanged` would not fire; one that lacks the search field behavior would send every keystroke, never send `spar-submit`, and leave the clear button to do nothing; one that lacks the list behavior would leave every row out of the Tab order and send no selection; a v4 renderer says it has them by speaking v4.
It only adds to v3, so a v4 renderer reads v2 and v3 frames too, and says `"protocol":[2,4]` in its `hello`: an extension built for v2 or v3 still runs in a v4 app, and a v4 runtime accepts any `hello` whose range includes 4.
Frames are written as v4 and the ops and values are unchanged; a renderer that speaks only v3 refuses them by their version byte.

**v5** adds drag and drop (above): the `data-spar-drag` and `data-spar-drop` attributes; the `spar-dragstart`, `spar-dragenter`, `spar-dragleave`, `spar-drop` and `spar-dragend` events; and two event fields, `x` and `y` on `spar-drop`, with `value` on `spar-dragend` as for any custom event whose detail is a string.
A renderer that lacks it starts no drag, so `.draggable` and `.dropDestination` do nothing; a v5 renderer says it has it by speaking v5.
v5 also adds the touch and drag filter on `pointerenter` and `pointerleave` (see "Hover"), with no new op, field or event; a v4 renderer sends them for a finger too.
It only adds to v4, so a v5 renderer reads v2 to v4 frames too, and says `"protocol":[2,5]` in its `hello`: an extension built for an earlier version still runs in a v5 app, and a v5 runtime accepts any `hello` whose range includes 5.
Frames are written as v5 and the ops and values are unchanged; a renderer that speaks only v4 refuses them by their version byte.
v5 also adds opening a URL (above): the `openURL` call on the root, the `sparopen` event, and the desktop bridge's `openURL` and `urlAnswer` messages.
A renderer that lacks it ignores the call and never answers, so a call to `openURL` would wait forever; a v5 renderer says it has it by speaking v5.
**v6** adds the viewer's time zone (above): `hello`'s `timeZone`, and the `timeZone` message.
A renderer that lacks it says no zone, so an app reads UTC; a v6 renderer says it has it by speaking v6.
It only adds to v5, so a v6 renderer reads v2 to v5 frames too, and says `"protocol":[2,6]` in its `hello`: an extension built for an earlier version still runs in a v6 app, and a v6 runtime accepts any `hello` whose range includes 6.
Frames are written as v6 and the ops and values are unchanged; a renderer that speaks only v5 refuses them by their version byte.
**v7** adds the view that fits (above): the `data-spar-fits` attribute, and the renderer behaviour that goes with it.
A renderer that lacks it shows every child of the container at once, so a `ViewThatFits` shows all its views; a v7 renderer says it has it by speaking v7.
It only adds to v6, so a v7 renderer reads v2 to v6 frames too, and says `"protocol":[2,7]` in its `hello`: an extension built for an earlier version still runs in a v7 app, and a v7 runtime accepts any `hello` whose range includes 7.
Frames are written as v7 and the ops and values are unchanged; a renderer that speaks only v6 refuses them by their version byte.
**v8** adds refusing a drop (see "Drag and drop"): the `refuseDrops` op, the `refused` value of `spar-dragend`, and the renderer behavior that goes with them.
A renderer that lacks it would treat every destination as taking the drag; a v8 renderer says it has it by speaking v8.
It only adds to v7, so a v8 renderer reads v2 to v7 frames too, and says `"protocol":[2,8]` in its `hello`: an extension built for an earlier version still runs in a v8 app, and a v8 runtime accepts any `hello` whose range includes 8.
Frames are written as v8; a renderer that speaks only v7 refuses them by their version byte.
**v9** adds taps (see "Taps"): the `data-spar-tap` attribute, the `spar-tap` event, and the renderer behavior that goes with them; and the fragment in a `popstate`'s `value` for an entry Swift didn't make (see "History").
It adds links in text that the app opens itself (see "Links in text"): the `data-spar-link` attribute, and the renderer keeping the browser from following such a link.
It adds submitting a text field (see "Text fields"): `spar-submit` on a single-line `input` that is not a search field.
It adds PDF viewers (see "PDF viewers"): the `data-spar-pdf` attribute, the `loadPDF` call that brings a document's bytes to it, and the frame the renderer makes.
It adds scroll position (see "Scroll position"): the `data-spar-scroll-position` and `data-spar-scroll-target` attributes and the `spar-scrollposition` event.
A renderer that lacks them dispatches no `spar-tap`, so `.onTapGesture` does nothing, follows a link the app means to open, never sends `spar-submit` for a text field, so `.onSubmit` does nothing, draws no document for a `PDFViewer`, and never reports a scroll position; a v9 renderer says it has them by speaking v9.
It only adds to v8, so a v9 renderer reads v2 to v8 frames too, and says `"protocol":[2,9]` in its `hello`: an extension built for an earlier version still runs in a v9 app, and a v9 runtime accepts any `hello` whose range includes 9.
Frames are written as v9 and the ops and values are unchanged; a renderer that speaks only v8 refuses them by their version byte.
v9 stays open for further additions until it is frozen.
