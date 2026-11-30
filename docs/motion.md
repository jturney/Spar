# Motion

Spar animates four kinds of change with springs: a view appearing, a view disappearing, an element moving, and an element resizing.
Nothing animates unless the code names the change, and with the OS's reduced-motion setting on, every change is immediate.
The FormDemo example animates its list and its subscription note.

## Naming a change

```swift
Button("Details") {
    withAnimation { showsDetails.toggle() }
}

VStack { ForEach(items) { ItemRow(item: $0) } }
    .animation(.snappy, value: items)
```

- `withAnimation(_:_:)` animates what the writes in its closure change: `@State`, bindings and `@Observable` properties.
  A write next to it in the same event, outside the closure, applies at once.
  `withAnimation(nil) { ... }` makes the changes without animation.
- `.animation(_:value:)` animates the changes in the modified view when `value` changes, and only then.
  A view's first appearance isn't a change.
  Its neighbours in the same container move with it.
- There is no `.animation(_:)` without a value: in SwiftUI it animated every change that passed through it, wanted or not.

The granularity is the view whose body reads the state: two writes read by the same view's body re-render it once, in the animation of either.

## Animations

Every animation is a spring, as in SwiftUI:

| Animation | Spring |
| --- | --- |
| `.default` | The motion tokens, `--spar-motion-spring-duration` (0.4 s) and `--spar-motion-spring-bounce` (0) |
| `.smooth` | 0.5 s, no bounce |
| `.snappy` | 0.5 s, bounce 0.15 |
| `.bouncy` | 0.5 s, bounce 0.3 |
| `.spring(duration:bounce:)` | Its own; the duration is how long it takes to look settled, and a bounce from 0 toward 1 overshoots |

The renderer turns a spring into a CSS `linear()` easing sampled from the spring's motion, and plays it with the Web Animations API until the spring settles.

## Transitions

```swift
if showsBanner {
    Banner().transition(.move(edge: .top).combined(with: .opacity))
}
```

A transition says how a view enters and leaves when its insertion or removal is animated; otherwise it appears and disappears at once.
Without `.transition`, a view fades.

- `.opacity`, `.scale` (from 85%, fading), `.move(edge:)` (by its own size), `.slide` (in from the leading edge, out to the trailing), and `.identity` (no effect of its own, though its neighbours still move).
- `.combined(with:)` plays two together; `.asymmetric(insertion:removal:)` enters with one and leaves with another.
- The transition is an attribute of the first element down, `data-spar-transition` (see `docs/protocol.md`).
- A row of a `List` is its own element around the view the app gives it, so a `.transition` outermost on the row's view is put on the row's element (`option` or `listitem`), and the whole row plays it as a `ForEach` row in a stack does; one under other modifiers stays on the view inside the row.
  A windowed list renders only the rows in view, so a row that enters or leaves the window as the list scrolls does not animate, and a row outside the window that is inserted or removed has nothing on the page to animate.

## Leaving and coming back

A view removed in an animated change doesn't go at once.
Its elements stay in the page, out of flow where they were, inert and hidden from assistive technology, while their neighbours close up and they play their exit.
The page reports them `left` when the exit ends, and only then does Swift free the view: its `.onDisappear` runs and its task is cancelled then.
While it leaves, the view is frozen as it was and doesn't follow its state.

If the same view comes back to the same place before it's freed (the same branch of an `if`, the same `ForEach` id, or the same optional), the leaving view is reused: its elements return to the page, its exit plays backwards from wherever it got to, and its state is kept.

A dialog closes at once, since the page's top layer has no exit.
A leaving view inside a container that is itself removed goes with it.

## Moves and resizes

In an animated change, the renderer measures the elements of the animated subtree before the change and after it.
An element whose box moved slides from its old place; one whose size changed grows or shrinks from its old size, clipped as it does.
A child carried along by its parent's move doesn't move again on its own.
An animation that interrupts another starts from wherever the element is on screen.
A subtree of more than 2,000 elements isn't measured: its elements still enter and leave, but don't slide.

The animated subtree is the container of the view with `.animation(_:value:)`, or of each view a `withAnimation` write re-renders.

## Reduced motion

With `prefers-reduced-motion: reduce`, the renderer ignores animated segments, hides a leaving element at once and reports it left in the same turn, so every change is immediate and nothing animates.
The spring token's duration is also 0 then.

The same holds while the page is hidden (a background tab, a minimized window): its animation clock stands still, so an exit would never end and the view would never be freed.
When the page hides, every animation in progress ends at once, and leaving elements are reported left.

## Testing

The headless backend records leaving elements: `HeadlessNode.isLeaving`, `HeadlessTree.leaving`, and `HeadlessTree.animatedChanges` for the inserts and leaves in the last frame's animated segments.
`HeadlessHost.finishLeaving()` reports every leaving element left, as the page does when the exits end.
