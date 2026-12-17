import SparCore
import SparProtocol

/// A secure field: a password `input` that the runtime never fills in.
///
/// The binding's text is not part of the description. An empty binding is the value `""`, which
/// clears the field; a non-empty one is `nil`, which means the page already shows it, so no
/// frame ever carries it.
@MainActor
func secureFieldRendering(
    _ field: SecureField, extraClasses: [String],
    disabledAttribute: [String: PatchBatchBuilder.Value], submit: [SubmitAction]
) -> ElementRendering {
    let text = field.text
    let current = text.wrappedValue
    let attributes: [String: PatchBatchBuilder.Value] = [
        "type": .string("password"), "placeholder": .string(field.prompt),
        "aria-label": .string(field.prompt),
        "autocomplete": .string(field.contentType.autocomplete),
        "spellcheck": .string("false"), "autocapitalize": .string("off"),
        "autocorrect": .string("off"),
    ]
    var actions: [String: EventAction] = [
        "input": { event in
            if let value = event.value {
                text.wrappedValue = value
            }
        }
    ]
    // Nothing is sent with a submit, so the secret travels only in the page's input reports.
    actions["spar-submit"] = submitHandler(submit, for: .text)
    return ElementRendering(
        description: ElementDescription(
            kind: "input", classes: ["spar-textfield", "spar-securefield"] + extraClasses,
            attributes: attributes.merging(disabledAttribute) { $1 },
            inputValue: current.isEmpty ? "" : nil,
            // A binding that clears after an edit has to clear the page's field too.
            correctsEdits: true, isSecret: true,
            secretDigest: current.isEmpty ? nil : current.hashValue),
        actions: actions,
        layout: .fixed(.horizontal))
}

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
