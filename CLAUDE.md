# Spar

Spar is a private, SwiftUI-style declarative UI framework written in Swift. It renders through a
patch stream: first to the DOM, either in a system web view or as Wasm in the browser. Its first
user is a separate private app. Nothing specific to one app belongs here.

## Read first
- `docs/Architecture.md`: why things are designed the way they are. Read once per session.
- `docs/Handoff.md`: what to build. Defaults, layouts, wire format, tasks. This is the source of truth.
- This repo owns tasks **F1.x** in `docs/Handoff.md`.
- Both are design specs kept as local, untracked files, not committed. A clone without them has the
  repo docs (`docs/protocol.md`, `layout.md`, `rendering.md`, `theme.md`, `desktop.md`,
  `plugins.md`, `forms.md`, `datagrid.md`, `charts.md`, `motion.md`, `devtools.md`,
  `extensions.md`, `examples.md`, `packaging.md`, `toolchain.md`), which record what was
  built.

## How to work
- Do one task per session, in order, unless Jet says otherwise. Put the task ID in the PR title (e.g. `F1.3`).
- A task is done when its acceptance criteria pass, tests are added, CI is green on all required jobs,
  public APIs have DocC comments, and `docs/` is updated if behavior or the protocol changed.
  In phase 1 the repo isn't pushed, so every check the CI workflow runs passing locally stands in
  for green CI.
- Build against the defaults in the "Decisions and defaults" table. If one turns out to be wrong,
  stop and ask Jet. Never silently pick something else.

## Ground rules
- The core depends only on the Swift standard library, Foundation and Observation. Any new
  third-party dependency needs Jet's approval.
- Swift 6 language mode with complete strict concurrency. The view graph and runtime are `@MainActor`.
- Format with `swift-format`. No force-unwraps or `fatalError` for recoverable cases in library code.
- `docs/protocol.md` is the wire-format source of truth. Any new op or field means a protocol
  version bump and Jet's approval.
- Components read only design tokens: no hard-coded colors, sizes or fonts.
- Avoid every quirk in the "SwiftUI quirks to avoid" table in `docs/Architecture.md`.

## Stop and ask Jet when
- a SwiftUI-compatible API would bring back one of the listed quirks;
- the patch protocol needs an op or field that isn't in the spec;
- a toolchain limitation (Wasm, Windows, Linux) forces a design change;
- anything is out of scope for the current phase (see "Out of scope for phase 1").

## Commands
```
swift build
swift test
swift build --swift-sdk <wasm-sdk-id> --product Counter
cd Renderer && npm ci && npm run build && npm test
```
