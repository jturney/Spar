import SparCore
import SparProtocol

/// A search field: a `div` holding the magnifier, the `input` and the clear button.
@MainActor
func searchFieldRendering(_ field: SearchField, extraClasses: [String]) -> ElementRendering {
    let placement =
        field.placement.name == "automatic" ? [] : ["spar-search-\(field.placement.name)"]
    return ElementRendering(
        description: ElementDescription(
            kind: "div", classes: ["spar-search"] + placement + extraClasses,
            attributes: ["role": .string("search")]),
        content: TupleView(
            Icon(.search), SearchFieldPart(kind: .input, field: field),
            SearchFieldPart(kind: .clear, field: field)),
        layout: .fixed(.horizontal))
}

/// Whether a view renders a search field's `input`, which takes the field's focus.
@MainActor
func isSearchInput(_ view: any View) -> Bool {
    (view as? SearchFieldPart)?.kind == .input
}

@MainActor
func searchFieldPartRendering(
    _ part: SearchFieldPart, disabledAttribute: [String: PatchBatchBuilder.Value],
    submit: [SubmitAction] = []
) -> ElementRendering {
    let field = part.field
    switch part.kind {
    case .input:
        let text = field.text
        let milliseconds = field.debounceMilliseconds
        var attributes: [String: PatchBatchBuilder.Value] = [
            "type": .string("search"), "placeholder": .string(field.prompt),
            "aria-label": .string(field.prompt), "autocomplete": .string("off"),
            "spellcheck": .string("false"),
        ]
        if milliseconds > 0 {
            attributes["data-spar-debounce"] = .string(String(milliseconds))
        }
        var actions: [String: EventAction] = [
            "input": { event in
                if let value = event.value {
                    text.wrappedValue = value
                }
            }
        ]
        // The renderer sends any held text first, so the binding already has it. The field's own
        // action is the nearest, so it runs first.
        let environment = submitHandler(submit, for: .search)
        if field.onSubmit != nil || environment != nil {
            let own = field.onSubmit
            actions["spar-submit"] = { event in
                own?(event.value ?? text.wrappedValue)
                environment?(event)
            }
        }
        return ElementRendering(
            description: ElementDescription(
                kind: "input", classes: ["spar-textfield", "spar-search-input"],
                attributes: attributes.merging(disabledAttribute) { $1 },
                inputValue: text.wrappedValue),
            actions: actions, layout: .fixed(.horizontal))
    case .clear:
        // The page empties the field and shows or hides this button; Swift hears only the
        // field's own `input`.
        return ElementRendering(
            description: ElementDescription(
                kind: "button", classes: ["spar-search-clear"],
                attributes: [
                    "type": .string("button"), "aria-label": .string("Clear"),
                ].merging(disabledAttribute) { $1 }),
            content: Icon(.close))
    }
}
