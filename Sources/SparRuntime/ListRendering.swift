import SparCore
import SparProtocol

// A list's elements. A list that selects its rows is a `listbox` of `option`s, the page moves
// the focus and sends selection requests itself, and Swift answers with `aria-selected`; one
// that doesn't is a plain `list` of `listitem`s. "Lists" in docs/protocol.md is the contract.

/// The elements for a list's parts, or `nil` for any other view.
@MainActor
func listRendering(
    for view: any View, extraClasses: [String], style: ListStyle
) -> ElementRendering? {
    guard let part = view as? ListPart else { return nil }
    switch part.kind {
    case .root(let root):
        var attributes: [String: PatchBatchBuilder.Value] = [
            "role": .string(root.isSelectable ? "listbox" : "list")
        ]
        if root.isMultiple {
            attributes["aria-multiselectable"] = .string("true")
        }
        return ElementRendering(
            description: ElementDescription(
                kind: "div",
                classes: ["spar-list"] + (style.name.isEmpty ? [] : ["spar-list-\(style.name)"])
                    + extraClasses,
                attributes: attributes),
            content: part.content, layout: .fixed(.horizontal))
    case .section(let title):
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-list-section"] + extraClasses,
                attributes: ["role": .string("group")]
                    .merging(title.map { ["aria-label": .string($0)] } ?? [:]) { $1 }),
            content: part.content, layout: .fixed([]))
    case .sectionHeader:
        // The group already carries the title, so assistive technology skips the header.
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-list-section-header"] + extraClasses,
                attributes: ["aria-hidden": .string("true")]),
            content: part.content, layout: .fixed([]))
    case .sectionFooter:
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-list-section-footer"] + extraClasses),
            content: part.content, layout: .fixed([]))
    case .row(let row):
        var attributes: [String: PatchBatchBuilder.Value] = [
            "role": .string(row.selected == nil ? "listitem" : "option")
        ]
        var actions: [String: EventAction] = [:]
        var warnings: [String] = []
        if let selected = row.selected {
            attributes["aria-selected"] = .string(selected ? "true" : "false")
            if let onSelect = row.onSelect {
                actions["spar-select"] = { event in onSelect(event.value ?? "replace") }
            }
            if let control = firstControl(in: part.content) {
                warnings.append(
                    "a \(control) in a row of a List that selects its rows: a click on it and the row's own selection would fight; put rows with controls in a List with no selection"
                )
            }
        }
        // A row lays its views out in a line, as a stack does.
        return ElementRendering(
            description: ElementDescription(
                kind: "div",
                classes: ["spar-list-row", "spar-hstack", "spar-align-center"] + extraClasses,
                attributes: attributes),
            actions: actions, content: part.content, layout: .stack(.horizontal),
            warnings: warnings)
    }
}

/// The name of the first control a row's views hold, found through the structure that can be
/// read without running a custom view's body, or `nil` when there is none.
@MainActor
private func firstControl(in view: any View) -> String? {
    if view is any ButtonProtocol { return "Button" }
    if view is Toggle { return "Toggle" }
    if view is TextField || view is SecureField || view is SearchField { return "TextField" }
    if view is TextEditor { return "TextEditor" }
    if view is any PickerProtocol { return "Picker" }
    if view is any StepperProtocol { return "Stepper" }
    if view is any SliderProtocol { return "Slider" }
    if view is any MenuProtocol { return "Menu" }
    if let optional = view as? any OptionalViewProtocol {
        return optional.wrappedView.flatMap(firstControl)
    }
    if let tuple = view as? any TupleViewProtocol {
        return tuple.childViews.lazy.compactMap(firstControl).first
    }
    if let conditional = view as? any ConditionalViewProtocol {
        return firstControl(in: conditional.activeBranch.view)
    }
    if let forEach = view as? any ForEachProtocol {
        return forEach.identifiedViews.lazy.compactMap { firstControl(in: $0.view) }.first
    }
    if let stack = view as? any StackProtocol {
        return firstControl(in: stack.stackContent)
    }
    if let modified = view as? any ModifiedContentProtocol {
        return firstControl(in: modified.contentView)
    }
    if let menu = view as? any ContextMenuProtocol {
        return firstControl(in: menu.contextContent)
    }
    return nil
}
