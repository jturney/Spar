import SparCore
import SparProtocol

/// A text editor: a `textarea` between its fewest and most lines.
@MainActor
func textEditorRendering(
    _ editor: TextEditor, extraClasses: [String],
    disabledAttribute: [String: PatchBatchBuilder.Value]
) -> ElementRendering {
    let text = editor.text
    let lines = editor.resolvedLines
    let attributes: [String: PatchBatchBuilder.Value] = [
        "rows": .string(String(lines.lowest)), "placeholder": .string(editor.prompt),
        "aria-label": .string(editor.prompt),
    ]
    return ElementRendering(
        description: ElementDescription(
            kind: "textarea", classes: ["spar-texteditor", "spar-textfield"] + extraClasses,
            attributes: attributes.merging(disabledAttribute) { $1 },
            styles: [
                "--spar-editor-min-lines": .string(String(lines.lowest)),
                "--spar-editor-max-lines": .string(String(lines.highest)),
            ],
            inputValue: text.wrappedValue),
        actions: [
            "input": { event in
                if let value = event.value {
                    text.wrappedValue = value
                }
            }
        ],
        layout: .fixed(.horizontal), warnings: lines.warning.map { [$0] } ?? [])
}
