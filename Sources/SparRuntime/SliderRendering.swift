import SparCore
import SparProtocol

/// Whether a view renders the element that takes a slider's keyboard focus: the slider itself
/// when it has no labels, and the control inside the row when it has.
@MainActor
func isSliderControl(_ view: any View) -> Bool {
    if let part = view as? SliderPart {
        return part.kind == .control
    }
    if let slider = view as? any SliderProtocol {
        return slider.minimumLabelView == nil && slider.maximumLabelView == nil
    }
    return false
}

/// A slider: the `input` alone, or a row of it between its two labels.
@MainActor
func sliderRendering(
    _ slider: any SliderProtocol, extraClasses: [String],
    disabledAttribute: [String: PatchBatchBuilder.Value],
    warn: @escaping @MainActor (String) -> Void
) -> ElementRendering {
    let minimum = slider.minimumLabelView
    let maximum = slider.maximumLabelView
    guard minimum != nil || maximum != nil else {
        return sliderControlRendering(
            slider, extraClasses: extraClasses, disabledAttribute: disabledAttribute, warn: warn)
    }
    // The modifiers' attributes, such as a label or a spoken value, describe the control, so
    // they pass through the row to it.
    let leading = minimum.map { SliderPart(kind: .minimum, slider: nil, label: $0) }
    let trailing = maximum.map { SliderPart(kind: .maximum, slider: nil, label: $0) }
    var rendering = ElementRendering(
        description: ElementDescription(kind: "div", classes: ["spar-slider-row"] + extraClasses),
        content: TupleView(
            leading, SliderPart(kind: .control, slider: slider, label: nil), trailing),
        layout: .wrapper(forces: [], blocks: []))
    rendering.attributeTarget = .content
    return rendering
}

@MainActor
func sliderPartRendering(
    _ part: SliderPart, disabledAttribute: [String: PatchBatchBuilder.Value],
    warn: @escaping @MainActor (String) -> Void
) -> ElementRendering {
    switch part.kind {
    case .control:
        guard let slider = part.slider else {
            return ElementRendering(description: ElementDescription(kind: "span"))
        }
        return sliderControlRendering(
            slider, extraClasses: [], disabledAttribute: disabledAttribute, warn: warn)
    case .minimum, .maximum:
        var rendering = ElementRendering(
            description: ElementDescription(
                kind: "span",
                classes: [part.kind == .minimum ? "spar-slider-min" : "spar-slider-max"]),
            content: part.label, layout: .wrapper(forces: [], blocks: []))
        rendering.attributeTarget = AttributeTarget.none
        return rendering
    }
}

/// The `input[type=range]`.
@MainActor
private func sliderControlRendering(
    _ slider: any SliderProtocol, extraClasses: [String],
    disabledAttribute: [String: PatchBatchBuilder.Value],
    warn: @escaping @MainActor (String) -> Void
) -> ElementRendering {
    let state = slider.sliderState
    let title = slider.sliderTitle
    let attributes: [String: PatchBatchBuilder.Value] = [
        "type": .string("range"), "min": .string(state.minimum), "max": .string(state.maximum),
        "step": .string(state.step), "aria-label": .string(title),
    ]
    return ElementRendering(
        description: ElementDescription(
            kind: "input", classes: ["spar-slider"] + extraClasses,
            attributes: attributes.merging(disabledAttribute) { $1 },
            inputValue: state.value, correctsEdits: true),
        actions: [
            "input": { event in
                guard let text = event.value else { return }
                if !slider.receive(text: text) {
                    // The text itself may be a value the app holds, so it isn't named.
                    warn("Slider \"\(title)\" was sent text that is not a number; ignoring it")
                }
            },
            // The renderer reports where a drag, a key press or an assistive technology's
            // change begins and ends.
            "spar-editing": { event in
                switch event.value {
                case "begin": slider.editingChanged(true)
                case "end": slider.editingChanged(false)
                default: break
                }
            },
        ],
        layout: .fixed(.horizontal), warnings: state.warnings)
}
