# Files

An app opens and saves the user's files with `openFiles` and `saveFile` from its environment.
Both work a chunk at a time, so a file of any size takes about one chunk of memory, and both return the files themselves, not paths, so the same code works wherever the app's Swift runs.
Bytes are `[UInt8]`, so Spar's core needs no Foundation, which would grow every Wasm app by about 1.5 MB compressed; `Data(chunk)` makes one a `Data`.

```swift
@Environment(\.openFiles) private var openFiles
@Environment(\.saveFile) private var saveFile

for file in await openFiles(types: ["csv"], allowsMultiple: true) {
    print(file.name, file.size ?? -1)
    for try await chunk in file.bytes() {
        parser.feed(chunk)
    }
}

if let destination = await saveFile(suggestedName: "Report.csv", types: ["csv"]) {
    for row in rows {
        try await destination.write(Array(row.csvLine.utf8))
    }
    try await destination.finish()
}
```

## Opening

`openFiles(types:allowsMultiple:)` asks the user for files, with the system's panel, and returns an `OpenedFile` for each, or none if the user cancels.
`types` are file name extensions, such as `"csv"`; empty allows any file.

- `name` is the file's name, without its folder, and `size` its size in bytes, when the platform says.
- `bytes(chunkSize:)` is an `AsyncSequence` of `[UInt8]`, 256 KB at a time by default.
  Each chunk is read only when the loop asks for it.
- `data(upTo:)` reads the whole file, for one the app is willing to hold in memory, and throws `FileError.tooLarge` for a file larger than the limit, without reading past it.

A file that can't be read, because it went away or its connection ended, throws `FileError.unavailable` with the reason.

## Saving

`saveFile(suggestedName:types:)` asks the user where to save, and returns a `SaveDestination`, or `nil` if the user cancels.

- `write(_:)` writes the next chunk, and returns once the destination has taken it, so an app that writes faster than its destination can take waits instead of filling memory.
- `finish()` completes the file, which only now appears where the user chose.
- `cancel()` discards what was written.
  A save that's cancelled, or that fails, or that the app abandons without finishing, leaves the place the user chose as it was: an existing file there is kept.

`saveFile(_:suggestedName:types:)` asks and saves a whole `[UInt8]` at once, and returns whether it saved; `false` if the user cancelled.

## On the desktop

On macOS, Linux and Windows, the system's open and save panels choose the files, attached to the view's window, and the app reads and writes them directly.
A save is written to a hidden file beside the destination, which takes the destination's place when it's finished.

`openPanel` and `savePanel` stay for desktop apps that want paths, to open with other APIs; they work only where the app runs on the user's own machine.

## In the browser

Where the app's Swift runs as Wasm in the page, the page asks the user, with calls on its root (`docs/protocol.md`, "Files"):

- Opening shows the browser's file chooser, which allows the given extensions.
  Each chunk the app asks for is read from the file then, as a slice, and nothing is read that the app doesn't ask for.
- Saving goes to the file the user picks with the browser's save picker, where there is one (Chromium's), written as chunks come.
  Safari and Firefox have none, so there the page keeps the chunks, in the user's memory rather than the app's, and downloads them as the suggested name when the save finishes; `name` is then the suggested name.
- A save keeps up to four chunks on their way to the page, and `write` waits once that many are, so the page sets the pace.

A browser shows a file chooser or save picker only soon after the user does something, such as a click, so call `openFiles` and `saveFile` from an action the user took.

## On a server

Not done yet: in a server's session, `openFiles` and `saveFile` report a warning and return nothing.
They come next, through the browser's chooser and downloads, and through a desktop app's panels for a server's app (`docs/server.md`).

## Tests

`Tests/SparRuntimeTests/PageFilesTests.swift` plays the page for a runtime: reads pulled a slice at a time, a save that keeps four chunks on their way and waits for the page, failures, and cancelling.
`Renderer/browser/examples.spec.ts` opens a file in FormDemo through the browser's chooser, in Chromium and WebKit, and saves one through a stand-in save picker and as a download.
`Tests/SparNativeTests/LocalFilesTests.swift` reads a file in chunks, bounds `data(upTo:)`, and checks that a save appears only once it's finished, that a cancelled or failed one leaves what was there, and that saving at once writes and finishes.
The Linux and Windows hosts' dialog tests read a file and write one in pieces through their real dialogs.
macOS's panels are modal and need a person, so its host isn't tested through them; it shares the code the unit tests check.
