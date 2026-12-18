# PDF viewers

`PDFViewer` shows a PDF with the platform's own viewer, so an app needs no other program to show one.
It scrolls its pages itself, and the viewer gives the user zoom, text selection and find.

```swift
PDFViewer(url: invoiceFile, page: 3) { error in
    message = "Can't show the invoice: \(error)"
}

PDFViewer(data: bytes)
```

`PDFViewer(url:page:onFailure:)` and `PDFViewer(data:page:onFailure:)` are in SparCore, with `PDFViewerError`, whose cases are `.unreadable(String)` and `.notAPDF`.
Like `Image`, they use FoundationEssentials for `Data` and `URL` where it exists, so a Wasm app doesn't link the rest of Foundation.

## What it shows

- `url` is a local file URL on the machine Swift runs on, which is the server in server mode.
  Swift reads the file, so the page never touches the file system, and nothing but the bytes Swift sent can be shown.
  A Wasm app in a browser has no file system for the file to be on, so use `data:` there.
- A missing or unreadable file, or bytes that don't start with `%PDF-`, call `onFailure` and send nothing.
  The viewer is empty then: if it showed a document before, the page takes that one away, since it is no longer what the app means to show.
  `onFailure` runs after the frame that mounted or changed the viewer, once for each file or bytes that fail, not on every render.
- The view is flexible on both axes and fills the space it is offered.
- `page` opens the document at that page, counted from 1, through the `#page=N` fragment the browsers' viewers honour.
  A number below 1 is reported as a warning and ignored.
  Changing only `page` moves the viewer to the page and sends no bytes.
  It does so with a new frame for the same document, so the viewer's scroll position and zoom start over, which a jump to another page does anyway.

## What is sent, and when

The bytes go to the page once, in chunks of 256 KiB, as `loadPDF` calls on the viewer's element (`docs/protocol.md`, "PDF viewers"), in the same frame as the element when it is mounted.
The page keeps the chunks until they're all there, makes a `Blob` typed `application/pdf` and a `blob:` URL of it, and shows the URL in an `iframe` it makes inside the element.
The page revokes the URL when the element goes, when the session ends and when the bytes change, so the document lives in the page only as long as it is shown, which for a large file means the whole PDF in the page's memory: fine for tens of megabytes.
It is the one path on every host, since Wasm has no server to serve a file from.

Rendering the view again doesn't send the bytes again.
The viewer's content is compared with what was sent last, and the bytes go again only when it differs:

- For `data:`, the same storage (the app rendering the view again with the `Data` it already holds) is the same bytes, and anything else is compared by content, so an equal copy is not sent either.
- For `url:`, the key is the path with the file's size and modification date, read with a stat when the view is rendered, so a file that changes on disk is sent again at the next render and an unchanged one is not read again.
- After a remount, when the runtime writes the whole tree to a page that has forgotten it, the page has nothing, so the runtime sends every viewer's document again, reading a file again.

## Where it works

| Host | How it shows |
| --- | --- |
| Wasm in a browser | The browser's PDF viewer in the frame |
| Server mode | The browser's, with the bytes sent over the session's WebSocket |
| macOS | WebKit's PDF view in the existing web view, not a native PDFKit view |
| Linux and Windows | The web view's own: WebKitGTK's and WebView2's |

The policies of the server's page and of the desktop hosts' page allow `frame-src blob:` and change nothing else (`docs/server.md`, "PDF viewers"; `docs/desktop.md`, "PDF viewers").
`iframe` stays a forbidden protocol kind: the frame is the renderer's own, made when a document is whole.

> [!warning]
> The tests don't check drawing, since headless browsers may not draw a PDF: they check what the page made (the blob's bytes and type), the frame's address and its fragment, and that the policy refused nothing.
> Drawing was seen by hand, on 2026-12-18, in Playwright's Chromium (the full build, in its new headless mode) and its WebKit on macOS, from a `blob:` URL in a frame under `default-src 'none'; frame-src 'self' blob:`, so a frame that inherits that policy isn't blocked there.
> It has not been seen in WebKitGTK, WebView2, or the macOS host's own web view.

## Tests

- `Tests/SparRuntimeTests/PDFViewerTests.swift` renders the view with bytes and a file, in one chunk and many, checks the page attribute and the flexibility, the failures for a missing file, a file that isn't a PDF and short or foreign bytes (each reported once, and the old document taken away), that rendering again with the same bytes, an equal copy or the same file sends nothing, that a changed file and other bytes are sent again, that a page change alone sends no bytes, that an app that changes its own state in `onFailure` settles, and that a remount sends the document again.
  `HeadlessTree` plays the page: it checks `loadPDF`'s node and arguments as the renderer does and keeps each viewer's document.
- `Renderer/test/pdf.test.ts` plays the renderer: chunks reassembled in order, the blob's type and bytes, the fragment, a page change that makes no new blob, revocation when bytes change, when the element or a subtree holding it is removed, and when the session ends, the clearing call, chunks that don't follow each other, and the protocol errors.
- `Renderer/browser/examples.spec.ts` shows FormDemo's document in Chromium and WebKit, reads the blob it made, checks that the frame fills the element, that a page change moves the frame and makes no new blob, and that hiding the viewer revokes the URL.
- `Renderer/browser/server-pdf.spec.ts` does the same for a file on the server's disk, against the fixture server's `--pdf` page, and checks the empty viewer and what the app is told for a missing file and a file that isn't a PDF; `npm run test:server` runs it.
- `PageAssetsTests` and `AppAssetsTests` pin the two policies, and `server-test/security.test.ts` asks the running server for the server's.
