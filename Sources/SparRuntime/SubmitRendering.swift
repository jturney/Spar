import SparCore

/// The handler of a text field's `spar-submit` for the actions the modifiers above it passed
/// down, or `nil` when none answers to `trigger`, so a field with nothing to run is never
/// listened to and keeps Return as it was. The actions run nearest first.
@MainActor
func submitHandler(_ actions: [SubmitAction], for trigger: SubmitTriggers) -> EventAction? {
    let matching = actions.filter { $0.triggers.contains(trigger) }.map(\.action)
    guard !matching.isEmpty else { return nil }
    return { _ in
        for action in matching {
            action()
        }
    }
}
