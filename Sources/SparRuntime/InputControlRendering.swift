import SparCore
import SparProtocol

/// The structural styles of controls that the graph passes down: settings that change an
/// element's kind, role or children, so a class alone cannot carry them.
struct ControlStyles: Equatable {
    var toggle = ToggleStyle.automatic
    var progress = ProgressViewStyle.automatic
    var picker = PickerStyle.automatic
    var list = ListStyle.automatic
    /// The nearest button style, which only the plain style needs on the button itself: it
    /// inherits the text color around it, which the inherited custom properties of the other
    /// styles can't carry.
    var button = ButtonStyle.automatic
}

/// What one modifier changes in the structural styles; a style it leaves `nil` stays.
struct ControlStyleChange: Equatable {
    var toggle: ToggleStyle?
    var progress: ProgressViewStyle?
    var picker: PickerStyle?
    var list: ListStyle?
    var button: ButtonStyle?

    var isEmpty: Bool {
        toggle == nil && progress == nil && picker == nil && list == nil && button == nil
    }
}

extension ControlStyles {
    /// The styles with a modifier's change applied; the nearest modifier is applied last.
    mutating func apply(_ change: ControlStyleChange) {
        if let toggle = change.toggle { self.toggle = toggle }
        if let progress = change.progress { self.progress = progress }
        if let picker = change.picker { self.picker = picker }
        if let list = change.list { self.list = list }
        if let button = change.button { self.button = button }
    }
}

// MARK: Stepper

private let decreaseGlyph = "\u{2212}"
private let increaseGlyph = "+"

/// A stepper: a group of its title and two buttons.
@MainActor
func stepperRendering(_ stepper: any StepperProtocol, extraClasses: [String]) -> ElementRendering {
    let title = stepper.stepperTitle
    var rendering = ElementRendering(
        description: ElementDescription(
            kind: "div", classes: ["spar-stepper"] + extraClasses,
            attributes: ["role": .string("group"), "aria-label": .string(title)]),
        content: TupleView(
            StepperPart(kind: .title, title: title, isAtBound: false, action: {}),
            StepperPart(
                kind: .decrement, title: title, isAtBound: !stepper.canDecrement,
                action: { stepper.decrement() }),
            StepperPart(
                kind: .increment, title: title, isAtBound: !stepper.canIncrement,
                action: { stepper.increment() })),
        layout: .fixed([]))
    if !stepper.hasUsableStep {
        rendering.warnings.append(
            "Stepper \"\(title)\" has a step that is not positive; its buttons do nothing")
    }
    return rendering
}

@MainActor
func stepperPartRendering(
    _ part: StepperPart, disabledAttribute: [String: PatchBatchBuilder.Value]
) -> ElementRendering {
    switch part.kind {
    case .title:
        return ElementRendering(
            description: ElementDescription(
                kind: "span", classes: ["spar-stepper-title"], text: part.title))
    case .decrement, .increment:
        let isDecrement = part.kind == .decrement
        // A button at its bound is `aria-disabled`, not `disabled`: a focused button that
        // becomes disabled drops its focus in some engines.
        var attributes: [String: PatchBatchBuilder.Value] = [
            "type": .string("button"),
            "aria-label": .string((isDecrement ? "Decrease " : "Increase ") + part.title),
        ]
        if part.isAtBound {
            attributes["aria-disabled"] = .string("true")
        }
        let action = part.action
        let isAtBound = part.isAtBound
        return ElementRendering(
            description: ElementDescription(
                kind: "button", classes: ["spar-stepper-button"],
                attributes: attributes.merging(disabledAttribute) { $1 },
                text: isDecrement ? decreaseGlyph : increaseGlyph),
            actions: ["click": { _ in if !isAtBound { action() } }])
    }
}

// MARK: ProgressView

/// A progress view as a bar or a ring, with its title.
@MainActor
func progressRendering(
    _ progress: ProgressView, style: ProgressViewStyle, extraClasses: [String]
) -> ElementRendering {
    var warnings: [String] = []
    let total = progress.total
    var fraction: Double?
    var shownValue = 0.0
    if let value = progress.value {
        if !(total.isFinite && total > 0) {
            warnings.append(
                "ProgressView total \(total) is not positive; showing it as indeterminate")
        } else if !value.isFinite {
            warnings.append(
                "ProgressView value \(value) is not a number; showing it as indeterminate")
        } else {
            shownValue = min(max(value, 0), total)
            if shownValue != value {
                warnings.append(
                    "ProgressView value \(cssNumber(value)) is outside 0 to \(cssNumber(total)); using \(cssNumber(shownValue))"
                )
            }
            fraction = shownValue / total
        }
    }
    let isDeterminate = fraction != nil
    let isCircular =
        switch style.name {
        case "circular": true
        case "linear": false
        default: !isDeterminate
        }

    var classes = ["spar-progress", isCircular ? "spar-progress-circular" : "spar-progress-linear"]
    if !isDeterminate { classes.append("spar-progress-indeterminate") }
    var attributes: [String: PatchBatchBuilder.Value] = [
        "role": .string("progressbar"),
        "aria-valuemin": .string("0"),
        "aria-valuemax": .string(total.isFinite && total > 0 ? cssNumber(total) : "1"),
    ]
    if let title = progress.title {
        attributes["aria-label"] = .string(title)
    }
    var styles: [String: PatchBatchBuilder.Value] = [:]
    if let fraction {
        attributes["aria-valuenow"] = .string(cssNumber(shownValue))
        // A percentage to two places, which is finer than a pixel on any bar.
        styles["--spar-progress"] = .string(cssNumber((fraction * 10_000).rounded() / 100))
    }

    let title = progress.title.map { ProgressPart(.title, title: $0) }
    let content: any View
    if isCircular {
        if let title {
            content = TupleView(ProgressPart(.circle), title)
        } else {
            content = ProgressPart(.circle)
        }
    } else {
        if let title {
            content = TupleView(title, ProgressPart(.track))
        } else {
            content = ProgressPart(.track)
        }
    }
    return ElementRendering(
        description: ElementDescription(
            kind: "div", classes: classes + extraClasses, attributes: attributes, styles: styles),
        content: content, layout: .fixed(isCircular ? [] : .horizontal), warnings: warnings)
}

@MainActor
func progressPartRendering(_ part: ProgressPart) -> ElementRendering {
    switch part.kind {
    case .title:
        return ElementRendering(
            description: ElementDescription(
                kind: "span", classes: ["spar-progress-title"], text: part.title))
    case .track:
        return ElementRendering(
            description: ElementDescription(kind: "div", classes: ["spar-progress-track"]),
            content: ProgressPart(.fill))
    case .fill:
        return ElementRendering(
            description: ElementDescription(kind: "div", classes: ["spar-progress-fill"]))
    case .circle:
        return ElementRendering(
            description: ElementDescription(
                kind: "svg", classes: ["spar-progress-circle"],
                attributes: ["viewBox": .string("0 0 24 24"), "aria-hidden": .string("true")]),
            content: TupleView(ProgressPart(.circleTrack), ProgressPart(.circleFill)))
    case .circleTrack:
        return ElementRendering(
            description: ElementDescription(
                kind: "svg:circle", classes: ["spar-progress-circle-track"],
                attributes: circleAttributes))
    case .circleFill:
        return ElementRendering(
            description: ElementDescription(
                kind: "svg:circle", classes: ["spar-progress-circle-fill"],
                attributes: circleAttributes.merging(["pathLength": .string("100")]) { $1 }))
    }
}

private let circleAttributes: [String: PatchBatchBuilder.Value] = [
    "cx": .string("12"), "cy": .string("12"), "r": .string("10"),
]
