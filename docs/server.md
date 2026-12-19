# Server mode

A Spar app's Swift can run on a server instead of in the browser or on the desktop.
The browser loads the same renderer, and the server streams it the same patch frames over a WebSocket; the page's events go back the same way.
The app's code doesn't change: server mode is a way of deploying it, chosen by the executable that runs it.

```sh
swift run WorkspaceServer --port 8080
# then open http://127.0.0.1:8080/
```

## An app on a server

A server is its own executable target, which runs the app with `SparServer.run`:

```swift
// Examples/WorkspaceServer/main.swift
import SparServer
import WorkspaceCore

SparServer.run(WorkspaceApp.self, configuration: .init(port: 8080))
```

The app's `App` type lives in a library target, here `WorkspaceCore`, so the browser and desktop executable (`Workspace`, whose `main.swift` calls `WorkspaceApp.main()`) and the server share it.
That library imports `SparApp`, not `SparUI`: SparApp has the `App` protocol and everything an app's views and scenes need, with no host, and SparUI is SparApp with the browser and desktop hosts and `App.main()`.
A server links SparApp only, so it needs no desktop toolkit; on Linux, it runs without GTK or WebKitGTK installed.
An app that's a single executable, with `@main` on its `App`, keeps importing SparUI.
Code only the server should have, such as database access or credentials, goes in modules that only the server target depends on: the Wasm build can't use them, because they aren't in it.

A session shows the app as the browser does: the first `WindowGroup` without a value type, with the app's commands in a menu bar the page shows if the app asks (`.browserMenuBar(.visible)`), and their shortcuts either way.
Deep links work through the URL's fragment, as in the browser.

`SparServer.Configuration` has the address and the port to listen on.
The address defaults to `127.0.0.1`, which takes connections from the same machine only, as a reverse proxy in front of the server does.

## Processes

The process `SparServer.run` starts is the supervisor.
It serves the page, the renderer and the plugin renderers, read once at startup from the same assets the desktop hosts use, and accepts a WebSocket at `/session` from each client.

For each client, the supervisor starts the same executable again as that client's session process, told by `SPAR_SERVER_SESSION` in its environment to run one session.
The session process runs the app's runtime as a desktop app does, and talks to the supervisor over its standard input and output with the extension helpers' record framing (`docs/extensions.md`): each page message goes in as a message record, and each frame comes out as a frame record, both naming the window.
The supervisor relays them without reading them.
What the app prints goes to standard error with the session's reports, so it can't corrupt the records.

A process per client keeps clients apart: each has its own memory and its own models, so a cache an app keeps in a global can't show one user's data to another, and a crash ends one session, not all of them.
The cost is a process per open session.

## Dropped connections

When a client's connection drops, its session keeps running and waits for the page to come back, for `reconnectWindow` (60 seconds by default).
The page reconnects on its own, trying again after a quarter of a second, then less often, up to every 4 seconds.
It sends what the user did while it was disconnected, and the server replays the frames the page missed, so the page carries on exactly where it was.
After a second without a connection, the page says "Reconnecting…" at the top, in a small status drawn with the theme's tokens, until it's back.

A page that comes back after its session ended, or after more than the session kept for it, starts a new session by reloading; deep links in its URL take it back to the screen it was on, but not to unsaved state such as text being typed.
A page that closes on purpose, as closing its tab does, ends its session at once.
`docs/protocol.md` ("Transports") has the details.

A session process hosts a window per renderer connection, so a client with several windows shares its models among them, as a desktop app's windows do; a browser tab has one.

## The page

The server's page is `server.html` from SparNative's `Web` assets, which loads `spar-server.js`, the renderer's server entry (`Renderer/src/server.ts`).
It opens `ws://` or `wss://` to `/session` on the server that served it, whichever matches the page, and the renderer says `hello` once the socket is open.
Each binary message from the server is one patch frame, and each message the renderer sends is one text message.
The patch protocol is the same as in the other backends (`docs/protocol.md`).

The page and its assets are served with a content security policy that allows scripts, styles, fonts, images and connections only from the server itself and its WebSocket, and frames only of the server itself and of the `blob:` URLs the page makes (`frame-src 'self' blob:`).
The desktop hosts' page and script aren't served.

### Images

The app's `Assets` folder (`docs/rendering.md`, "App assets"), kept in the server's executable target's source folder and excluded from its resources, is served at `/assets/<name>`.
The supervisor reads each served image at startup into the same table as the page's files, by `/assets/<name>`, so a request is answered from that table or not at all: a path with `..`, an encoded `/` or `\`, a subfolder, a trailing slash or a name that is not in the table is 404.
Only plain file names with an image extension whose file, with links followed, stays inside the folder go into the table.
Each session process reads the images' sizes from the same folder, so `Image("name")` sends `width` and `height` as it does on the desktop.
The page's content security policy is unchanged by images (`img-src 'self' data:`, so remote images stay blocked); an image is served with a sandboxing policy of its own.
A server's images are fixed for the life of the process; add or change one and restart.

### PDF viewers

A `PDFViewer` (`docs/pdf.md`) reads its file on the server's machine, in the session, and sends the bytes to the page in chunks; the page never asks the server for the file, and a path the app names is never one the page can read.
The page shows the document in a frame from a `blob:` URL it makes of the bytes, which the page's policy allows with `frame-src 'self' blob:`; every other directive is as it was.
The document travels in the frame of the render that mounts or changes the viewer, so the server keeps that frame in the window's replay log until newer frames push it past the log's 8 MiB, as it does an image's bytes.
A page that already has the document resumes as usual, however large it is.
Only a page that misses a document over 8 MiB, because the connection dropped before it arrived, and then misses later frames too, finds the log no longer holds what it missed, and starts a new session.

## Routes

`routes` in `SparServer.Configuration` gives the app ordinary HTTP endpoints, and a folder of static files, beside the session's WebSocket.
They are for what can't be a session, such as a sign-in that ends in a cookie.
A route is answered by the supervisor, in a Swift task, and never reaches a session process; none of it changes the patch protocol or the WebSocket.

```swift
SparServer.run(
    LibraryApp.self,
    configuration: .init(
        port: 8080,
        authenticate: { request in
            guard let id = request.cookies["__Host-session"] else { return nil }
            return await accounts.user(forSession: id)
        },
        routes: [
            .folder(signInFolder, at: "/sign-in", index: "index.html"),
            .post("/auth/options") { request in
                try .json(await passkeys.options(for: request.body, address: request.remoteAddress))
            },
            .post("/auth/verify") { request in
                let session = try await passkeys.verify(request.body, origin: request.header("Origin"))
                return try .json(
                    ["ok": true],
                    cookies: [ServerCookie(name: "__Host-session", value: session, maxAge: .seconds(8 * 3600))])
            },
        ]))
```

### Routes and who the server admits

Routes don't run `authenticate`: a sign-in route must be reachable by a client nobody has signed in yet.
A route that serves signed-in users checks the request itself.
`RouteRequest.serverRequest` is the `ServerRequest` the hook takes, with the same headers and resolved addresses, so one function can serve both.
A route doesn't get a `ServerUser`; `SparServer.endSessions(of:)` can be called from a handler, so a sign-out route can end a user's sessions.
With `desktopSecret`, routes and the static folder require the `spar-desktop` cookie by default (see "The desktop secret").
The page and its assets stay open, as before.

The sign-in pattern: an `index.html` and its script in the static folder, a `POST` for a challenge, a `POST` that verifies the answer and sets `__Host-session`, and the hook reading the same cookie.
The page and the WebSocket have the same origin, so the cookie goes with the upgrade.
What the sign-in verifies, such as a WebAuthn answer, is the app's code; Spar gives it the endpoints, the cookie and the hook.

### A route

A `ServerRoute` is a set of methods, a path, a match, and an `async throws` handler from `RouteRequest` to `RouteResponse`.
Handlers are `@Sendable` and run off the main actor.
`.get(_:)` and `.post(_:)` make the common ones; `ServerRoute(methods:path:...)` makes the rest.
The methods are `get`, `head`, `post`, `put`, `patch`, `delete` and `options`; any other method is a 405.

A path begins with `/`, has no trailing `/`, and each segment is made of ASCII letters, digits, `.`, `_`, `-` and `~`, and isn't `.` or `..`.
`/` itself, and a prefix of `/`, are refused.
An exact route matches only its own path; a prefix route matches its path and anything under it at a segment boundary, so `/files` matches `/files/a/b` and not `/filesystem`.
The handler gets the rest of a prefix route's path as `pathComponents`, each segment percent-decoded.

Matching works on the path as the client wrote it.
A request whose path has `%2f`, `%5c` or `%00` in any case, a backslash, a NUL, a character that isn't printable ASCII, an empty segment (`//`), a segment that is `.` or `..` even when percent-encoded, a malformed escape, or a trailing slash matches no route and is a 404, as under `/assets/`.
There is no redirect for a trailing slash.
A `#` in the target, and a target that isn't a path, also match nothing.

At startup, the server stops (exit 1, `[Spar] error: ...`) when:
- a path isn't valid;
- two routes share a method and one's paths include the other's, so there is no ordering to learn: register `/api` as a prefix once and answer inside the handler;
- a route covers a path the server answers itself: `/session` and under it, `/assets` and under it, `/plugins` and under it, `/plugins.json`, and each file of the renderer's table (`/spar-server.js`, `/spar.css` and the rest), found by asking the table, so a renderer file added later is protected;
- a body limit is over 16 MiB, a timeout isn't positive, a folder isn't a folder, or `Limits.routeRequests` is under 1.

A request for a path a route has, with a method none of its routes lists, is a 405 with `Allow`.
`HEAD` runs a `GET` route's handler with the body dropped and `Content-Length` kept, unless the route lists `head`.
`OPTIONS` is the route's own; the server adds no CORS headers, so a page on another origin can't call a route, and an app that wants it writes the headers in an `options` handler.
A path no route has is the page's: a `GET` is a 404, as before, and another method keeps its 405 with `Allow: GET, HEAD`.

### Requests

A `RouteRequest` has the method, the decoded `path`, `pathComponents`, `queryItems`, `headers` and `header(_:)`, `cookies` (the first of a name wins), the `body`, and `remoteAddress` and `peerAddress` as the server resolves them for sessions (see "The client's address").

The body is buffered, at most the route's `maxBodySize`, 64 KiB by default and 16 MiB at most.
A `Content-Length` over it is a 413 at once, with `Connection: close`, and the body isn't read.
A chunked body is counted as it arrives, and is a 413 and a close at the first byte over.
A body sent with `GET` or `HEAD` is counted and dropped.
There is no streaming API for a request body.

Before the body is read, the server refuses a request with a 403 when:
- the server has a `desktopSecret`, the route requires it, and the `spar-desktop` cookie is missing or wrong;
- the route's `originCheck` is `.unsafeMethods` (the default) and the method is `POST`, `PUT`, `PATCH` or `DELETE`, and the request has an `Origin` that is neither the server's own nor in `allowedOrigins`, including `Origin: null`.

A refusal sent with a body closes the connection, since the body won't be read.
A request with no `Origin` passes: a browser sends one with every cross-origin `POST`, and a client that sends none, such as `curl` or a webhook sender, carries no ambient cookies.
The check is the session socket's: it compares host and port with `Host`, not schemes, and it is a same-origin check, not a CSRF token.
`SameSite=Lax`, the cookie default, is the other half.
Behind a proxy that doesn't pass `Host`, it refuses every browser `POST` until `allowedOrigins` lists the public origin.

### Responses

A `RouteResponse` has a status (200 to 599), headers, a body and cookies.
`.json(_:status:cookies:)`, `.text(_:status:cookies:)` and `.status(_:)` make the common ones.
The server adds these unless the handler set one by that name, in any case:

| Header | Default |
| --- | --- |
| `X-Content-Type-Options` | `nosniff` |
| `Referrer-Policy` | `no-referrer` |
| `Cache-Control` | `no-store` |
| `Content-Security-Policy` | `default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'` |

That policy lets a script read JSON or text and nothing more; a handler that returns HTML sets its own, but a page belongs in the static folder.
A body with no `Content-Type` is `application/octet-stream`.
The server writes `Content-Length`, `Connection` and `Transfer-Encoding`, and ignores a handler's own; `Upgrade`, `Keep-Alive`, `Trailer`, `TE` and `Set-Cookie` as headers are ignored too, since cookies go through `cookies`.
A header name that isn't a token, a value with a CR, LF, NUL or other control character, or a status outside 200 to 599, makes the answer a 500.

A handler that throws, or returns a response that breaks a rule, is a 500 with the body `Internal Server Error` and nothing else.
The server writes one line to standard error, `[Spar] route <registered path> failed (<error type>)`, with the route's registered path and the error's type, never its description.
Nothing from a request (path, query, headers, cookies, body, address) is written.
An app that wants more catches the error in its handler and logs what it knows is safe.

Each route has a `timeout`, 30 seconds by default, counted from the request's head: a body that doesn't arrive, or a handler that doesn't answer, is a 503, and the handler's task is cancelled.
Swift can't stop a handler that doesn't check for cancellation, so the timeout bounds the client's wait, not the handler's work.
`Limits.routeRequests`, 64 by default, caps the requests holding a place at once, from head to answer; another is a 503.
Buffered bodies make the worst case memory this many times the largest `maxBodySize`.
There is no per-client or per-endpoint rate limit: that is the proxy's (nginx's `limit_req`, a rate-limit module for Caddy) or the app's, which has `remoteAddress` to key it by.

### Cookies

A `ServerCookie` checks its attributes when it is made, and throws rather than sending a cookie a browser would discard; a handler has no reason to catch it, and the client then gets a 500.
- The name is a token and the value is made of cookie octets: no controls, space, `"`, `,`, `;` or `\`.
  An app that wants arbitrary bytes encodes them, as base64url.
- A path and a domain have no controls or `;`.
- A `__Host-` name needs `secure`, path `/` and no domain; a `__Secure-` name needs `secure`; `SameSite=None` needs `secure`.
- `maxAge` isn't negative, and name and value together are at most 4096 bytes.

The defaults are `Path=/`, `Secure`, `HttpOnly` and `SameSite=Lax`, and one `Set-Cookie` header is written per cookie, with `Max-Age` and no `Expires`.
`ServerCookie.expired(_:path:)` removes a cookie.
`secure: false` is for a development server on plain HTTP, and a `__Host-` name refuses it.
The macOS host's web view never sends a `__Host-` cookie back to a server on plain HTTP, on `localhost` and `127.0.0.1` alike, so a remote window signed in to a development server on plain HTTP comes back to the sign-in page.
A `Secure` cookie without the prefix is sent back in Spar's tests, but was seen not to be in one app's window, for a reason not yet found.
So a server on plain HTTP uses a name without the prefix, with `secure: false`.

### The static folder

`ServerRoute.folder(_:at:index:policy:)` serves a folder under a prefix, for `GET` and `HEAD` only.
The supervisor lists the folder once at startup into a table of names, and holds each file's resolved path and type, not its bytes.
A request whose path isn't in the table is a 404 without touching the file system.
Adding or removing a file needs a restart, as with `Assets`; a file edited in place is served as it is.

- **Names:** each path component, and so each subfolder, must be plain (letters, digits, `.`, `_`, `-`, no leading dot), as for `/assets/`.
  Anything else in the folder, such as a dotfile or a name with a space, isn't served and isn't an error.
  Subfolders are listed to a depth of 8 and at most 2,000 files; a folder with more stops the server at startup.
- **Links:** the folder and each entry are resolved with links followed, and an entry must resolve inside the folder, so a link out is skipped and one that stays inside is served.
  A link to a folder is followed only when it resolves inside and isn't one of the folders being listed, so a link back up the tree isn't followed round again.
- **Streaming:** a request for a listed file opens its resolved path with `O_NOFOLLOW`, so a link swapped in after startup is a 404, checks with `fstat` that it is a regular file, and sends it with SwiftNIO's `NonBlockingFileIO` in 64 KiB chunks.
  The next chunk is read only after the previous one has been written to the socket, so a file of any size, to a client of any speed, costs about one chunk of memory.
  There is no size limit.
  A file that is gone or no longer a regular file is a 404.
  If a file shrinks while it is sent, the connection closes, since the length the head promised can't be met.
- **Types:** from the extension, from a table in `Routes.swift`: `html`, `js`, `mjs`, `css`, `json`, `map`, `txt`, `svg`, `png`, `jpg`, `jpeg`, `gif`, `webp`, `avif`, `ico`, `woff2`, `woff`, `wasm` and `webmanifest`.
  Anything else is `application/octet-stream`, and `nosniff` is on, so the type is the type.
- **Policy:** `default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'`, which allows scripts, styles, fonts, images and `fetch` from the server only, and no inline script or style, so a page puts its script in a file.
  `policy:` replaces it; an app that writes one chose to weaken it.
- **Caching:** `Cache-Control: no-cache` and a weak `ETag` from the opened file's size, modification time and inode, taken from `fstat` on the descriptor being served so it matches the bytes sent.
  A matching `If-None-Match` is a 304 with no body.
  A `Range` request gets the whole file.
- **Index:** with `index: "index.html"`, the prefix and `prefix/` both serve that file.
  A page served there resolves relative URLs against `/`, so it uses root-absolute URLs.

### Deploying routes

- Set `X-Forwarded-For`, as the examples under "Deploying" do, so `remoteAddress` is the client's, and pass `Host` on, since the origin check needs it.
- Limit body sizes and rate-limit the sign-in paths at the proxy.
- Don't cache route responses.
- Don't rewrite or normalize the path: a proxy that decodes `%2f` before forwarding turns a path the server refuses into one it matches.
  How nginx's `proxy_pass` without a URI part and Caddy's `reverse_proxy` treat encoded separators is from their documentation as remembered and hasn't been checked.
- The proxy terminates TLS, so the browser sees `https` and `Secure` and `__Host-` cookies work; the server sees `http`.

SparServer doesn't build on Windows, and so routes don't either.

## Who the server admits

`authenticate` in `SparServer.Configuration` decides who each client is, from the request that opens its WebSocket: its headers, cookies, path and address.
The request's `remoteAddress` is the client's address as the server resolved it, and `peerAddress` is the connection's own (see "The client's address").
It returns a `ServerUser` (an `id`, and a `name` to show) to admit the client, or `nil` to refuse it.
It runs in the supervisor, for every connection: a new session, and every reconnect, which must be the same user, so a session's token alone gets no one in.
Signing in is the app's, or a single-sign-on proxy's in front of the server; the hook reads the cookie or header that sign-in leaves.
Without a hook, the server admits everyone as `ServerUser.anonymous`, which is for development only.
A server a desktop app starts for itself checks the app's secret first, with `desktopSecret` (see "The desktop secret").
Routes don't run the hook (see "Routes").

```swift
SparServer.run(
    WorkspaceApp.self,
    configuration: .init(
        port: 8080,
        allowedOrigins: ["https://app.example"],
        authenticate: { request in
            guard let cookie = request.cookies["session"] else { return nil }
            return await accounts.user(signedInWith: cookie)
        },
        reauthenticateEvery: .seconds(5 * 60)))
```

Authentication is per connection, not per message: the page can only act on what its session rendered, since a message names a handler the session gave it, and the session ignores any other.
What a user may do is the app's: build each screen from what `serverSession.user` may see, and check the user again in the server-only code that reads data, so a mistake in a view isn't a leak.

`@Environment(\.serverSession)` gives a view its `ServerSession`: its `id` (for logs; it's not a secret), its `user`, its `client` (a browser, or later a desktop app), and its `remoteAddress`.
Models read `ServerSession.current`, since a session process serves one client.
Both are `nil` in the Wasm build and on the desktop, so `ServerSession.current?.remoteAddress` is `nil` there too.

A session ends early when:
- **The user signs out or loses access:** `serverSession.endSessions(of: user.id)` in the app's code, or `SparServer.endSessions(of:)` in the supervisor's, ends every session of that user.
- **The hook no longer admits them:** with `reauthenticateEvery`, the supervisor runs the hook again at that interval, with the request each connection opened with, and ends the sessions it refuses or that have become someone else.

### Ending an inactive session

`idleTime` (see "Limits") ends a session whose page has gone quiet.
An inactivity limit for the user, as some sign-in policies require, is the app's, and it needs to know when the user last did something.
`ServerRequest.lastUserInput` is that time, a `Date?`, during a `reauthenticateEvery` pass.
It is `nil` when a connection opens or reconnects, since the hook is then admitting a connection and not judging activity, and for a session with no input since it opened.
A hook that ends a session after 15 minutes of inactivity:

```swift
authenticate: { request in
    guard let user = await accounts.user(signedInWith: request.cookies["session"]) else { return nil }
    let since = max(request.lastUserInput ?? .distantPast, user.signedInAt)
    if Date.now.timeIntervalSince(since) > 15 * 60 { return nil }
    return user
},
reauthenticateEvery: .seconds(60)
```

With a pass every 60 seconds, a session ends within a minute of the limit.
Compare against the later of `lastUserInput` and the app's own sign-in time, which the hook has in its sessions store, since a session that has had no input yet has `nil`.

These count as the user's input:
- events of the kinds `click`, `dblclick`, `contextmenu`, `pointerdown`, `keydown`, `input`, `beforeinput`, `change`, `submit`, `paste`, `cut`, `wheel`, `spar-dragstart` and `spar-drop`;
- a menu command chosen in a desktop app's native menu bar.

These don't: hovering (`pointerenter`, `pointerleave`, `pointermove`), `focus` and `blur`, `scroll`, `keyup`, size reports, `left`, `hello`, `end`, errors, a read's answer, a desktop window becoming key, a reconnect, and anything the session itself caused.
`scroll` doesn't count because it also fires when the app scrolls programmatically, so a session that scrolls itself on a timer would look active; `wheel` covers a user scrolling with a wheel or trackpad, and keyboard scrolling arrives as `keydown`.
Dragging a scroll bar sends neither.

The supervisor reads each message's `kind` from the first bytes of the text, without parsing it, and the session process reads the same kinds from the messages it is given, with one classifier.
The page is the user's own, so a message that says `"kind":"click"` for a handler the session doesn't have still counts; it shows that the page is in use, which is all the time claims.
A message over the rate limit isn't input.
A reconnect leaves the time as it was.

`ServerSession.lastUserInput` is the same time in the app's code, `nil` until the first input and outside a server, for an app that warns before the limit ("You'll be signed out in 1 minute").
It is observable, like `remoteAddress`, so a view that reads it is updated when the user does something.

A browser names its page's origin when it opens the WebSocket.
The server admits pages from its own origin, and from `allowedOrigins`; anything else is refused, which stops another site's page from opening a session with a user's cookies.
A request that names no origin isn't from a browser, and only the authentication hook can admit it.

A client turned away gets a reason, which the page shows in place of "Reconnecting…", and stops: `You're not signed in.`, `You've been signed out.`, or the limit it met.

## Signing in

An app that serves its own sign-in page gives the server a `SignIn`, and the server sends clients who aren't signed in to it.
A desktop app's window can't use a passkey in its own web view, so it signs in through the system's authentication session or default browser instead (`docs/desktop.md`, "Signing in to a server").

```swift
SparServer.run(
    WorkspaceApp.self,
    configuration: .init(
        authenticate: { request in await accounts.user(signedInWith: request.cookies["session"]) },
        routes: [
            // The system's browser doesn't have the desktop app's cookie.
            ServerRoute(methods: [.get], path: "/sign-in", requiresDesktopSecret: false) { request in
                guard let start = SignInStart(request: request) else { return try await signInPage(request) }
                let code = await accounts.issueCode(for: user(of: request), challenge: start.codeChallenge)
                return RouteResponse(status: 303, headers: [("Location", start.redirect(code: code).absoluteString)])
            }
        ],
        signIn: SignIn(path: "/sign-in") { code in
            guard let challenge = await accounts.redeem(code.code), code.verifies(challenge: challenge)
            else { return nil }
            return [try ServerCookie(name: "__Host-session", value: await accounts.newSession())]
        }))
```

- **The page's own request is checked.**
  With `signIn` set, a request for `/` runs `authenticate`, with `ServerRequest.purpose` set to `.page`, and a client it refuses gets a `303` to `<path>?return=<the path and query it asked for>`.
  Session requests have purpose `.session`, and a suspended window's reconnect has `.resume` (see "Suspending a session"), so a hook that is costly or counts attempts can tell them apart.
  Without `signIn`, the page is served to everyone, as before.
  The sign-in path is a route's path, such as `/sign-in`, or a folder's index with its trailing slash, such as `/sign-in/` for a folder served at `/sign-in` with an index; the server refuses to start with any other.
- **A refused session names the sign-in page.**
  A WebSocket refused as not signed in, at connection, at a `reauthenticateEvery` pass or by `endSessions`, gets the path in its `refused` message (`docs/protocol.md`), and the page goes there with `?return=` its own location, in a browser tab and in a desktop window alike.
- **`return` stays on the server.**
  The page builds it from its own path and query, and `SignInStart.returnPath(from:)` accepts only a path that begins with a single `/`, otherwise `/`.
- **In a browser tab,** the app's page signs the user in, sets its own cookies and goes to the return path; no code is involved.
- **In a desktop window,** the sign-in page is loaded in the window, and the bridge gives it `window.sparDesktop.signIn()`.
  The page calls it when it exists, for a passkey, and offers whatever else it likes, such as a password, in the window.
  A page that doesn't call it signs in inside the window, as a tab would.
- **The completion route.**
  Spar serves `GET /spar/sign-in` itself; a route that overlaps it stops the server at startup, as for the server's other paths, and so does a sign-in path that isn't a valid route path.
  It takes `code` and `code_verifier`, calls `exchange`, and answers `303` to `/` with the cookies it returns, or with Spar's own page, "This sign-in link has expired or was already used", and a link back to the sign-in page.
  Spar remembers the codes it has seen, as digests, for 10 minutes, and refuses a repeat without calling the hook; a code the hook refused is used up too.
  The response has `Cache-Control: no-store` and `Referrer-Policy: no-referrer`, and nothing from the request is logged.
  Like every route, it needs the desktop secret's cookie when the server has a secret, since the request comes from the app's own window.
- **The app's sign-in routes opt out of the desktop secret.**
  They run in the system's browser, which doesn't have the cookie, so they set `requiresDesktopSecret: false`.
  This is the one place a desktop app's server accepts requests from outside the app.
  Everything else about them is the app's: it issues a one-time code, and stores the challenge with it.
- **`SignInStart(request:)`** reads `redirect_uri`, `state`, `code_challenge` and `code_challenge_method` from the sign-in page's request, and is `nil` unless the redirect is `http://127.0.0.1:<port>/spar-callback`, `http://[::1]:<port>/spar-callback` or `spar-<id>:/signin`, the method is `S256`, and no parameter is missing or repeated.
  `redirect(code:)` is the address that takes the user back to the app, with the code and the same `state`.
- **`SignInCode.verifies(challenge:)`** is true when the verifier the window sent hashes (SHA-256, base64url) to the challenge the app stored.
  Compare nothing else about the request; the single-use store is the app's, and Spar's ledger is a second guard.

### Sending the page to a path

`ServerSession.navigate(toPath:)` sends the session's first window, which is a browser tab's only one, to a path on the server's own origin, such as a sign-out page whose route clears a cookie the session can't touch (`openURL` would open a new tab instead).
It is static, so a menu command can call it as a view can.

```swift
Button("Sign Out") { ServerSession.navigate(toPath: "/sign-out") }
```

- The path must begin with a single `/`, with no backslash, scheme, space or `//` in its path; a query is allowed.
  Any other path is refused with a warning on standard error, and nothing happens.
- The page tells its session it's leaving, so the session ends at once, then loads the path in place of itself.
  In a desktop app, the session's other windows close as the session ends, as they do when a session goes.
- It does nothing outside a server session, with a warning in debug builds.
- The message is `{"navigate":"<path>"}` (`docs/protocol.md`); an older page ignores it.

### Suspending a session

`ServerSession.suspend(toPath:)` hides every window of the session behind a page the server serves, such as a lock screen whose unlock is a WebAuthn ceremony, while the session's process, state and unsaved edits stay alive.
It is static, so a view or a command can call it, and the session comes back to exactly where it was.
Navigating the tab away, as `navigate(toPath:)` does, can't do this: the page's token lives only in its memory, so leaving the page ends the session.

```swift
Button("Lock") { ServerSession.suspend(toPath: "/lock") }
```

```mermaid
sequenceDiagram
    participant P as Page (renderer)
    participant F as Lock page (same-origin frame)
    participant S as Supervisor
    participant R as Session process
    R->>S: ServerSession.suspend(toPath: "/lock")
    S->>P: {"suspend":"/lock"} (every window)
    P->>P: remove the app's DOM, forget its nodes
    P->>F: full-viewport frame at /lock
    P->>S: close the WebSocket (token kept in memory)
    F->>F: unlock (WebAuthn, or the system flow on a desktop)
    F->>P: parent.sparSession.resume()
    P->>S: reconnect with the token, resume=1
    S->>S: authenticate (purpose .resume)
    S->>R: the window resumed
    R->>P: the whole tree again, from the current state
    P->>P: remove the frame
```

- **The path** must begin with a single `/`, with no backslash, scheme, space or `//` in its path; a query is allowed.
  Any other path is refused with a warning on standard error, and nothing happens, in the session and again in the supervisor and the page.
  It does nothing outside a server session, with a warning in debug builds, and nothing in a session that is already suspended.
- **The lock page** is the app's, served by a route or the static folder: the app's views can't run a WebAuthn ceremony, so the unlock is a page with its own script.
  The page is shown in a frame of the same origin, so the server's page policy allows `frame-src 'self'` (and `blob:`, for a PDF viewer; see "PDF viewers"), and the lock page must allow being framed by its own origin: a policy with `frame-ancestors 'self'`, which `ServerRoute.folder(_:at:index:policy:)` and a route's own `Content-Security-Policy` header can set, replacing the default `frame-ancestors 'none'`.
  A same-origin frame needs no permissions policy for WebAuthn.
- **What the page does.**
  It removes every node of the app from the document and forgets its node table, so nothing of the app's content stays in the page, adds a frame that fills the window at the path, takes the frame's title as its own, and closes its WebSocket with code 4000, keeping the token, its window and the count of the messages it received in memory.
  The server keeps the session and the window, as for any dropped connection, and no reconnect window runs for a suspended window.
- **What the session does.**
  `ServerSession.isSuspended` is true from the call until the first window comes back, and is observable, so a view or a command can read it.
  The runtime keeps running, with its views, state and models, and what it would send a suspended window is dropped.
  - The supervisor sends no frame and no text message to a suspended window, and accepts nothing from it but the resume reconnect: its events and everything else are dropped, so a page that ignores `suspend` freezes and leaks no new content.
    Each message is counted as received, so the page doesn't send it again after the resume: an event it sent before it heard of the suspension is for a tree it has forgotten.
  - The session isn't idle: `idleTime` and `reconnectWindow` don't end it, and `Limits.suspendTime` (8 hours by default) bounds it instead, from the moment it was suspended; set it beside an app's own lock limit so the two agree.
  - `reauthenticateEvery` keeps running, so `endSessions(of:)` and a user the hook no longer admits still end a suspended session.
  - A window the session opens while suspended starts suspended, and is told so as its first message.
- **Resuming.**
  The lock page calls `parent.sparSession.resume()`, which only a same-origin frame can reach.
  The page reconnects with its token and `resume=1`, and the hook runs with `ServerRequest.purpose == .resume`: it refuses until the app's unlock has happened, which it knows from its own store.
  The user must also be the session's.
  - A refusal answers `{"refused":…}` to that reconnect only, the session stays suspended, and the frame's window gets a `spar-resume-refused` event whose `detail.reason` is the reason, so the lock page can say so and try again.
    Spar sets no limit on refused resumes: the app's hook rate-limits its own unlock, as it must for sign-in.
  - The first admitted resume ends the suspension for the session.
    The session's runtime then writes that window's whole tree again from the view graph as it is now, in one frame, as a first mount into an empty root would, with the same ids and handler ids, what the user had typed, and the dialogs and popovers that were open, and the page removes the frame once the tree is there.
    `@State` and models are untouched, and the runtime's later frames carry on from the new tree.
    Every other window comes back the same way on its own resume.
    A window that doesn't resume within `suspendTime` is let go.
  - What the page held outside the tree isn't kept: scroll positions, the focus, text typed into a secure field, and a menu that was open.
  The app's state is.
- **Reloading** a suspended page loses its token and starts a new session, as it does for any session.
  The lock state is the app's, per user, in its store, and `suspend` is per session: `suspendPath` (below) keeps a locked user's new sessions on the lock page.
- **Older pages.**
  A page tells the server in its `hello` that it can suspend (`"suspend":true`).
  A session whose page said it can't, or an older page's, is ended when it is suspended, with a message to reload, rather than left showing the app, which it would otherwise keep on screen.
- **Desktop apps.**
  A remote window loads the lock page in the frame, and the desktop bridge, which is the top frame's only, is reached by the lock page as `parent.sparDesktop`: `parent.sparDesktop.signIn()` hands off to the system flow as in "Signing in to a server" (`docs/desktop.md`), and the frame resumes when the hand-off's cookies are set.
- The remount covers the app's tree, an extension's slot among its elements, but not what runs inside the slot: an extension instance's frames aren't sent while suspended and aren't written again, so its content should be treated as lost after unlocking.

```swift
authenticate: { request in
    guard let user = await accounts.user(signedInWith: request.cookies["session"]) else { return nil }
    if request.purpose == .resume, !(await accounts.hasJustUnlocked(user)) { return nil }
    return user
}
```

#### Suspending from the server

`SparServer.Configuration.suspendPath` is an optional hook, asked only for a user `authenticate` admitted, in every place `authenticate` runs: a new connection, a reconnect, each reauthentication pass, a resume and the page's own request.
It answers a same-origin path, with the rules of `suspend(toPath:)`, or `nil`.
It lets an app's lock hold across reloads, new tabs, a hand-made WebSocket, the user's other sessions and the app's own idle rule, which a session calling `suspend(toPath:)` for itself can't reach.

```swift
public typealias SuspendPath = @Sendable (ServerRequest, ServerUser) async -> String?
```

| Request | `nil` | A path |
|---|---|---|
| `.session`, a new connection | the session starts as usual | the session starts suspended: its app still mounts, but no frame ever reaches the page, and the first thing the page gets after its token is the suspend |
| `.session`, a reconnect or a reauthentication pass of a running session | nothing changes | the session is suspended at the path, as if it had called `suspend(toPath:)` |
| `.session`, a reconnect or a pass over a suspended session | it stays suspended until its page resumes | it stays suspended at the path it has, and isn't ended |
| `.resume` | the resume is admitted | the resume is refused (`spar-resume-refused`, with the reason "This session is locked."), and the session stays suspended |
| `.page` | the page is served | the page is served; its session then starts suspended, by the first row |

- A user `authenticate` refuses, or whose id changed, still ends the session, whatever the hook says.
- A path that isn't a same-origin path is reported on standard error and treated as `nil`.
- A page that didn't say `"suspend":true` in its `hello` can't be suspended, so a session the hook gives a path is ended with the message to reload, as `suspend(toPath:)` does.
  For a new connection that is decided when the page's `hello` arrives.
- `ServerSession.isSuspended` is true in the session when the server suspended it, as when it suspended itself.
  The supervisor tells the session process in a record of its own, which isn't part of the page protocol.
- Resuming is the same remount as before: the session's runtime writes the whole tree again, and the supervisor drops what the app sent while the window was suspended.
  A session that started suspended is given its page's `hello` while suspended, so its app has mounted by then, and nothing else the page sends.
- `suspendTime` still ends a session suspended for too long, whoever suspended it.

The lock pattern: the Lock command marks the lock in the app's store and suspends its own session; the hook answers the lock page's path while the store says locked, so the user's other sessions follow within one `reauthenticateEvery`, and a reload or a new tab starts on the lock page.
Unlocking is the app's own ceremony, which clears the mark, and the hook then answers `nil` to the `.resume`.

```swift
Button("Lock") {
    Task {
        await accounts.markLocked(userID)
        ServerSession.suspend(toPath: "/lock")
    }
}

// In the configuration:
suspendPath: { request, user in
    await accounts.isLocked(user.id) ? "/lock" : nil
}
```

## The client's address

The server works out each client's address once per WebSocket, before the authentication hook runs, so the hook and the session see the same value.
`ServerRequest.remoteAddress` is that address in the hook, with `peerAddress` beside it for the connection's own, and `ServerSession.remoteAddress` is it in the app: `@Environment(\.serverSession)?.remoteAddress` in a view, `ServerSession.current?.remoteAddress` in a model.
It is only the address, with no port and no brackets; IPv6 is in its compressed lowercase form, and an IPv4-mapped IPv6 address is written as the IPv4 address, so equal addresses are equal text.
It is `nil` when the connection has no IP address, on the desktop and in Wasm.

Behind a reverse proxy, every connection is the proxy's, so the server must be told which proxies to believe:

```swift
SparServer.run(
    WorkspaceApp.self,
    configuration: .init(
        port: 8080,
        trustedProxies: ["127.0.0.1", "::1"],
        forwardedHeader: .xForwardedFor))
```

- **`trustedProxies`** lists the proxies' addresses and CIDR ranges, such as `"10.0.0.0/8"` or `"fd00::/8"`.
  It is empty by default, so no header is trusted unless the app says so.
  The documented deployment has the proxy on the same machine, so `["127.0.0.1", "::1"]` is the whole opt-in.
  An entry that isn't an address or a range, and a range with a prefix of 0 (which would trust every client), stop the server at startup with a message.
- **`forwardedHeader`** is the one header the proxies write the client's address in: `.xForwardedFor` (the default) or `.forwarded` (RFC 7239, read through its `for` parameters).
  The other is never read, so a client can't pass a header the proxy doesn't set.
- A connection from an address that isn't trusted is the client, whatever headers it sends.
- From a trusted proxy, the header is read from its right.
  Each entry is what the proxy before it says it received the connection from, so the walk starts at the connection's address, takes the rightmost entry, and goes on left past each entry that is itself a trusted proxy.
  The first entry that isn't trusted is the client; if every entry is trusted, the leftmost is.
  What is left of that entry is never read, since a client can write anything there.
  Several lines of the header are one chain, in order.
  The walk takes at most 32 entries.
- An entry is an address, or `address:port`, or a bracketed IPv6 address with an optional port; ports and zones are dropped.
  An address with a prefix, a name, `unknown`, an obfuscated `Forwarded` identifier, an entry over 80 bytes, or anything else that isn't an address is not usable.
- When a trusted proxy's header has an entry that can't be used, the walk stops and the address is the last one a trusted proxy vouched for: at worst the proxy's own, never one the client chose.
  The server writes one warning to standard error per session start, naming the session and the header, and never its value.

The proxy must set the header the server reads: a proxy that doesn't passes a client's own header through unchanged, and a trusted proxy's address then isn't a reason to believe it.
The server can't see that mistake, nor a trusted range that contains clients, nor a `forwardedHeader` that isn't the one the proxy sets.
After setting it up, open the page through the proxy and check that the app shows your address, not `127.0.0.1`.

`ServerSession.remoteAddress` is observable: it is the address of the client's latest connection, so when a client comes back from another address (a phone moving from Wi-Fi to cellular), a view or model that read it is updated, as for an `@Observable` model.
The supervisor tells the session process at start, in the JSON in `SPAR_SERVER_SESSION`, and again with an `info` record, `{"remoteAddress":"<address>"}` (or `null`), when a reconnect comes from a different address; a reconnect from the same one sends nothing.
A session with several windows has one address, the latest connection's.
Read it where something is recorded, so the record carries the address in force at that moment.
A reconnect from a new address doesn't end the session; an app that wants that reads the address and calls `endSessions`.

**The address is for logs and audit, not for access control.**
Don't allow or refuse a user by it: an allow-list by address belongs in the proxy or a firewall.

**The address is personal data** in many jurisdictions.
The server never writes it anywhere: not to standard error, not in its warnings.
The app owns what happens to it.
Before putting it in a log that can't be edited, decide whether to keep it at all, or a truncated form (for IPv4 the last octet zeroed, for IPv6 the last 80 bits), or a keyed hash, and for how long.

## The viewer's time zone

An app's views run on the server, so `TimeZone.current` there is the server's zone, not the viewer's.
The viewer's own zone is `@Environment(\.timeZone)` in a view, and `ServerSession.timeZone` for code outside views, such as a model:

```swift
struct LastSeen: View {
    @Environment(\.timeZone) private var timeZone
    let date: Date

    var body: some View {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return Text("Last seen \(calendar.component(.hour, from: date)) o'clock")
    }
}
```

The page says its zone in `hello`, from `Intl.DateTimeFormat().resolvedOptions().timeZone`, and again in each reconnect's `hello` (`docs/protocol.md`, "The viewer's time zone").
A browser has no event for a change of zone, so the page looks again when its window gets the focus and when its tab becomes visible, and sends a `timeZone` message if the zone is not the one it last sent.
A person who travels, or changes the system's zone, sees the app follow when they come back to its tab: a view that reads `\.timeZone` is updated then, and not before.

The page's text is untrusted.
The session takes a name of 1 to 64 ASCII letters, digits, `/`, `_`, `-` and `+` that `TimeZone(identifier:)` knows, and uses the zone's own identifier from then on; the page's text is never put in markup or in a log.
Any other name, a missing one (an older page), and a field that isn't a string give UTC, not the server's zone, so what an app shows doesn't depend on where it's deployed.
A bad report doesn't end the session.
Before any page has said (a headless test, a preview), and outside a server, the zone is `TimeZone.current`.

A session with several windows has one `ServerSession.timeZone`, the zone the latest report from any window named; each window's views read the zone its own page reported.
On the desktop, in a remote window or an app's own, the web view runs the same page script, so it reports the system's zone the same way, and in Wasm the app reads the zone its page reports.
Wasm builds link Foundation without its internationalization data, so a name there is accepted only if the platform's `TimeZone(identifier:)` knows it, and is UTC otherwise.

## Limits

`SparServer.Limits`, in the configuration, bounds what a client may use:

| Limit | Default | Past it |
| --- | --- | --- |
| `messageSize` | 1 MiB | The connection closes. |
| `messagesPerSecond`, `messageBurst` | 200 a second, bursts of 400 | The session ends: a page that fast isn't a person. A dragged slider reports at most once per 16 ms, about 63 a second, however fast the display (`Tests/SparServerTests/AdmissionTests.swift` checks this against the limiter). |
| `sessionsPerUser` | 10 | Another session is refused. It doesn't apply without an authentication hook, where every client is anonymous. |
| `sessions` | 500 | Another session is refused. |
| `idleTime` | 30 minutes without a message from the page | The session ends, and the page starts a new one. Every message counts, size reports included, so it reclaims sessions whose page is gone; for a limit on the user's inactivity, see "Ending an inactive session". |
| `memoryPerSession` | 1 GiB resident | The session ends. The supervisor checks every 5 seconds. |
| `fileBytesPerSecond` | 8 MiB a second | The session's reads of the user's files wait. A page that sends more than twice that at once, and a message, ends its session: it's sending what the session didn't ask for. |
| `routeRequests` | 64 | Another request to a route is a 503. Routes also have a body size (`maxBodySize`) and a `timeout` of their own, and no per-client rate. |
| `suspendTime` | 8 hours | A suspended session (see "Suspending a session") ends, and its pages start new sessions on reload. Nothing else ends it for being quiet. |
| `openFiles` | 32 | The app opens or saves no more files until it lets one go: `openFiles` and `saveFile` return nothing, and the session reports a warning. Chosen files past the limit are let go at once. |

The memory limit is on resident memory, read from `/proc` on Linux and the process's task information on macOS, rather than an address-space limit, since Swift reserves much more address space than it uses.

A search field over a server should have a debounce, since each report is a full message and a pass over the page's dirty views: `.searchable(text: $query, debounce: .milliseconds(250))`, or 200 to 300 ms, turns a typist's dozen messages a second into a few, well under the limit above.
The renderer holds the report and sends it after that quiet time, or before any other message, so nothing is lost and the text on screen is never delayed; only the filtered results lag.
The default is no debounce, so a desktop or Wasm app that filters locally answers every keystroke.

The server closes a connection with the WebSocket's closing handshake: it sends the reason and a close frame, and reads on until the page answers or two seconds pass, so the page gets the reason even while it's still sending.

## Settings

An app's `@AppStorage` values (`docs/storage.md`) are kept per signed-in user, when the server is given a folder:

```swift
SparServer.run(
    WorkspaceApp.self,
    configuration: .init(authenticate: ..., settingsDirectory: URL(fileURLWithPath: "/var/lib/workspace/settings")))
```

Each user has a JSON file of their own in it, so they have the same settings on every device and in every session.
`settingsDirectory` is `nil` by default, and then settings are kept in memory and last as long as the session.

- The file is named from `ServerUser.id`, which the app's sign-in supplies, so it is treated as untrusted.
  Only `a` to `z`, digits, `-` and `_` are kept as they are, and every other byte becomes `%` and two upper case hex digits: `user-` and the escaped id, then `.json`.
  No id can contain a separator or a dot, name another folder, or collide with another id, even on a file system that ignores case.
  An id whose name would pass 200 bytes has no file, and its settings last for the session, with a warning on standard error.
- Anonymous users, which is everyone when there is no authentication hook, always have settings in memory for the session, whatever the folder.
  There is nothing to tell them apart by, so they must not share a file.
- A user with several sessions at once shares one file: each write reads the file again and changes only its own key, so the sessions do not undo each other, and a value written by another session shows up in the next session that opens.
- The folder holds personal data: keep it with the server's other user data, and back it up with it.
  A relative folder is taken from the directory the server starts in.

Settings need no message from the page, and the page never sees them, so they are the same in a browser and in a desktop app showing the server.

## Extensions

A server runs extensions (`docs/extensions.md`) as helper processes, as the desktop hosts do, so an extension's code never reaches the browser.
`extensions` in the configuration names a folder of signed bundles and the publisher's public key:

```swift
SparServer.run(
    AtlasApp.self,
    configuration: .init(
        port: 8080,
        extensions: ServerExtensions(
            folder: URL(fileURLWithPath: "/opt/atlas/extensions", isDirectory: true),
            publicKey: publisherKey)))
```

An extension imports `SparApp`, not `SparUI`, as a server's app code does, so its helper doesn't need GTK or WebKitGTK on a Linux server.
The bundles are the flat ones the Linux and Windows apps ship, `<id>.sparextension` with its manifest, helper and `signature.json`, on Linux and macOS servers alike.
`scripts/server-extensions.sh <folder> <Product>=<id>:<element>,...` builds and signs them into a folder, with the public key beside them as `extensions.pub`; `AtlasServer --extensions <folder>` reads both.
Before a helper runs, its bundle's signature is checked against the key, so a bundle someone added to the folder, or one changed since it was signed, isn't run.

Each session runs the helpers its page asks for, as children of its own process: clients share no extension state, a helper's memory counts toward its session's `memoryPerSession`, and a helper that exits fails only that session's slots.
The page asks for an extension, and each instance's frames and messages travel over the session's WebSocket, as "Transports" in `docs/protocol.md` describes; they're counted and replayed after a dropped connection like the app's own.
Without `extensions`, a slot fails and says the server runs no extensions.

## Desktop apps on a server

A desktop app can show a server's app too, with none of the app's own code: `RemoteApp`, in SparUI, opens windows whose web views load the server's page, on macOS, Linux and Windows.

```swift
// Examples/WorkspaceRemote/main.swift
import SparUI

RemoteApp.run(name: "Field Stations", server: URL(string: "https://stations.example")!)
```

It's a desktop app like any other, packaged the same way (`docs/packaging.md`), with its own icon and window; the app runs on the server, and its data stays there.

- **The page comes from the server**, as in a browser, so signing in works as it does there: the server's own pages, or a single-sign-on provider's, set the cookie the authentication hook reads.
  `allowedNavigation` names the other origins sign-in needs, such as `https://login.example`.
- **The window goes nowhere else.** A link to any other web page, or a mail link, opens in the user's browser, and a link that would open a window does too, unless it's to an allowed origin, which loads in the window; anything else, such as a file, is refused.
- **Its web view says it's a desktop app**, with `SparDesktop/1` in its user agent, and the server's session reports `.desktop` as its client.
  It only describes the session: anyone can send that user agent, and authentication never relies on it.
- **When the server can't be reached**, the window says so, in Spar's styles, with the server's name and a Try Again button.
- Each window takes its page's title.

### A server the app starts

An app that starts its own server, or finds it, before it knows the address gives `RemoteApp.run` a closure instead of a URL:

```swift
RemoteApp.run(
    name: "Library",
    server: { secret in try await LocalServer.start(secret: secret) },
    onQuit: { await LocalServer.stop() })
```

- **The window opens at once** and runs the closure on the main actor.
  While it runs, the window shows a starting page, "Starting <name>…" under the indeterminate circular `ProgressView`, which fades in only after a quarter of a second, so a server that's up at once never flashes it.
- **When the closure returns the server's address**, the window loads its page, as with a fixed address.
  The closure's contract is to return once the server accepts connections; Spar doesn't retry the first load, so one that returns early shows the unreachable page, whose Try Again works a moment later.
- **When the closure throws**, the window shows "Can't start <name>", that the app couldn't start its server, the error's description, and Try Again.
  Spar sets no timeout on the closure: the closure knows what ready means, bounds its own wait, and throws an error that says what went wrong.
- **Try Again runs the closure again**, from the can't-start page and from the unreachable page alike, since the old address may be gone.
  The pages the app makes link to `spar-remote:retry`, which each host intercepts in its navigation delegate, and only from a page it made itself; a server's page that tries it is refused, as any scheme the app doesn't know is.
  With a fixed address, Try Again loads the address again, as before.
- **`RemoteApp.connection`** is a `RemoteConnection`, observable, whose `state` is `starting`, `ready(URL)` or `failed(String)`, and whose `restart()` runs the closure again, as when the server's address has changed or the app has seen its server stop.
  A restart tells every page it's leaving, closes the windows the session opened, as when a session ends, and starts the first window over: the starting page, then the new server's page.
  `ready` means the closure returned, not that the server answers.
  `@Environment(\.remoteConnection)` gives a view the same connection, in a process that runs a `RemoteApp`, and `nil` elsewhere.
- The closure runs in the first instance only, on every host.
  On macOS the system starts one instance of an app, on Linux the application's unique name does, and on Windows the app holds a mutex named from its identifier, in the user's session (`Local\`).
  Launching the app again finds the first through a message-only window, lets it take the foreground, tells it to come forward, and exits 0 without starting a second server.

The worked example is `WorkspaceRemote --spawn-server`, which starts the `WorkspaceServer` next to it:

```sh
swift build --product WorkspaceServer --product WorkspaceRemote
swift run --skip-build WorkspaceRemote --spawn-server
```

- The closure starts `WorkspaceServer --port 0 --exit-with-parent` as a child process, with a pipe on its standard input that the app holds.
  `exitWithParent` ends the server when that pipe closes, whether the app quits or dies.
- The secret goes in the child's environment as `SPAR_DESKTOP_SECRET`, which `WorkspaceServer` hands to `desktopSecret`, and never on its command line.
- Port 0 takes any free port, and the server reports it on standard error.
  The closure reads that line, then asks the server for its page, and throws if either takes longer than its limit.
  It returns the server's loopback address once the page answers.
- `onQuit` closes the pipe, which stops the server, and ends it if it is still running a couple of seconds later.
- `--spawn-server --check` does the same without a window: it starts the child, asks for its page, closes the pipe, and exits 0 once the server has ended too.
  CI runs it on macOS and Linux.

### Native windows beside the server's

A desktop app that needs windows of its own beside the server's, such as Settings for the server's address before any server is reached, is an ordinary `App` with a `RemoteWindowGroup` among its scenes (`docs/desktop.md`, "Remote windows beside local ones"):

```swift
@main
struct LibraryApp: App {
    var body: some Scene {
        RemoteWindowGroup(server: { secret in try await LocalServer.start(secret: secret) })
            .onQuit { await LocalServer.stop() }
        Settings { ServerSettingsView() }
    }
}
```

- `RemoteWindowGroup` takes what `RemoteApp.run` takes: a fixed `server: URL` or the `server` closure, and `allowedNavigation`; `.onQuit(timeout:perform:)` on it is `RemoteApp.run`'s `onQuit` and `quitTimeout`.
- Everything above holds for its windows: the starting, can't-start and unreachable pages, Try Again, the desktop secret, `RemoteApp.connection` and `@Environment(\.remoteConnection)`, which the app's own views, settings included, read too.
- When the app has a `Settings` scene, the can't-start page has an Open Settings… button beside Try Again, since a missing server address is the likeliest reason a server can't start.
  It links to `spar-remote:settings`, which only the app's own pages may follow, as `spar-remote:retry`.
- On macOS and Linux, while one of the server's windows is key, the menu bar is the session's, with the app's own `CommandMenu`s, `CommandGroup(after: .appInfo)` items and Settings item spliced in; while one of the app's own windows is key, it's the app's.
- The app quits when its last window closes, counting its own windows and the server's together, and never the settings window.
- On macOS, Linux and Windows, `RemoteApp.run` is this: an app whose only scene is a `RemoteWindowGroup`.
  On Windows, an app with a `RemoteWindowGroup` runs once per user session, holding the single-instance mutex, and the remote windows keep their WebView2 profile in a folder of their own, apart from the app's own windows'.
- On Windows, the remote windows show the session's menus merged with the app's own commands and Settings item, as on macOS and Linux, drawn in each window's page.
  The app's Settings opens from the can't-start page's button and from the app's own views.

### The desktop secret

Every process on the machine can reach a server on loopback, so a server the app starts must refuse sessions that aren't the app's own.
Each time the closure runs, Spar makes a new secret, 32 bytes from the system's random generator as 64 hexadecimal digits, and hands it to the closure.
When the address the closure returns is on this machine (`localhost`, `127.0.0.0/8` or `::1`), the app sets a cookie in its web views' store before the page loads: `spar-desktop`, whose value is the secret, for exactly that host (no `Domain`), path `/`, `HttpOnly`, `SameSite=Strict`, and no expiry, so it lasts only as long as the app.
It goes with the page's request, its fetches and the WebSocket's upgrade; the page's own script can't read it.
For a server elsewhere, the app sets no cookie, and the server signs its users in as usual.

The server checks it with `desktopSecret` in its configuration, which compares the cookie in constant time before the authentication hook runs, for every connection, reconnect and reauthentication:

```swift
SparServer.run(LibraryApp.self, configuration: .init(port: 0, desktopSecret: secret))
```

Without a hook, a client with the secret is admitted as anonymous; with one, the hook then decides.
Routes and the static folder (see "Routes") require it too, when the server has one, by default: a request without it is a 403 before its body is read, and a route that must be reachable without it sets `requiresDesktopSecret: false`.
The page's own `fetch` carries the cookie.
The renderer's page and assets stay open, as before.
A client without it is refused as one nobody signed in, and what it presented is never written anywhere.
The app quits with the cookie removed, as best it can; a new secret replaces it on a restart, and a page still open with the old one is refused until the restart reloads it.

What the app and its server must do:

- **Hand over the secret privately**: through a pipe on the server's standard input or its environment, which only the same user can read, and never on its command line, which every user can (`ps`, `/proc/<pid>/cmdline`).
  The server mustn't print it.
- **Bind to loopback and port 0**, and report the port it got: the address defaults to `127.0.0.1`, and a fixed port can be taken first by another process, which would then receive the page's request and its cookie.
- **Don't list another loopback origin in `allowedNavigation`**: cookies aren't tied to a port, so a server on another port of the same host would get the secret too.

The cookie is set through each platform's web view: `WKHTTPCookieStore` on macOS, the default network session's `WebKitCookieManager` on Linux, and the profile's `ICoreWebView2CookieManager` on Windows, where a cookie set before the web view is ready is set before its first navigation.
Each host's tests check that it reaches the page request, a fetch and the WebSocket's upgrade on a loopback server, and that the store keeps it as a session cookie.

### Quitting

A desktop app's quit is the same on every host, whatever starts it: the Quit or Exit command, the last window closing, SIGTERM or SIGINT on macOS and Linux, or the user's session ending.

1. Every window's page tells its session it's leaving, in parallel, for up to a second, so the server's sessions end cleanly before anything is stopped.
2. `onQuit` runs on the main actor, and the app waits for it, up to `quitTimeout` (3 seconds by default); then it's cancelled and abandoned.
   It runs once, and it can't stop the quit.
3. The app ends.

A second SIGTERM or SIGINT while the quit runs ends the app at once.
A handler that blocks the main actor stops its own timeout from running, so a watchdog on another thread, armed when the quit starts, ends the app 2 seconds after `quitTimeout` (the second the pages may take to leave, and a second of grace), writing `[Spar] warning: onQuit overran its deadline`; blocking work belongs off the main actor.
When the user's Windows session ends, the app quits within 2 seconds at most, since Windows gives an app 5 before it offers to end it (`docs/desktop.md`, "Quitting").
Nothing runs when the app crashes or is killed, so a server it started should watch for that itself: with `exitWithParent` in its configuration, the server exits when its standard input closes, which happens when the app that started it with a pipe on its standard input quits or dies, even by `SIGKILL`; its sessions end with it.
A server that started something which outlives it, such as a database, sets `onParentExit` to stop it first.
The hook runs once, when standard input reaches its end, while sessions are still running, and the server exits with status 0 when it returns.
It gets 5 seconds, a fixed limit: after that the server writes `[Spar] warning: onParentExit overran its 5 seconds` to standard error and exits anyway.
It needs `exitWithParent`, and a server configured with one without the other refuses to start.
It doesn't run when the server itself is killed with `SIGKILL`, or when the server ends any other way.
An app that started the server with pipes on its standard output and error too may have closed them before the server got going; the server ignores `SIGPIPE`, and its diagnostics go nowhere once nobody reads them, so the hook still runs.
On Windows, a job object that kills its processes when its handle closes does the same from the app's side.

### Menus and windows

The server's pages, and no others, get a bridge to the desktop app, `window.sparDesktop`, through which the page tells its session it's in a desktop app (`docs/protocol.md`, "Transports").
The session then behaves as the desktop hosts do:

- **The menu bar is the desktop app's own.** On macOS and Linux, the session builds the menu bar from the app's commands with the platform's conventions, under the same Observation tracking as a native host, and sends it whenever what it shows changes; the desktop app draws it natively and sends back the command the user chooses.
  The page draws no menu bar, so the menu's key equivalents reach the commands.
  On Windows, each window's page draws the bar with Windows' conventions, as the Windows host does, and asks the desktop app to carry out its standard commands, such as Cut or Exit.
  A Windows desktop app that says `drawsBar` in its hello gets the menus too, merges them with its own commands and hands the bar back for the pages to draw (`docs/desktop.md`, "Menus"); one that doesn't gets the session's own bar.
- **Menus follow the frontmost window.** The desktop app tells the session which window is key, and the commands' `@FocusedValue`s read that window's values.
- **`openWindow` opens a window**, of the group the id or value names, whose page joins the session; a value whose window is open brings that window to the front.
  The windows share the session's models, as a desktop app's windows do, and `dismissWindow` closes the window it's called in.
  A session opens at most 20 windows.
- **Closing a window** tells its page it's leaving first, so the session lets the window go at once; quitting the app does the same for every window, and the session ends with its last window.
  When the session has gone, the windows it opened close, and the first starts a new session.
- **Files open and save with the desktop app's panels.** The bridge says `files: true`, and the page hands it the app's file calls (`docs/protocol.md`, "Files") as `{"files":{"method","args"}}`, with a chunk's bytes as base64.
  The desktop app shows its own panels over the window, reads and writes the files on the user's machine with the code a desktop app's own files use (`docs/files.md`), and hands the page each answer as `{"fileAnswer":<answer>}`, which goes on to the session as the browser's would.
  A save is written into a hidden file beside the destination, which takes its place only when it's finished.

- **URLs open with the desktop app's system.** The page hands the app a session's `openURL` as `{"openURL":{"id","url"}}` once it has refused any scheme but `http`, `https` and `mailto` (`docs/protocol.md`, "Opening a URL").
  The desktop app opens it with `NSWorkspace`, GIO's default handler or `ShellExecuteW`, never a `file` URL, whose file would be on the server's machine, and answers `{"urlAnswer":{"id","opened"}}`, which goes on to the session as the browser's answer would.
  The bridge says `openURL: true` when the app handles it.
  The page asks the app only then; with no flag, as in a desktop app built before it, the page opens the tab itself, under the activation rule.
  A request still waiting when the page closes is answered not opened, and so is every `openURL` call the session has waiting when its window's page is gone for good, or made after.

WebKitGTK and WebView2 don't say which frame posted to the bridge, so the Linux and Windows apps hear it only while the web view shows the server's page; the server's page has no frames, and the bridge is given only to the top frame.
macOS checks the frame and its origin as well.

The menus and windows are tested against the fixture server by `Renderer/browser/server-desktop.spec.ts`, which stands in for the bridge, and on each platform: offscreen on macOS, in a GTK scenario, and on Windows against a static page, since SparServer doesn't run there.
The closure, its starting and can't-start pages, Try Again and a restart are tested on each platform the same way, and the quit by Quit, the last window closing and SIGTERM on Linux, by `applicationShouldTerminate` and SIGTERM in the test process on macOS, and by the last window closing and the session ending on Windows.

## Deploying

A server is one executable, with SparNative's resource bundle and the app's `Assets` folder beside it; `scripts/package-server.sh <Server>` builds with `swift build -c release --static-swift-stdlib --product <Server>` and makes a folder of the three, with the `Assets` folder copied from the app's source with links followed (`docs/packaging.md`, "Servers"); with Swift's runtime linked in, it runs on a Linux machine without Swift, and without GTK or WebKitGTK.
The server finds the folder beside its executable, or where `SPAR_ASSETS` names (`docs/rendering.md`, "App assets").
Run it under a service manager that restarts it, behind a reverse proxy that terminates TLS and passes WebSockets through.

With Caddy, which gets and renews the certificate itself:

```
app.example {
    reverse_proxy 127.0.0.1:8080
}
```

With nginx, the WebSocket at `/session` needs its upgrade headers passed on, and a read timeout longer than a page stays quiet:

```
location / {
    proxy_pass http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_read_timeout 1h;
}
```

`$connection_upgrade` comes from the usual `map $http_upgrade $connection_upgrade { default upgrade; '' close; }` in the `http` block.
The proxy must pass the `Host` header on, since the origin check compares the page's origin with it; or list the public origin in `allowedOrigins`.

For the app to see the client's address and not the proxy's, the server must trust the proxy and the proxy must set the header the server reads (see "The client's address"):

```swift
configuration: .init(port: 8080, trustedProxies: ["127.0.0.1", "::1"])
```

- **Caddy**'s `reverse_proxy` sets `X-Forwarded-For` (and `X-Forwarded-Proto` and `X-Forwarded-Host`) itself, and by default ignores the values a client sent, so the Caddyfile above needs no change.
  A client Caddy trusts, by `trusted_proxies` on the proxy or, as Caddy recommends, in the global `servers` options, keeps its own values, and Caddy augments the header; when Caddy sits behind another proxy, set that there, and list the other proxy in the server's `trustedProxies` too.
  Caddy doesn't touch a `Forwarded` header, so leave `forwardedHeader` at its default.
- **nginx** sets neither header unless told to, and `proxy_set_header` in a location replaces the headers of the levels above it.
  `proxy_set_header X-Forwarded-For $remote_addr;`, as above, replaces whatever the client sent with the address nginx accepted the connection from.
  With another proxy in front of nginx, use `$proxy_add_x_forwarded_for` instead, which appends `$remote_addr` to the incoming header, and list every proxy in `trustedProxies`, so the server walks past them to the client.
  Without that directive, the header a client sends reaches the server as it is.

A systemd unit for it:

```
[Unit]
Description=Field Stations
After=network.target

[Service]
ExecStart=/opt/field-stations/WorkspaceServer --port 8080
User=field-stations
Restart=on-failure
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

Each open session is a process, so a server needs memory for its supervisor plus, for each session, what the app uses: in a release build on macOS, Workspace's supervisor and each of its sessions hold about 15 MB resident, with a station's screen open. Measure your own app's on the machine it'll run on.
`limits.sessions` and `limits.memoryPerSession` keep a server within the machine it's on.
To serve more people, run several servers behind a load balancer that keeps each client on the server it started on (sticky sessions, by a cookie or the client's address), since a session lives in one server's processes; a page that lands on another server after a drop starts a new session.
Restarting a server ends its sessions; their pages start new ones when it's back.

## Not done yet

- **Security review:** don't put real client data behind a server until it has been through one, and an external penetration test.
- **TLS:** the server speaks plain HTTP; put it behind a reverse proxy that terminates TLS.

## Tests

`npm run test:server` in `Renderer/` runs the Workspace browser walk (`browser/workspace.spec.ts`) against `WorkspaceServer`, in Chromium and WebKit, with the same screenshots as the Wasm build.
It also cuts the connection mid-session (`browser/server.spec.ts`): the user's click while it's down happens when it's back, frames the page missed are replayed once, and a page that's gone longer than the reconnect window (6 seconds in the tests) starts over.
The desktop hosts test a remote app against the fixture server: `RemoteWindowGroupTests` on macOS, `GtkRemoteTests` on Linux and `aRemoteAppShowsTheServersPage` on Windows (all through `RemoteWindowGroup`, which `RemoteApp.run` is on each), which serves a static page with Python's `http.server`, since SparServer doesn't run on Windows.
Each also checks the session's menus and windows: the macOS and Linux tests against the fixture server's Fixture menu and note windows, and `aRemoteAppOpensTheWindowsItsPageAsksFor` on Windows through the bridge of a static page.
`browser/server-desktop.spec.ts` stands in for a desktop app's bridge in Chromium and WebKit.
`browser/server-openurl.spec.ts` clicks the fixture server's link buttons: a click opens a new tab through the page, a file or custom scheme opens nothing, and a stand-in desktop app's bridge gets the request and answers it.
`browser/server-files.spec.ts` opens a file on the fixture server through the browser's chooser, which the session reads 4 bytes at a time, also when the connection drops under a read's answer; saves one through a stand-in save picker; and opens and saves through a stand-in desktop app's bridge.
`Tests/SparNativeTests/RemoteWindowsTests.swift` runs a page's file calls through a desktop app's files, with stand-in panels and real files.
`browser/server-extensions.spec.ts` opens Atlas on `AtlasServer`, whose Stamps card comes from a helper on the server, and stamps it, before and after a dropped connection.
`browser/server-timezone.spec.ts` sets the page's zone with `timezoneId` and checks that the fixture's view and `ServerSession.timeZone` show it, and, in Chromium, that a zone changed under the open page is noticed on `focus` and on `visibilitychange`.
`server-test/security.test.ts` sends the zone in `hello` and in a `timeZone` message, as well as malformed, oversized and mistyped ones, which leave the session alive and at UTC.
`browser/server-assets.spec.ts` checks, in Chromium and WebKit, that an `Image("fixture-mark.png")` loads from `/assets/` at its header's size, and (Chromium) that a remote image is blocked by the policy.
`browser/server-pdf.spec.ts` runs the fixture server's `--pdf` page in Chromium and WebKit: a PDF file on the server's disk is read by the session and shown in a frame whose blob is typed `application/pdf` and holds the file's bytes, a page change moves the frame without a new blob, other bytes revoke the old URL, and a missing file and a file that isn't a PDF empty the viewer and tell the app once each; it also checks, in Chromium, that the policy refuses nothing the viewer does.
`browser/server-math.spec.ts` runs the fixture server's `--math` page in Chromium and WebKit: formulas and a flowchart draw under the server's policy with no violation, a plugin's stylesheet, fonts and chunks are served from their nested paths with their types and the page's policy, wide display math scrolls in its own box without widening the page, and TeX and Mermaid source that can't be read show nothing and tell the app once each (`docs/math.md`, `docs/diagrams.md`).
`browser/server-scroll.spec.ts` runs the fixture server's `--scroll` page in Chromium and WebKit: the page works out the chapter at the top of a scroll view and sends the server one `spar-scrollposition` message for each change and none while the chapter stays the same, the binding follows it without scrolling the page back, and setting the binding on the server scrolls the chapter to the top.
`RoutesTests` covers the route table (path shapes, overlap, the server's own paths, matching), cookies, response headers, the origin rule and the static folder's listing, links, limits and tags, with no sockets.
`server-test/security.test.ts` runs the routes against the fixture server (`--routes`, `--route-body-limit`, `--route-timeout`, `--route-requests`, `--static-folder`, `--bad-route`) over raw sockets, with the path as written: cookies in and out, the 413 for `Content-Length` and chunked bodies, the origin check, the paths no route matches, the startup failures, traversal and links in the static folder, a file swapped for a link after startup, a 24 MiB file streamed whole, `304`, the desktop secret, a handler that throws with a marker in the request that must not reach the log, the deadline and the cap, the hook not running for a route, and a session working beside routes.
`PageAssetsTests` covers the table, and `server-test/security.test.ts` asks the fixture server for the images and for paths that climb out of `/assets/`, with the path exactly as written.
`SessionSettingsTests` and `server-test/security.test.ts` check the settings files: two users who don't see each other's values, values that outlast a session and the server, anonymous users who keep nothing, ids that try to name a file outside the folder.
`server-test/security.test.ts` talks to a fixture server (`Tests/ServerFixture`, whose authentication and limits the tests set) over raw WebSockets, as an attacker would: clients that aren't signed in, pages from other origins, made-up, malformed and other users' tokens, joining a window the session never opened or another user's, messages that aren't the renderer's, binary and oversized messages, floods, read answers nobody asked for and floods of them, too many sessions, idle and oversized sessions, signing out, and reauthentication; the client's address, with `X-Forwarded-For` and `Forwarded` sent from the loopback client to fixture servers that trust it or don't (`--trusted-proxy`, `--forwarded-header`, `--require-address`), including spoofed chains, garbage and huge headers, several header lines, and a reconnect from another address (`ClientAddressTests` and `SessionAddressTests` cover the parser, the resolver and the session's side); and for extensions, unknown, malformed, changed and other publishers' bundles, messages for instances that don't exist, and a helper that dies.
It also checks a desktop app's secret: no cookie, an empty one, one a character short, long or wrong, and the secret under another name are all refused, on a new connection and a reconnect, with or without a hook, and nothing presented reaches the server's log; and a server with `exitWithParent` exits when its standard input closes, ending its sessions, after running `onParentExit` for at most 5 seconds, even when the app closed all three of the server's pipes before it was serving; `onParentExit` without `exitWithParent` is refused at startup.
`AdmissionTests` covers the comparison.
`UserInputTests` covers the kinds that count as the user's input, in both the supervisor's and the session's recording, and `SessionSuspendPathTests` covers `suspendPath` for each kind of request, and `server-test/security.test.ts` runs the fixture server with `--lock-file`, whose hook answers `/lock` while the file exists: a new connection starts suspended with no frame, a pass suspends a running session and leaves a suspended one, a resume is refused until the file is gone, and a page that can't suspend is ended.
`server-test/security.test.ts` runs the fixture server with `--idle-limit`, whose hook refuses a session whose user did nothing for that long, so a client that only reports sizes and hovers is signed out and one that clicks isn't.
Build the servers first, with `swift build --product <Server>` for `WorkspaceServer`, `AtlasServer` and `ServerFixture`, and the signed Stamps bundle with `scripts/server-extensions.sh .build/server-extensions Stamps=stamps:card`; `SPAR_SERVER_EXTENSIONS` names another folder of them.
`SPAR_SERVER_BIN` names the folder the servers are in, by default the debug build's.
CI's Server job runs it against a debug build from the Linux job, with Swift's runtime linked in, on a machine with no GTK or WebKitGTK.
