# Desktop host

On macOS, a Spar app runs as a native process: Swift drives a `WKWebView` in a window of its own, and the same renderer as in the browser draws the page.
`swift run Counter` opens Counter this way.
A desktop app can also show an app that runs on a Spar server, with none of its code: `RemoteApp` (`docs/server.md`, "Desktop apps on a server"), or a `RemoteWindowGroup` beside its own windows (see "Remote windows beside local ones").

## Scenes and windows

An app's `body` lists its scenes.
Each `WindowGroup` is a kind of window: one without a value type opens at launch if it's the first, and one `for` a value type opens a window per value.

```swift
var body: some Scene {
    WindowGroup("Workspace") { ContentView(model: model) }
    WindowGroup("Record", for: Record.ID.self) { id in RecordView(id: id, model: model) }
}
```

- Each window is a `DesktopHost` with its own runtime; windows share state through the app's models.
- `@Environment(\.openWindow)` opens a group's window by id, or the window for a value; a value whose window is already open brings that window to the front.
  `@Environment(\.dismissWindow)` closes the window a view is in.
- `@Environment(\.timeZone)` is the zone the window's web view reports, which is the system's: each window's page says it in `hello`, as a browser's does (`docs/protocol.md`, "The viewer's time zone"), so an app's own windows and a remote app's read the same value, and a view that reads it is updated when the page notices a new zone on focus.
  No host code is involved.
- A window opens at 1000 by 720 points, or at the size `.defaultSize(width:height:)` gives its group, the first time; a `.defaultSize` nearer a group wins over one around several.
  It's the whole window's size, title bar included.
- The first window of each group saves its frame and reopens where it was, by the name `Spar <group id>`, rather than at its default size.
- In the browser, the page shows the first group without a value type, and opening a window reports a warning.
- A desktop app showing a server's app opens windows, and draws its menus, as these hosts do (`docs/server.md`, "Menus and windows").

## Settings

`Settings { PreferencesView() }` is a scene for the app's settings window.

```swift
var body: some Scene {
    WindowGroup("Library") { LibraryView(model: model) }
    Settings { PreferencesView(model: model) }
}
```

- It is a single local window titled "Settings", with its content an ordinary view in this process, so it reads the app's models like any other window.
- It opens at 520 by 420 points, or at the size a `.defaultSize(width:height:)` on the scene gives it, and saves its frame as `Spar settings` on macOS (the same key in the window placements file on Linux and Windows).
- `@Environment(\.openSettings)` opens it, and the menu item does too.
  Opening it again brings the window already open to the front, so there are never two.
- The menu item is a command built from the scene, not a standard command: on macOS "Settings…" with Command-comma after About in the app menu; on Linux "Preferences" with Ctrl-comma in File above Quit; on Windows "Settings" with Ctrl-comma in File above Exit.
- An app with no `Settings` scene has no such item, and `openSettings()` says so once on standard error and does nothing.
  A second `Settings` scene is ignored, with a warning.
- The settings window never keeps the app alive.
  When the last window other than settings closes, the app quits and the settings window closes with it.
  macOS answers `applicationShouldTerminateAfterLastWindowClosed` from the windows other than settings, and closes the settings window when the last of the others goes; GTK and Windows count the same set.
  An app with a `MenuBarExtra` in the menu bar keeps running, as it does without settings, and keeps the settings window while it runs.
- The browser, WebAssembly and a server's sessions ignore the scene, with a warning once in the browser, as they ignore `MenuBarExtra`.
- There is no `scenePhase`.

## Remote windows beside local ones

`RemoteWindowGroup` is a scene of windows that show a Spar server's app, beside the app's own windows and its `Settings`.
On macOS, Linux and Windows, `RemoteApp.run` is an app whose only scene is one of these.

```swift
@main
struct ViewerApp: App {
    var body: some Scene {
        RemoteWindowGroup(server: { secret in try await LocalServer.start(secret: secret) })
            .onQuit { await LocalServer.stop() }
        Settings { ConnectionSettingsView() }
            .commands { CommandGroup(after: .appInfo) { Button("Switch Server…") { switchServer() } } }
    }
}
```

- It takes a fixed `server: URL` or a `server` closure, and `allowedNavigation`, as `RemoteApp.run` does (`docs/server.md`, "Desktop apps on a server"); the starting, can't-start and unreachable pages, the `spar-remote:retry` link, the desktop cookie, `RemoteApp.connection` and `@Environment(\.remoteConnection)` behave as they do there.
- Its title is the windows' title until the page sets one, and defaults to the app's name.
- If it is the app's first scene (no `WindowGroup` without a value type comes before it), its first window opens at launch, as the first `WindowGroup`'s does; after one, it opens no window.
- Its other windows are the ones the server's session opens; `openWindow(id:)` names the app's own groups only.
- `.defaultSize(width:height:)` on it sizes its first window, title bar included; without one, the first window opens as `RemoteApp`'s does.
  The first window saves its frame as `Spar remote <app name>`.
- `.onQuit` on it, or on any other scene, runs through the app's `QuitCoordinator`, after the remote pages have told their sessions they are leaving.
- When the app has a `Settings` scene, the can't-start page has an Open Settings… button beside Try Again, which opens it through the `spar-remote:settings` link; a server's page can't follow that link.
- An app has one `RemoteWindowGroup`; a second is ignored, with a warning on standard error.
- Each remote window keeps a `WKWebViewConfiguration` of its own on macOS, with no handler for the `app` scheme the app's own windows load from, so a remote page can't request `app://spar/…`.
  On Linux the app's own pages share WebKitGTK's default web context, where `app` is registered, so the remote windows' web views are made on a `WebKitWebContext` of their own, which has no such scheme; the remote windows share that context, and the default network session, so sign-in cookies and the desktop cookie stay shared.
  On Windows the app's own web views and the remote ones are in two WebView2 environments, kept in a table by role in the shim (`CWebView2`): the app's own registers `app` and answers `WebResourceRequested` for it, and the remote one registers no custom scheme, has no such handler or filter, and keeps its profile in a folder of its own, the app's WebView2 folder's name followed by ` Remote`, beside it.
  The remote windows share that profile, so their sign-in cookies and the desktop cookie stay shared, and share none of the app's own.
- The last-window rule counts the app's own windows and the remote ones together, and never the settings window: closing the last remote window with only Settings open quits the app, and a `MenuBarExtra` in the menu bar keeps it running, as without remote windows.
- macOS, Linux and Windows show it.
  On Windows the remote windows' menu bar is the session's menus merged with the app's own, as on macOS and Linux, and still drawn by the server's page in each window (see "Menus").
  An app's Settings is reachable on Windows from the can't-start page's button, from its own windows' bar and from a view's `openSettings`.
  The browser, WebAssembly and a server's sessions ignore it, so an app whose only scene is a `RemoteWindowGroup` reports in the browser that it has no `WindowGroup` to show.

## Signing in to a server

A server's sign-in page (`docs/server.md`, "Signing in") signs a remote window in through the system's authentication session or default browser, where the user's passkeys, password manager and browser sign-ins are available.
This is the native-app pattern of RFC 8252: an external user agent, a redirect back to the app, a state and PKCE (RFC 7636).

- The server's page calls `window.sparDesktop.signIn()`, which only the server's own pages have, and the window shows "Continue signing in in your browser" with a Cancel link.
- The app makes a 128-bit state and a 256-bit verifier with the system's secure random source, and opens `<server><page>?redirect_uri=…&state=…&code_challenge=…&code_challenge_method=S256`.
  - **macOS** uses `ASWebAuthenticationSession`, with the callback scheme `spar-<bundle id, lowercased>` (a character a scheme can't hold becomes `-`), over the window that asked, and not ephemeral, so the user's own sessions and passkeys are there.
    The session captures the callback itself, so the scheme needs no `Info.plist` entry and no other app receives it.
  - **Linux and Windows** open the default browser, the way `openURL` does, with a listener on `127.0.0.1` and a port the system chose.
    It answers only `GET /spar-callback` with `Host: 127.0.0.1:<port>`; any other request is a 404.
    The callback gets a small page, "You're signed in. You can close this tab.", and the listener closes.
- A callback is accepted when its state matches, compared in constant time, and it has a code and no `error`.
  Anything else shows the can't-sign-in page, which has Try Again.
- Then the window loads `<server>/spar/sign-in?code=…&code_verifier=…`, whose `303` sets the cookies in the store every remote window shares, and the page loads and connects.
- Cancel, closing the window, a 10-minute timeout, or quitting ends the attempt: the session is cancelled or the listener closes, and, but for a closed window or a quit, the window shows the can't-sign-in page.
- One attempt runs at a time; a second request brings the browser forward, on Linux and Windows, and starts nothing.
- The code and the verifier are never logged, and the verifier goes only to the server, in the completion request.
- A server on this machine (the `server` closure) works unchanged.
- `RemoteApp.connection.signIn()` starts the same flow from the app's own code, such as a "Sign In Again" command, at the sign-in page the server last named; it does nothing before one has.

### A locked session

When the session suspends (`docs/server.md`, "Suspending a session"), a remote window hides the app behind a frame at the path the session names, in the window itself, and closes its connection.
The desktop bridge, `window.sparDesktop`, is given to the top frame only, so the lock page reaches it as `parent.sparDesktop`, which a frame of the server's own origin can: `parent.sparDesktop.signIn()` hands off to the system's authentication session or browser as above, and the lock page calls `parent.sparSession.resume()` once the hand-off's cookies are set.
Each window of the session shows the lock page and resumes on its own.
The window stays open, with its web view and its menu bar, while the session is suspended; a window the user closes while suspended leaves the session as it does otherwise.
Each host's tests load a lock page in a remote window and resume it: macOS in `RemoteSuspendHostTests`, Linux in the `a-lock-page-loads-in-a-frame-of-the-remote-window-and-resumes` scenario against the fixture server, and Windows against a stand-in server, since the Windows host has no Spar server of its own.

A real passkey ceremony can't run in the tests.
Each host's tests stand in for the system: macOS replaces the session, and Linux and Windows replace the default browser's launch, so the whole flow runs offscreen, the loopback listener included.

## Menu bar items

`MenuBarExtra("Timer", image: "timer.png") { TimerView().frame(width: 280) }` is a scene that puts an icon in the system's menu bar and shows a page of the app's when the user clicks it.
Only the window style exists: the content is a page, not a menu of actions.

```swift
var body: some Scene {
    MenuBarExtra("Timer", image: "timer.png", isInserted: $showsTimer) {
        TimerView().frame(width: 280)
        Button("Quit") { quit() }
    }
}
```

On macOS:

- The item is an `NSStatusItem` of variable length, and its page is an `NSPopover` with `.transient` behavior, so it closes when the user clicks elsewhere.
  The popover holds a `DesktopHost` with a runtime of its own, built from the content as a window's is.
  The runtime starts when the item is inserted and keeps its state while the popover is closed.
- `image` is a PNG in the app's `Assets` folder (`AppAssets`, "Images from the app").
  If `timer@2x.png` is beside it, that is the sharper representation.
  The 1x file's pixel size is the icon's size in points, and the system draws it as a template image, so draw it in black with transparency.
  A name that isn't there is reported on standard error, and the item shows its title as text instead of staying invisible.
- The popover is as wide as the content makes itself, with `.frame(width:)`, and as tall as the content.
  The host puts an element behind the content that is exactly the content's box, and sets the popover's `contentSize` from the `resize` events it reports (`docs/protocol.md`, "Messages"), so the height follows the content as it changes, up to the screen's visible height.
  This needs no protocol change.
- `isInserted` is read from the app's state and followed: `false` removes the item and ends its page, and `true` creates it again.
- Views in the popover can use `openWindow`, `dismissWindow` (which closes the popover), `openURL` and `quit`.
  The file panels work too (see "File panels").
- An app with no `WindowGroup` runs as an accessory app: no Dock icon and no app menu.
  An app with windows is an ordinary app.
- The browser ignores a `MenuBarExtra`, with one warning, so an app can share its scenes between platforms.
  A server's session shows only its windows.
On Windows:

- The item is an icon in the notification area, added with `Shell_NotifyIconW` on a hidden window that owns the icon's callback message, with `NOTIFYICON_VERSION_4`.
  The shell's `TaskbarCreated` broadcast, which follows an Explorer restart, adds the icon again, since the restart loses every icon.
  The icon's tooltip is the item's title.
- Selecting the icon with the mouse (`NIN_SELECT`) or the keyboard (`NIN_KEYSELECT`) opens a borderless popup window that holds a WebView2 page with a runtime of its own, built as a window's page is.
  The runtime starts when the item is inserted and keeps its state while the popup is hidden.
  The popup is placed beside the icon, using `Shell_NotifyIconGetRect`: above it when the icon is in the lower half of its monitor's work area, below it otherwise, and always inside the work area.
  Selecting the icon again closes it, and so does the popup ceasing to be the active window (`WM_ACTIVATE`).
  A click on the icon that closes the popup by deactivating it isn't taken as a second click that opens it again.
  Activating a window the popup owns doesn't close it, and neither does activating a window of the popup's WebView2 browser process (`ICoreWebView2::get_BrowserProcessId`), such as the list a `<select>` opens.
  When Windows says the newly active window belongs to another thread or process (`lParam` of `WM_ACTIVATE` is null), the popup looks at the foreground window once the activation has settled, and closes only if it isn't the popup's own or its browser process's.
  Activating anything else, such as another app, the desktop or the taskbar, closes it.
- `openPanel` and `savePanel` work in the popup: the system's file dialog is owned by the popup, which stays shown while the dialog is up and takes the focus back when it closes.
- `image` is a PNG in the app's `Assets` folder, decoded with the Windows Imaging Component (a system API, so no dependency) and made into an icon with `CreateIconIndirect`, with its alpha.
  The `@2x` file is used when the display's scale is 150% or more, and the picture is scaled to fit the size the notification area uses (`SM_CXSMICON` at the system's DPI).
  A picture that isn't square keeps its proportions, with its longer side at that size, and is centered on a transparent square, not stretched.
  Windows has no template images, so the host makes the icon one, as macOS does: each pixel keeps its alpha and its color becomes white on a dark taskbar and black on a light one.
  The taskbar follows `SystemUsesLightTheme` under `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`, and a missing value means dark.
  When the icon's window hears `WM_SETTINGCHANGE` with `ImmersiveColorSet` and the taskbar's color has changed, the icon is made again and given to the shell with `NIM_MODIFY`.
  A name that isn't there, or a file Windows can't read, is reported on standard error, and the item shows the default application icon, with its title as the tooltip.
- The popup is as wide as the content makes itself, with `.frame(width:)`, and as tall as the content, up to the work area's height, from the same `resize` reports as on macOS.
  The page can't measure itself while the popup is hidden, so the first time it opens it may show for a moment at its starting size, 320 by 200 points, before it takes the content's.
- `isInserted` is followed: `false` removes the icon and ends the popup's page, and `true` adds a new one.
- Views in the popup can use `openWindow`, `dismissWindow` (which hides the popup), `openURL`, `quit`, and the file panels (`openPanel`, `savePanel`, `openFiles`, `saveFile`).
- Windows 11 may put a new icon in the overflow area until the user pins it to the taskbar.
  Nothing in the app can change that.
- An app with no window group has no window to open at launch, and keeps running until a view calls `quit`.

On Linux:

- GTK 4 has no tray API, so the item is a StatusNotifierItem on the session bus, through GIO, with no library beyond GTK's own.
  It owns `org.kde.StatusNotifierItem-<pid>-<n>`, exports the `org.kde.StatusNotifierItem` object at `/StatusNotifierItem` with `Title`, `Id`, `Category`, `Status` and `IconPixmap`, and registers with `org.kde.StatusNotifierWatcher`.
- KDE, and desktops with an AppIndicator extension, run a watcher and show the item.
  Stock GNOME has none, so the item isn't shown, and its page opens as an ordinary window at launch, which keeps the app reachable.
- A watcher counts only when it has a host to show its items, so the item reads the watcher's `IsStatusNotifierHostRegistered` once the watcher appears, and again on its `StatusNotifierHostRegistered` and `StatusNotifierHostUnregistered` signals.
  With no host the item isn't shown, as with no watcher, and its page opens as an ordinary window.
  The item stays registered meanwhile, and is shown as soon as a host registers.
- `image` is the same PNG as on macOS, decoded with GDK and sent as ARGB32 in network byte order, with the `@2x` file beside it as a second size.
  A name that isn't there is reported on standard error, and the item shows a theme icon instead.
- Activating the item, with any click, opens its page.
  The page is a window of the host with a runtime of its own, built from the content as a window's is, and the compositor places it, since GTK 4 on Wayland can't.
  It is as wide as the content makes itself, with `.frame(width:)`, and as tall as the content, from the same `resize` events as on macOS, up to the screen's height.
  Closing it ends its runtime, and the next click opens a new one.
- `isInserted` false takes the item off the bus, which makes the watcher drop it, and true puts it back under a new name.
- A watcher that goes away after it has shown the item, as a shell does when it restarts, is waited for: the app keeps running, and the item registers again when a watcher returns.
- A Flatpak needs `--talk-name=org.kde.StatusNotifierWatcher` to reach the watcher.
- `GtkMenuBarExtraTests` covers the item against a fake watcher on a private session bus (`dbus-run-session`), including a watcher with no host and a host that registers later.

### Quitting from a view

`@Environment(\.quit)` is a `QuitAction` that starts the same quit as Command-Q and the Quit command: the app's `QuitCoordinator` runs, and AppKit's `terminate` is answered once it's done.
A quit already running isn't started again.
It is a general action, for an ordinary app's own Quit button, and the only way out of an app that has only a menu bar item, which has no menu bar.
The browser has nothing to quit, so there it reports a warning.
On Windows the same `QuitCoordinator` runs: the windows close as their close buttons do, so each saves where it is, the items' icons leave the notification area, and the message loop ends.
The Quit command in a window's menu bar starts it too.
On Linux the Quit command and the action start the app's `QuitCoordinator`, which ends the `GtkApplication` once it's done.
`RemoteApp.run` is an app with a `RemoteWindowGroup` there too, so it quits through the same path, with SIGTERM and SIGINT handled on GTK's main loop.

### When the app quits without windows

The app quits when its last window closes and no menu bar item is inserted.
On Linux the app holds its `GtkApplication` with `spar_application_hold` and starts the quit itself when nothing is left, counting its own windows other than settings and the remote windows together.
An item that no watcher shows doesn't count as inserted, so closing its page window, the only way to reach it, ends the app.
An app with an item inserted keeps running with no windows, and an app with only an item has none to close.
When the last item is removed and no window is open, the app quits too, since nothing is left to show and nothing to quit it by.
`MenuBarExtraTests` covers each case, replacing the host's `terminate` and `replyToTerminate` as the remote app's quit tests do.

### Tests keep the status bar clear

On Windows, `Win32DesktopApplication.trayShell` plays that part: the scenarios give it a `RecordingTrayShell`, which records each add and removal and answers where the icon is, so no icon appears in the notification area and the scenarios don't depend on Explorer running.
The icon's window is real, and the scenarios send it the messages the shell would, `SPAR_WM_TRAY` with `NIN_SELECT` and the `TaskbarCreated` broadcast, so the code that handles them runs.

An app made with `showsWindows: false`, as every test does, uses a `HiddenStatusItem` instead of the system's status item, so no icon appears on the screen of the machine running the tests.
It records the image and title the system's item would have been given, the clicks, and how often the popover would have been shown, and the popover's page is a real web view whose size and text the tests read.
`DesktopApplication.makeStatusItem` is the seam; nothing in the tests creates an `NSStatusItem`, so the real item is checked by hand.

## Menus

`.commands { }` on a scene adds commands to the menu bar: `CommandMenu` for a menu of its own, and `CommandGroup(before:after:replacing:)` next to a standard group (`.appInfo`, `.newItem`, `.saveItem`, `.help`).
Their items are views: a `Button` is a command, a `Toggle` a command with a checkmark, and a `Divider` a separator.
`.keyboardShortcut(_:modifiers:)` gives a command its key equivalent, and `.disabled(_:)` greys it out.

The host builds the menu bar under Observation tracking, so when a model the commands read changes, the menu bar is built again and titles, enabled states and checkmarks follow.
Commands read the app's models, not `@State`.
To act on the frontmost window, a window's views publish values with `.focusedSceneValue(\.document, document)`, and commands read them with `@FocusedValue(\.document) var document`, using a `FocusedValueKey` and a property on `FocusedValues` as SwiftUI does.
The menu bar reads the key window's values under the same tracking, so commands follow both the values and which window is key.
When several views in a window publish the same key, the most recently mounted one's value is current, and when it goes, the earlier one's comes back; publishing an equal value doesn't rebuild the menus.

The standard menus are always there: the app menu (About, Hide, Hide Others, Show All, Quit), File (Close, with the `.newItem` and `.saveItem` groups), Edit (Undo, Redo, Cut, Copy, Paste, Select All), Window (Minimize, Zoom, Bring All to Front), and Help when it has commands.
The Edit commands work in text fields, and the Swift binding follows each one.
A `Settings` scene adds its own item to these (see "Settings"): after About in the app menu on macOS, and above Quit or Exit in File on Linux and Windows.

In an app with a `RemoteWindowGroup` (see "Remote windows beside local ones"), the bar follows the kind of window that is key, on macOS and Linux; on Windows each remote window's page draws the merged bar, as below.
While one of the app's own windows is key, settings included, it's the app's own bar.
While a remote window is key, it's the session's menus, converted once to the same layout the app's own bar is rendered from, with the app's commands spliced in:

- the app's `CommandMenu`s go before the session's trailing Window and Help menus;
- its `CommandGroup(after: .appInfo)` items go after the session's About;
- the Settings item goes where the platform puts it: after About, in a group of its own, on macOS.

The app's other command groups (`.newItem`, `.saveItem`, `.help`, and anything `before` or `replacing`) stay in its own windows' bar, since the session's menus have their own commands in those places.
A command's `@FocusedValue` is `nil` while a remote window is key: remote windows publish no focused values to this process.

On Windows the merge is the same, `MenuLayout.merge` with Windows' conventions, but the bar stays in the page, as every Windows window's bar does, so it follows dark mode.
The desktop app's pages say `drawsBar: true` in the bridge, so the session sends them its menus as it does a native bar, and `Win32RemoteGroup` merges each with the app's commands (`MergedMenuBar`) under Observation tracking, and hands every remote window's page the result, which the page passes to its session as `{"desktop":{"bar":…}}`.
The session draws that bar in every window of the session (`SessionDrawnMenuBar`), and until the first arrives, its own, so a slow or older desktop app still has a bar.
The session's items keep their ids and run in the session; the app's items have ids `app:<generation>.<index>`, and choosing one, or pressing its shortcut, sends `{"desktop":{"appCommand":"app:…"}}` back, which the page passes to the app, which runs it; an id from neither of the last two bars is reported and ignored.
Standard commands go back through `perform`, as before.
A bar merged from menus older than the session's latest is dropped, and the app sends a newer one.
When an app item has the shortcut of one of the session's items, the session's wins: the app's item stays without its keys, and the session reports it once.
Every change to the session's menus costs a round trip through the app before the bar updates.
The app's commands read no focused values in a remote window, as on the other platforms.

### Menus in the browser

A browser has no menu bar of its own, so the page draws one when the app asks with `.browserMenuBar(.visible)` on a scene:

```swift
WindowGroup("Mail") { ContentView() }
    .commands { MailCommands() }
    .browserMenuBar(.visible)
```

The bar holds only the app's own commands: the browser has its own Close, editing, and back and forward, so there's no File menu unless the app adds to `.newItem` or `.saveItem`, and no Edit, Go, Window or About.
It's built from the same layout as the desktop's menu bars, as views whose body reads the commands, so titles, enabled states and checkmarks follow the app's models, and its commands read the page's focused values.
By default (`.automatic`, and `.hidden`) the bar isn't shown, and the commands' keyboard shortcuts still work.
A shortcut the browser keeps for itself, such as Control or Command with N, T or W, never reaches the page.

The bar is fixed across the top of the page, and the root keeps its height free above the app's content.
Its menus are `Menu`s in a `role="menubar"` element, which the renderer opens and moves through itself: the arrow keys move along the bar and through a menu, and choosing a command gives the focus back to where it was before the bar, so a command acts where the user was.

## Navigation

When the key window has a navigation stack, a Go menu offers Back (Command-[) and Forward (Command-]), enabled as its history allows.
The window's title is its top screen's `.navigationTitle`, or the window group's title.
A `.toolbar` is part of the page, below the title bar and the in-page menu bar where there is one, on every host; the column that holds it clears the title bar with a border, and the bar sticks below that border.
The area the title bar covers is a border of whatever scrolls (each column of a split view, or the app element without one), never padding, so scrolled content cannot pass under the title bar or the window's buttons.

## Sheets and alerts

Sheets and alerts are the page's own modal `<dialog>`, as in the browser, so they look and behave the same on both backends.
On desktop they come down from just below the title bar, where macOS puts sheets, rather than sitting in the middle of the window.
Menu commands stay enabled while one is open, as they do with native sheets; the page's keyboard shortcuts work only inside the topmost dialog.

## Debug menu

Debug builds have a Debug menu with Show Layout (Control-Option-Command-L), which shows the layout overlay in the key window, with a checkmark while it's on; see "The layout overlay" in `docs/protocol.md`.
Release builds don't have the menu.

## File panels

`@Environment(\.openPanel)` and `@Environment(\.savePanel)` show the system's open and save panels attached to the view's window, and return the chosen paths:

```swift
let paths = await openPanel(types: ["json"], allowsMultiple: false)
```

They return paths, for apps that run on the user's own machine; `openFiles` and `saveFile` open and save the files themselves, a chunk at a time, and are meant to work wherever the app runs (`docs/files.md`).
A view in a menu bar item's popover has no window to attach to, so its panels are standalone: the app comes forward first, since an accessory app isn't frontmost, and the panel is shown over nothing.
While a panel is up the popover's behavior is `.applicationDefined`, so the click into the panel doesn't close it as a `.transient` popover would.
When the last panel closes the popover is `.transient` again and stays open, and it is shown again if the system closed it anyway.
The browser and a server's sessions don't support the panels, whose paths would be on another machine than the user's: they report a warning and return nothing.

## Opening a URL

`@Environment(\.openURL)` opens a URL in the user's default app for it, and says whether it was handed over:

```swift
@Environment(\.openURL) private var openURL
...
Button("Help") { Task { await openURL(helpAddress) } }
```

It is `async` and returns a `Bool`, which `@discardableResult` lets a simple call ignore; `Task { await openURL(url) }` replaces SwiftUI's synchronous call.
One `OpenURLService` in SparNative does it for every host, and the three remote shells' links that open outside the app too:

- `http`, `https` and `mailto` always open; a `file` URL opens only in an app running on the user's machine, and only for a file that exists; any other scheme is refused and answers `false`, so an app can't start an arbitrary handler.
  The remote shells' own `RemotePolicy` still decides which links a page may open outside, and never lets a `file` through.
- macOS uses `NSWorkspace.shared.open`, and answers its result.
- Linux uses `g_app_info_launch_default_for_uri_async`, answering whether it succeeded and writing GIO's error to the standard error output when it didn't.
  GIO falls back to the OpenURI portal in a sandbox, which is not yet verified in a Flatpak.
- Windows uses `ShellExecuteW` and answers true only for a result above 32, writing the code to the standard error output otherwise.
- The bridge a remote shell gives a server's page says `openURL: true` (`RemotePolicy.bridgeScript`), which is how the page knows the app answers; without it the page opens a tab itself.
- In the browser a new tab opens only while the user's click or key press is fresh, and a server's session or a page in a desktop app goes through the page and the desktop bridge (`docs/protocol.md`, "Opening a URL").

### Links

A `Link` is the other way to open an address, for a click that has to be the browser's own.
It renders an anchor with `target="_blank"` and `rel="noopener noreferrer"`, which a browser opens in a new tab without the fresh-activation rule that `window.open` is under, so a server round trip can't lose it.
It opens `http`, `https` and `mailto` addresses only; a link to any other scheme, or a disabled one, has no `href` and does nothing.
A `Link` never calls the action in `\.openURL`: sending the click through Swift would lose the point.
An app that overrides `\.openURL` with `.environment(\.openURL, ...)` changes `Button`'s calls and not a `Link`'s, which SwiftUI's `Link` honours; an app that needs to decide what an address does uses a `Button` that calls `openURL`.

Every desktop host sends a link the user follows to a new window (a click on one with a target, a middle click, a Command click on macOS or a Control click elsewhere, or Enter on a focused link) through the same `OpenURLService` and its policy, so it opens in the default browser or mail app, no window opens, and the app's window stays where it is:

- A page the app serves itself (`PageServer`) refuses every navigation outside `app://spar/`, and hands such a link to `PageServer.openLink` first.
  WebKit's `decidePolicyFor` does it on macOS, from a link's navigation type and its target, mouse button and modifiers; WebKitGTK's `decide-policy` does it on Linux (`spar_decision_is_link_window`); WebView2's `NewWindowRequested` does it on Windows, when its `IsUserInitiated` says a person's click or key started it (`link_window` in `CWebView2.h`).
  A script's `window.open` is still refused and reported, as it was.
- A remote shell opens such a link outside through `RemotePolicy.outsideLink`, even when its address is the server's own or an allowed origin, which a navigation would load in the window.
  A script's window still loads in the window when the policy allows it.

A call still waiting when its page or session ends answers `false` (`PageURLs.finish`, called from `Runtime.pageEnded`), so nothing waits forever for an answer that can't come.

Tests replace the service's `launch` so nothing opens: `OpenURLServiceTests` checks the scheme policy, `DesktopWindowTests` a view's call on macOS, each remote shell's tests the links a page opens and a session's requests through the bridge, and `Renderer/browser/openurl.spec.ts` the new tab and the activation rule in Chromium and WebKit.
`LinkTests` checks a `Link`'s element, `Renderer/browser/link.spec.ts` that a click, Enter and a middle click open tabs by themselves and the styling reads its tokens, `DesktopWindowTests` and `RemoteWindowGroupTests` that a click on a link reaches the system and leaves the window, and `OpenURLServiceTests` the shared policy.

## Quitting

A desktop app that shows a server's app quits the same way on every host (`docs/server.md`, "Quitting"): every window's page tells its session it's leaving, then the app's `onQuit` handler runs against its deadline, then the app ends, once, whatever asked.
Each host reaches that sequence its own way:

| What asks | macOS | Linux | Windows |
| --- | --- | --- | --- |
| Quit or Exit | `applicationShouldTerminate` starts it and answers `.terminateLater`, replying once it's done | The Quit command starts it | The page's Exit starts it |
| The last window closes | AppKit asks to terminate, so the same | The app holds its `GtkApplication`, so GTK doesn't quit first, and starts it when its last window is destroyed | It starts when the last window is destroyed |
| SIGTERM, SIGINT | A Dispatch signal source, with the signals ignored otherwise, asks AppKit to terminate | GLib's signal source starts it on the main loop | Not used by GUI apps |
| The user's session ends | AppKit's terminate path, which logging out waits for | The session manager sends SIGTERM | `WM_QUERYENDSESSION` answers that the session may end; `WM_ENDSESSION` runs the quit inside the window procedure, pumping messages and the main queue, for at most 2 seconds |

A second SIGTERM or SIGINT while the quit runs ends the app at once.
Nothing runs when the app crashes or is killed.

On macOS this is the ordinary app's path: `RemoteApp.run` is an app with a `RemoteWindowGroup`, and an app with remote windows beside its own quits the same way, its remote pages leaving before any handler runs.
`applicationShouldTerminateAfterLastWindowClosed` counts the app's own windows other than settings and the remote ones together.

Windows ends a process as soon as every app has returned from `WM_ENDSESSION`, so the quit can't be started and left to finish later.
Microsoft documents 5 seconds for each of `WM_QUERYENDSESSION` and `WM_ENDSESSION`, after which Windows shows the user the apps holding the session open, and ends an app without a visible window ("Shutdown Changes for Windows Vista" and the two messages' pages, checked on 2026-12-02); the 2-second cap stays well inside that.

### Quit handlers: `onQuit`

`.onQuit(timeout:perform:)` on any scene gives an ordinary app code to run when it quits:

```swift
WindowGroup("Library") { LibraryView() }
    .onQuit { await server.stop() }
```

- The handlers of every scene go to the app's `QuitCoordinator`, the same one the Quit command, the last window closing and `@Environment(\.quit)` use, so they run on every path in the table above, after the pages have left.
- They run together on the main actor, each against its own `timeout` (3 seconds by default); one still running then is cancelled and abandoned.
- A handler cannot cancel the quit.
- A handler that blocks the main actor can't be preempted, so the coordinator's watchdog ends the process a second after the longest timeout and says so on standard error; blocking work belongs off the main actor.
- On Windows, a session ending gives the handlers at most 2 seconds, as above.
- The browser, WebAssembly and a server's sessions ignore `onQuit`.
- On macOS, an ordinary app also quits on SIGTERM and SIGINT through the coordinator, like a remote app: a signal source takes them, and a second one while the quit runs ends the app at once.

## Saved settings

`@AppStorage` values (`docs/storage.md`) are kept per host:

- macOS: `UserDefaults.standard`, with names prefixed `spar.`, in the bundle's domain when the app is bundled and the process name's otherwise.
- Linux: `settings.json` in the app's directory under `$XDG_CONFIG_HOME` (by default `~/.config`).
  In a Flatpak, `XDG_CONFIG_HOME` is inside the app's own sandbox, so the file is the Flatpak's own.
- Windows: `settings.json` in the app's directory under `%APPDATA%`.
  Settings roam with the user, where the window placements below stay in `%LOCALAPPDATA%`, since a window's geometry belongs to one machine.

The files are written atomically.
A missing or unreadable file starts empty.

## Development variables

These environment variables help scripts and debugging on every desktop host; an app never needs them.

- `SPAR_START_LINK` starts the app on a deep link, as a page opened at that link does in the browser.
  It takes the fragment as the browser's address bar shows it, such as `#/[{"station":{"_0":3}}]`, or the same path without `#/`.
  The screenshot scripts start Workspace on a station this way.
- `SPAR_REPORT_READY` writes `[Spar] ready` to standard error once the page shows its first frames, so a script that launched the app knows it's showing.
- `SPAR_TRACE` writes each request and message kind the page server handles to standard error, to see where a page that doesn't show stopped.

## Window chrome

Windows have a unified, transparent title bar with the page running underneath it.
The host sets the CSS variable `--spar-safe-area-top` to the title bar's height, and the page pads its content by it, so nothing starts under the title bar.

A window's content is an `NSVisualEffectView` with the sidebar material, behind a web view that draws no background of its own.
The page is opaque, so the vibrancy shows only where the page is clear: in a split view the page, the app and the sidebar are clear, and the sidebar runs up behind the window's buttons, while the detail keeps the background color.
Each column then clears the title bar itself, instead of the page.

WebKit has no public API for a clear web view.
The host sets `drawsBackground` through key-value coding, which WebKit answers today as `_setDrawsBackground:`, after checking the web view responds to it; if a future WebKit doesn't, the host reports a warning and the sidebar stays opaque, rather than crashing.

## On Linux

On Linux, a Spar app runs on GTK 4 with WebKitGTK: `App.main()` runs `GtkApplicationHost`, and `swift run Counter` opens the same page in a GTK window.
Scenes, windows, menus, panels and the Edit menu behave as on macOS, with Linux's conventions:

- The menu bar has no app menu: Quit is in File, About in Help, and there's no Window menu.
- Shortcuts use Ctrl where macOS uses ⌘: `.command` is Ctrl, and `.command` with `.control` is Ctrl-Shift.
  Back and Forward are Alt-Left and Alt-Right.
  The renderer's `hello` names its platform, so the page matches the keys the same way.
- The menus are the application's menu bar, and each command is an action on the application, with its shortcut as the action's accelerator.
- GTK 4 can't place a window, so a group's first window saves its size and whether it's maximized, not its position.
  The sizes are in `windows.json`, in the app's directory under `$XDG_STATE_HOME` (by default `~/.local/state`).
- The open and save panels are `GtkFileDialog`: the desktop's file chooser portal where there is one, and GTK's own chooser otherwise.
- Launching the app again while it runs brings its window forward; for a `RemoteWindowGroup` that is the single instance too, so the second launch runs no `server` closure.
- With a `RemoteWindowGroup`, the application's menu bar is the session's merged with the app's while a remote window is active, and the app's own while one of its windows is, with Preferences in File above Quit.
  The first remote window opens at the group's `.defaultSize`, or the size the user left it at, saved in the window placements as `Spar remote`.
- Windows have the system's title bar above the page, so the page has no safe area to pad and no vibrancy.

Swift's main actor runs on GTK's main loop: a GLib source drains Dispatch's main queue whenever work is queued on it.
The source reads the queue's eventfd before draining it, as CFRunLoop does; left unread, the eventfd stays readable and the source spins, starving the rest of the loop.

## On Windows

On Windows, a Spar app runs in Win32 windows with WebView2, the Edge web view built into Windows: `App.main()` runs `Win32ApplicationHost`, and `swift run Counter` opens the same page in a Win32 window.
Scenes, windows, menus, panels and the Edit menu behave as on macOS and Linux, with Windows' conventions:

- The menu bar has no app menu: File ends with Exit, with no shortcut of its own, since Alt+F4 is the system's, and About is in Help; there's no Window menu.
- The menu bar is drawn in the page, as in the browser, so it follows the system's dark mode as the title bar does: Windows has no supported dark mode for its classic menu bar.
  It's the same layout and the same renderer menus as the browser's bar, with Windows' standard menus, and every command's shortcut works in the page.
  Shortcuts use Ctrl, as on Linux, and show after each item's title as Windows menus show them, such as "Ctrl+Shift+D".
- Alt or F10 moves into the bar, and again back to where the focus was; Alt and a menu's letter, the first of its title no menu before it took, opens that menu.
- The page keeps its own editing keys, such as Ctrl+C; WebView2 has no editing API, so the Edit menu's items reach the page as DevTools key events that carry their editing command, after the renderer has put the focus back where the user was.
- Windows can place windows, so a group's first window saves its position too, in `windows.json` in the app's directory under `%LOCALAPPDATA%`, beside WebView2's profile.
- The open and save panels are the system's file dialogs.

The page is served from `app://`, registered with WebView2 as a secure scheme whose host is `spar`, so the page's origin is `app://spar` and it has the same APIs as on the other hosts.
WebView2 is a COM API; `CWebView2` is a small C shim over it and Win32, whose header is plain C, so Swift never imports the SDK's header.
The shim implements the COM objects WebView2 calls back: one handler object for every event and completion, the environment options, and the scheme's registration.
`WebView2Loader.dll` is loaded at run time, from beside the app's executable, where a packaged app keeps it, or from the SDK `scripts/fetch-webview2.ps1` fetches, for development; nothing is linked from the SDK, so Spar stays usable as a package dependency.

The runtime runs on the main thread, whose stack Windows reserves at 1 MB unless the executable says otherwise, and a debug build of a deep screen overflows that.
`CWebView2` carries a `/STACK:8388608` linker directive (`#pragma comment(linker)`) in its object, so every executable that links it reserves 8 MB, as the main threads on macOS and Linux have, and an app sets no linker flag.
`scripts/check-stack.ps1` reads the reserve from the packaged executables' headers, and the Windows package job runs it.

Swift's main actor runs on the Win32 message loop, which waits on Dispatch's main-queue event and the window messages together, and drains the queue when the event is signalled.
WebView2 needs a thread in COM's single-threaded apartment that pumps its messages, which an app's main thread is.

## Pieces

Each native host is a thin layer over a core every platform shares:

- **`PageServer`** (`SparNative`) is what every native host does, whatever its toolkit: it answers the page's `app://` requests, holds the frames' fetch, owns the renderer connection, and relays extension instances.
  It talks to the web view through two small protocols: `SchemeRequest`, a request to answer, and `PageView`, which takes the scripts run on every load.
  SparNative also holds the page's assets (`Web/`), the extension helpers' channel, and `DesktopExtensions`, which asks an `ExtensionTrust` whether a bundle may run.
- **`WebKitPage`** (`SparWebKit`) is the `WKWebView` that shows the page where WebKit is the system's web view, on macOS and later iOS: the scheme handler, the message channel and the navigation guard.
- **`DesktopHost`** (`SparHostAppKit`) is the macOS host's page, with the AppKit around it: `DesktopApplication`'s windows and menu bar, panels, and `CodeSigningTrust`, which checks extensions' signatures.
  `App.main()` runs `DesktopApplication` on macOS.
- **`GtkPage`** and **`GtkDesktopApplication`** (`SparHostGTK`) are the Linux host: a WebKitGTK web view, and the GTK windows, menu bar and file dialogs around it.
  `App.main()` runs `GtkApplicationHost` on Linux.
- **`Win32Page`** and **`Win32DesktopApplication`** (`SparHostWin32`) are the Windows host: a WebView2 web view through the `CWebView2` shim, and the Win32 windows and file dialogs around it, with each window's menu bar drawn in its page.
  `App.main()` runs `Win32ApplicationHost` on Windows.
- **`RendererConnection`** (`SparRuntime`) is the transport-neutral half: it waits for `hello`, checks the protocol version, mounts the app, dispatches events, and reports renderer errors.
  The Wasm bridge uses the same connection, so the handshake can't differ between backends.
- **`startDesktop`** (`Renderer/src/desktop.ts`) is the page side, bundled as `spar-desktop.js`.

## The app:// scheme

The web view loads only `app://spar/`, which the host serves itself; nothing comes from `file://` or the network.

- `index.html` and `page.css` are written by hand.
  `spar-desktop.js`, `spar.css` and the font are written into `Sources/SparNative/Web/` by `npm run build` and committed; a renderer test fails, and CI fails, if they differ from a fresh build.
- Only plain file names in that folder are served, so a request can't reach anything else; the app's images are the one other folder (below); plugin renderers are served as `plugins/<name>.js` from its `plugins` folder, and `plugins.json` lists them (see `docs/plugins.md`).
- Every response carries a Content Security Policy that allows nothing but `app:`, and the page repeats it in a meta tag: no inline scripts or styles, no `eval`, no network.
  The renderer sets styles through the CSSOM, which the policy allows.
- The navigation delegate cancels any navigation that isn't `app://spar/`, including links that would open a new window.
- Web Inspector is enabled in debug builds only.
- The web view's own context menu (Reload, Back, Save As) never shows in a Spar window, with two exceptions.
  The page decides: a `contextmenu` outside editable text is prevented, except in a debug build, which marks the page with `data-spar-debug` (a page script, like the locale) and keeps Inspect Element.
  Editable text keeps the native editing menu (Cut, Copy, Paste, spelling).
  On macOS and Linux `preventDefault` stops WKWebView's and WebKitGTK's menus, so the hosts change nothing.
  On Windows WebView2's `AreDefaultContextMenusEnabled` stays enabled in release builds too, so that a text field gets Edge's editing menu and nothing else does; a release window used to show no menu even in a text field.

## Images from the app

An app's `Assets` folder (`docs/rendering.md`, "App assets") is served at `app://spar/assets/<name>` by `PageServer` on all three native hosts.
`AppAssets.discover` finds it: `SPAR_ASSETS` first, then `Assets` in the app's resources folder and beside the executable, where packaging puts it, then (in a debug build) `Assets` beside the source file the app's `assetsSource` names, and last the old `<package>_<executable>.bundle` or `.resources` resource bundle, which is a fallback for one release and is then removed.
`AppAssetsTests` covers each place and their order in a temporary folder.
A request is answered only for a plain file name with an image extension (`png`, `jpg`, `jpeg`, `gif`, `webp`, `avif`, `svg`; `contentType(of:)` knows them), and only when the file, with symbolic links followed, is a regular file inside the folder: `..`, an encoded `/`, a subfolder, a link out of the folder and a link to a missing file are all 404, and each is reported to the host's log as an error.
The page's policy is unchanged: `img-src app: data:` already allowed the app's own scheme, and remote images stay blocked.
An image response carries a policy of its own, `default-src 'none'; style-src 'unsafe-inline'; sandbox`, so one opened as a document, an SVG for instance, runs nothing; as an `img` an SVG never does.
`DesktopHost`, `PageServer` and the other hosts take an `appAssets` folder for tests; by default it is discovered.
The Windows and Linux hosts share `PageServer`, so they serve the same path; their tests, and the packaging checks, run in CI only.

## PDF viewers

A `PDFViewer` (`docs/pdf.md`) works in the desktop hosts' web views as it does in a browser: Swift reads the file, sends the bytes to the page in chunks over the same connection as the frames, and the page shows a `blob:` URL of them in a frame.
The page's policy gains one directive for it, `frame-src blob:`, in the meta tag of `index.html` and in `PageServer.contentSecurityPolicy`, which every response from `app://` carries; every other directive is as it was, and a frame can show only a blob the page made from the bytes Swift sent.
On macOS the frame shows WebKit's PDF view inside the existing web view, not a native PDFKit view.
Whether WebKitGTK and WebView2 draw a PDF in a frame is untested here: the hosts' tests check the policy and the frame's address, not the drawing.

## Transport

- **Messages to Swift** are the JSON messages in `docs/protocol.md`, sent with `webkit.messageHandlers.spar.postMessage`.
- **Frames to the page** travel as binary over a fetch the renderer keeps open: it fetches `app://spar/frames`, the host holds the request until frames are ready, and answers with every ready frame back to back.
  The renderer splits them by the payload length in each header, applies them in order, and fetches again.
  There's never more than one fetch open; a second one ends the first with an empty answer, and an empty answer ends the stream.
- **Extension instances' sessions** share the page with the app's.
  Each instance's renderer posts its messages as `{ session, message }`, where `session` is the instance's id and `message` the JSON text, while the app's session posts its messages as they are.
  Each holds its own fetch, `app://spar/frames/<session>`, with the same rules.
  A session id is letters, digits, `-` and `_`; any other id is a 404.
  The host relays them to and from the extension's helper; of an instance's messages it reads only the first, its `hello`, to learn which extension it belongs to, and it never reads frames.
  Ending a session answers its open fetch, and every later one, with no frames, which ends the page's loop for it; when its extension failed, they're answered with status 500 and the reason instead.
- **Extensions.** The page asks for one at `app://spar/extensions/<id>.json`; the host checks and launches its helper, as `docs/extensions.md` ("On the desktop") describes, and answers with what it is, or with status 403 or 404 and why it can't run.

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

`AppAssetsTests` checks that the page's policy is exactly the one `PDFViewer` needs (`frame-src blob:` added to the earlier directives).
`Tests/SparHostAppKitTests` drives real, offscreen web views and windows under `swift test` on macOS:

- menus: commands appear among the standard menus, follow their model, run their actions, and follow the key window's focused values, including a value going away with its view;
- windows: groups open windows, a value finds its window, views open and close windows through their environment, a group's window reopens where it was, the title bar is unified with the page starting below it, and a split view's sidebar is clear over the window's vibrancy while its detail stays opaque;
- menu bar items: the item exists with a template image and its `@2x` version, a click opens the popover with the page and the popover follows the content's size, `isInserted` removes and restores the item, and the lifetime rule and `quit` hold as above;
- a `SizeReader` gets the window's size, and the Debug menu's Show Layout turns on the overlay and checks itself;
- a sheet opens as a modal dialog below the title bar, takes the focus, closes on Escape and gives the focus back;
- the Edit menu's copy, cut, paste and undo in a text field, with the binding following (the test saves and restores the clipboard);

- an app's `Image("name")` draws from a temporary `Assets` folder: its pictures decode at the size in their headers, a link out of the folder, a missing file and an encoded `..` are 404 and reported, and the served type is the image's;
- an app mounts and answers clicks;
- fast typing over real IPC, with the host delaying each answer by a few milliseconds, never loses a keystroke: the page checks before every keystroke that the field still holds everything typed, and the final value and cursor are checked too;
- navigation and new windows outside the app are blocked;
- the page runs under the policy: `eval`, network requests and path escapes fail.

- a slider dragged over real IPC, with the host delaying each answer, is never pulled from where the user held it, and `onEditingChanged` hears one begin and one end.

- a remote app's quit: `applicationShouldTerminate` answers `.terminateLater`, the handler runs once, then the reply; SIGTERM, sent to the test process with the app's signal sources installed, quits the same way.

- a `RemoteWindowGroup` against the fixture server (`RemoteWindowGroupTests`), which also carries every check `RemoteApp` had on macOS: beside a local group and `Settings` in one app; a group after a local one opens nothing at launch; the merged bar has the session's menus and the app's `CommandMenu`, `CommandGroup(after: .appInfo)` and "Settings…" in the rule's places, and runs both kinds of command; Settings opens one window from a remote window's menu and from Command-comma; a remote and a local window each own the bar when key; closing the last remote window with only Settings open closes it and lets the app quit, while a local window keeps it; a second group warns and is ignored; the can't-start page's Open Settings… appears only with a `Settings` scene and opens it; a remote page's `fetch` of `app://spar/…` is refused and its configuration has no `app` handler; `.defaultSize` sizes the first window.
  `MergedMenusTests` in SparMenus checks the conversion and the splice for macOS and Linux with no toolkit.

- a `RemoteWindowGroup` on Linux (`GtkRemoteWindowGroupSceneTests`, in-process, with the unreachable and can't-start pages standing for a server, and `GtkRemoteTests` against the fixture server, which carries every check `RemoteApp` had on Linux): beside a local group and `Settings` in one app; a group after a local one opens nothing at launch; the merged bar has the session's menus and the app's `CommandMenu`, `CommandGroup(after: .appInfo)` and Preferences in the rule's places, and runs the app's commands; Preferences opens one window; a remote and a local window each own the bar when active; closing the last remote window with only Settings open quits, while a local window keeps the app alive; a second group warns and is ignored; the can't-start page's Open Settings… appears only with a `Settings` scene and opens it; `.defaultSize` sizes the first window, which saves its size; a remote page's `fetch` of `app://spar/…` is refused, never reaches the host's handler (`GtkPage.schemeRequests`), and the remote web views aren't on the default context.

- a `Settings` scene: `openSettings()` and the menu item open one window and never two, it opens at 520 by 420 points or its scene's size and saves its frame as `Spar settings`, the menu has "Settings…" with Command-comma after About and none without the scene, the settings window doesn't keep the app alive (the last other window closing closes it, and a menu bar item still keeps both), and `onQuit` handlers run together on Quit and SIGTERM with a stuck one cancelled at its timeout (`SettingsSceneTests`).

`QuitCoordinatorTests` in SparNative checks the sequence every host shares, with no toolkit: pages first, handlers together and once, a handler past its deadline cancelled while the quit goes on, the watchdog firing while a handler blocks the main actor, and a second signal ending the process.

Removing the renderer's `seq` rule fails the typing test every time, and removing the rule that drops `setInputValue` while a slider report is held fails the slider test, so this is where the rules are guarded against real latency.

`Tests/SparHostGTKTests` is an executable, `SparGtkTests`, that runs swift-testing through its ABI entry point while its real main thread runs GTK's loop and the main queue, as an app does, so every main-actor test runs on the thread GTK and WebKitGTK were initialized on (`swift run SparGtkTests --filter <name>`; a test that finds GTK on another thread records an issue naming it). It drives WebKitGTK in GTK windows under a virtual display in CI, each suite in a step of its own with a time limit, and a GLib critical fails the test:

- a page renders and answers clicks, navigates nowhere else, and takes typing, toggles, lists, sheets and a plugin's fields;
- the Counter app, started as its own process, becomes ready on GTK's main loop and quits on SIGTERM;
- a remote app, started as its own process, runs its quit handler and exits 0 on SIGTERM, on its last window closing and on Quit, and a second launch while it runs starts no second server;
- the menus follow Linux's conventions, enabled states and checkmarks follow the model, actions run the commands, and shortcuts become accelerators;
- groups open windows, a value finds its window, views open and close windows through their environment, a window opens at its group's default size, a group's first window reopens at its size, and the title and the Go menu follow the stack;
- the open and save dialogs answer the view that asked, driven through GTK's chooser: choosing a file, cancelling, and saving under a new name;
- the Edit menu's Select All, Cut, Paste, Undo and Redo act on a text field, with the binding following;
- a `Settings` scene: one window however it is opened, "Preferences" in File above Quit with Ctrl-comma, no item without the scene, the window not keeping the app alive, and `onQuit` handlers running together before the quit ends, a stuck one cancelled (`GtkSettingsSceneTests`).

`scripts/linux-screenshots.sh` captures the examples' windows in light and dark, and CI uploads them for review.

On Windows, WebView2 can't run under the test runner: its main actor runs on Dispatch worker threads that COM has put in its multithreaded apartment, and moves between them.
So `Tests/SparHostWin32Tests` runs each end-to-end check in a process of its own: `SparWin32Scenarios` runs one named scenario on its main thread through the host's message loop, as an app does, and the test expects it to exit 0, showing what it printed when it doesn't.
Each runs in a CI step of its own with a time limit:

- a page renders and answers clicks, navigates nowhere else (`window.open` included), and takes typing, toggles, lists, sheets and a plugin's fields;
- the Counter app, started as its own process, becomes ready on the message loop;
- a remote app, which is an app with a `RemoteWindowGroup`, runs its quit handler when its last window closes, and when the scenario sends its window `WM_QUERYENDSESSION` and posts it `WM_ENDSESSION`, which the message loop delivers as Windows does, before the window procedure returns and within the 2-second cap, which a slower handler meets;
- a `RemoteWindowGroup` beside local windows and `Settings` (`Win32RemoteWindowGroupTests`, scenarios with the unreachable and can't-start pages standing for a server): the remote window opens at launch only when its group comes first; closing the last remote window with only Settings open quits, a local window keeps the app alive when the remote ones close, and a remote window keeps it alive when the local ones close; the quit tells the remote pages they're leaving before a handler runs; a second group warns and is ignored; the can't-start page's Open Settings… appears only with a `Settings` scene and opens it while the window stays; `.defaultSize` sizes the first window, which saves its size as `Spar remote`; and a remote page's `fetch` of `app://spar/…` is refused and never reaches the host's handler (`Win32Page.schemeRequests`), with the remote web views in the remote WebView2 environment and its folder;
- groups open windows, a value finds its window, views open and close windows through their environment, a group's first window reopens where it was, and the title and the Go menu follow the stack;
- a `Settings` scene opens one window from the menu's "Settings" and from a view's `openSettings`, opens at its size, has no item without the scene, doesn't keep the app alive, and the app's `onQuit` handlers run together on the last window closing and on `WM_ENDSESSION`;
- the page's menu bar follows Windows' conventions and the model, with Alt and F10, choosing an item runs its command, and a command's shortcut works, while the page keeps Ctrl+C;
- the Edit menu's Select All, Cut, Paste, Undo and Redo, chosen from the page's bar, act on the text field the user was in, with the binding following;
- a menu bar item adds its icon (from the PNG, or the default one without it) and adds it again on `TaskbarCreated`; the icon from a 2 to 1 PNG is centered with transparent bands, white on a dark taskbar and black on a light one with the alpha kept, and a theme change makes it again and modifies the shell's icon; selecting it shows the popup with the page, whose client size follows the content's width and height; `isInserted` removes the icon and adds it back; an app with only an item stays alive, an app whose last item leaves with no window quits, and an app without an item quits when its last window closes; and `@Environment(\.quit)` runs the app's quit path from the popup and from a window;
- the open and save dialogs answer the view that asked: a helper thread operates the real dialogs through UI Automation, as assistive technology does, typing a path and pressing Open or Save, or pressing Cancel.

`scripts/windows-screenshots.ps1` captures the examples' windows in light and dark, and CI uploads them for review.
