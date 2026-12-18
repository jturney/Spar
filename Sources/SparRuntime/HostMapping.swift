import SparCore
import SparProtocol

/// How each primitive maps to an element. The CSS for these classes lives with the renderer.
///
/// `extraClasses` are the classes built-in modifiers above the element pass down.
@MainActor
func elementRendering(
    for view: any View, extraClasses: [String], isDisabled: Bool = false,
    focus: Binding<Bool>? = nil, shortcut: KeyboardShortcut? = nil,
    submit: [SubmitAction] = [], platform: RendererPlatform = .apple,
    controlStyles: ControlStyles = ControlStyles(),
    warn: @escaping @MainActor (String) -> Void = { _ in }
) -> ElementRendering? {
    if let toolbar = toolbarRendering(for: view, extraClasses: extraClasses) {
        return toolbar
    }
    if let menu = menuRendering(
        for: view, extraClasses: extraClasses, isDisabled: isDisabled, platform: platform,
        buttonStyle: controlStyles.button)
    {
        return menu
    }
    if let picker = pickerRendering(
        for: view, extraClasses: extraClasses, isDisabled: isDisabled, style: controlStyles.picker)
    {
        return picker
    }
    if let list = listRendering(for: view, extraClasses: extraClasses, style: controlStyles.list) {
        return list
    }
    guard
        var rendering = baseRendering(
            for: view, extraClasses: extraClasses, isDisabled: isDisabled,
            submit: submit, controlStyles: controlStyles, warn: warn)
    else { return nil }
    let focusable =
        view is any ButtonProtocol || view is Toggle || view is TextField
        || view is SecureField || view is TextEditor || isSliderControl(view)
        || isSearchInput(view)
    if focusable, let focus {
        rendering.takesFocus = true
        rendering.description.wantsFocus = focus.wrappedValue
        rendering.actions["focus"] = { _ in focus.wrappedValue = true }
        rendering.actions["blur"] = { _ in focus.wrappedValue = false }
    }
    if view is any ButtonProtocol {
        rendering.shortcut = shortcut
    }
    return rendering
}

/// The element for a primitive, before focus and shortcuts.
@MainActor
private func baseRendering(
    for view: any View, extraClasses: [String], isDisabled: Bool,
    submit: [SubmitAction] = [], controlStyles: ControlStyles = ControlStyles(),
    warn: @escaping @MainActor (String) -> Void = { _ in }
) -> ElementRendering? {
    let disabledAttribute: [String: PatchBatchBuilder.Value] =
        isDisabled ? ["disabled": .bool(true)] : [:]
    if let text = view as? Text {
        return textRendering(text, extraClasses: extraClasses)
    }
    if let run = view as? TextRunElement {
        return textRunRendering(run, isDisabled: isDisabled, extraClasses: extraClasses)
    }
    if let stack = view as? any StackProtocol {
        var description = ElementDescription(
            kind: "div",
            classes: [
                stack.axis == .vertical ? "spar-vstack" : "spar-hstack",
                "spar-align-\(stack.crossAlignment)",
            ] + extraClasses)
        if let spacing = stack.stackSpacing {
            description.styles["gap"] = .string(cssLength(spacing))
        }
        return ElementRendering(
            description: description, content: stack.stackContent, layout: .stack(stack.axis))
    }
    if let zstack = view as? any ZStackProtocol {
        return ElementRendering(
            description: ElementDescription(
                kind: "div",
                classes: ["spar-zstack", "spar-zalign-\(alignmentName(zstack.stackAlignment))"]
                    + extraClasses),
            content: zstack.stackContent, layout: .wrapper(forces: [], blocks: []))
    }
    if let grid = view as? any GridProtocol {
        var description = ElementDescription(
            kind: "div",
            classes: ["spar-grid", "spar-grid-align-\(alignmentName(grid.gridAlignment))"]
                + extraClasses)
        var warnings: [String] = []
        for (name, spacing) in [
            ("column-gap", grid.gridHorizontalSpacing), ("row-gap", grid.gridVerticalSpacing),
        ] {
            guard let spacing else { continue }
            if spacing.isFinite, spacing >= 0 {
                description.styles[name] = .string(cssLength(spacing))
            } else {
                warnings.append(
                    "grid spacing of \(spacing) is not a finite, non-negative length; ignoring it")
            }
        }
        return ElementRendering(
            description: description, content: grid.gridContent,
            layout: .grid(
                GridLayout(
                    alignment: grid.gridAlignment.horizontal,
                    columnAlignments: grid.gridColumnAlignments)),
            warnings: warnings)
    }
    if let row = view as? any GridRowProtocol {
        return ElementRendering(
            description: ElementDescription(kind: "div", classes: ["spar-grid-row"] + extraClasses),
            content: row.rowContent, layout: .gridRow)
    }
    if let layered = view as? any LayeredProtocol {
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-layers"] + extraClasses),
            content: layered.layeredContent, layout: .wrapper(forces: [], blocks: []))
    }
    if let layer = view as? any LayerBoxProtocol {
        let alignment = alignmentName(layer.layerAlignment)
        return ElementRendering(
            description: ElementDescription(
                kind: "div",
                classes: [
                    "spar-layer", layer.layerIsBackground ? "spar-layer-back" : "spar-layer-front",
                    "spar-frame", "spar-frame-\(alignment)",
                ] + extraClasses),
            content: layer.layerContent, layout: .fixed([]))
    }
    if let spacer = view as? Spacer {
        var description = ElementDescription(kind: "div", classes: ["spar-spacer"] + extraClasses)
        if let minLength = spacer.minLength {
            description.styles["--spar-min-length"] = .string(cssLength(minLength))
        }
        return ElementRendering(description: description, layout: .spacer)
    }
    if let split = view as? any SplitViewProtocol {
        return ElementRendering(
            description: ElementDescription(kind: "div", classes: ["spar-split"] + extraClasses),
            content: split.columns, layout: .fixed([.horizontal, .vertical]))
    }
    if let column = view as? any SplitColumnProtocol {
        let role = column.columnRole == .sidebar ? "sidebar" : "detail"
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-split-\(role)"] + extraClasses),
            content: column.columnContent,
            layout: .fixed(column.columnRole == .sidebar ? .vertical : [.horizontal, .vertical]),
            boundsContent: [.horizontal, .vertical])
    }
    if let icon = view as? Icon {
        var attributes: [String: PatchBatchBuilder.Value] = [
            "viewBox": .string("0 0 24 24"), "focusable": .string("false"),
        ]
        if let label = icon.label {
            attributes["role"] = .string("img")
            attributes["aria-label"] = .string(label)
        } else {
            attributes["aria-hidden"] = .string("true")
        }
        return ElementRendering(
            description: ElementDescription(
                kind: "svg",
                classes: ["spar-icon"] + (icon.name.isDirectional ? ["spar-icon-directional"] : [])
                    + extraClasses,
                attributes: attributes),
            content: IconGlyph(icon.name))
    }
    if let glyph = view as? IconGlyph {
        return ElementRendering(
            description: ElementDescription(
                kind: "svg:use", classes: extraClasses,
                attributes: ["href": .string("#spar-icon-\(glyph.name.id)")]))
    }
    if let image = view as? Image {
        return imageRendering(image, extraClasses: extraClasses)
    }
    if let viewer = view as? PDFViewer {
        return pdfRendering(viewer, extraClasses: extraClasses)
    }
    if let part = view as? any LabelPartProtocol {
        let classes =
            [part.isIcon ? "spar-label-icon" : "spar-label-title"]
            + (part.isVisible ? [] : ["spar-visually-hidden"])
        return ElementRendering(
            description: ElementDescription(
                kind: "span", classes: classes + extraClasses,
                attributes: part.isIcon ? ["aria-hidden": .string("true")] : [:]),
            content: part.partContent,
            layout: .wrapper(forces: [], blocks: []))
    }
    if let fits = view as? any ViewThatFitsProtocol {
        var axes = fits.fitAxes
        var warnings: [String] = []
        if axes.isEmpty {
            warnings.append("a ViewThatFits with no axes measures both")
            axes = [.horizontal, .vertical]
        }
        // The page chooses among the children, so which one is shown, and with it what the
        // container is across an axis it doesn't measure, is not known here: the container is
        // flexible where a child is, and always along the axes it measures.
        let names =
            (axes.contains(.horizontal) ? ["horizontal"] : [])
            + (axes.contains(.vertical) ? ["vertical"] : [])
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-fits"] + extraClasses,
                attributes: ["data-spar-fits": .string(names.joined(separator: " "))]),
            content: fits.fitContent,
            layout: .wrapper(forces: fill(of: axes), blocks: []),
            warnings: warnings)
    }
    if let scroll = view as? any ScrollViewProtocol {
        var axes = scroll.scrollAxes
        var warnings: [String] = []
        if axes.isEmpty {
            warnings.append("a ScrollView with no axes scrolls vertically")
            axes = .vertical
        }
        return ElementRendering(
            description: ElementDescription(
                kind: "div",
                classes: ["spar-scroll"] + scrollClasses(axes) + extraClasses,
                attributes: ["tabindex": .string("0")]),
            content: scroll.scrollContent,
            layout: .wrapper(forces: fill(of: axes).union(fill(of: axes).shrinking), blocks: []),
            warnings: warnings)
    }
    if let content = view as? any ScrollContentProtocol {
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-scroll-content"] + extraClasses),
            content: content.contentView,
            layout: .wrapper(forces: [], blocks: fill(of: content.contentAxes)),
            unboundsContent: fill(of: content.contentAxes))
    }
    if view is Divider {
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-divider"] + extraClasses,
                attributes: ["role": .string("separator")]),
            layout: .divider)
    }
    if let box = view as? any MeasuredBoxProtocol {
        let resize = box.resizeAction
        return ElementRendering(
            description: ElementDescription(kind: "div", classes: ["spar-measured"] + extraClasses),
            actions: [
                "resize": { event in
                    if let size = event.size {
                        resize(size)
                    }
                }
            ],
            content: box.measuredContent,
            layout: .fixed([.horizontal, .vertical]),
            boundsContent: [.horizontal, .vertical])
    }
    if let slot = view as? ExtensionSlot {
        let onStatus = slot.onStatus
        let onEvent = slot.onEvent
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-extension"] + extraClasses,
                attributes: [
                    "data-spar-extension": .string(slot.element),
                    "data-spar-input": .string(slot.input),
                ]),
            actions: [
                "spar-extension-status": { event in onStatus(event.value ?? "") },
                "spar-extension-event": { event in onEvent(event.value ?? "") },
            ],
            layout: .fixed([.horizontal, .vertical]))
    }
    if let anchor = view as? any PopoverAnchorProtocol {
        // `display: contents`, so the content takes the view's place in its stack.
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-popover-anchor"] + extraClasses),
            content: anchor.anchorParts,
            layout: .wrapper(forces: [], blocks: []))
    }
    if let popover = view as? any PopoverElementProtocol {
        let dismiss = popover.dismissAction
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-popover"] + extraClasses,
                attributes: [
                    "popover": .string("auto"),
                    "role": .string("dialog"),
                    "tabindex": .string("-1"),
                    "data-spar-edge": .string(popover.popoverSide),
                ]),
            actions: ["spar-dismiss": { _ in dismiss() }],
            content: popover.popoverContent,
            layout: .fixed([]),
            boundsContent: [.horizontal, .vertical])
    }
    if view is PopoverArrow {
        return ElementRendering(
            description: ElementDescription(
                kind: "div", classes: ["spar-popover-arrow"] + extraClasses,
                attributes: ["aria-hidden": .string("true")]),
            layout: .fixed([]))
    }
    if let dialog = view as? any PresentationDialogProtocol {
        let cancel = dialog.cancelAction
        var attributes: [String: PatchBatchBuilder.Value] = [:]
        if dialog.dialogKind == .alert {
            attributes["role"] = .string("alertdialog")
        }
        if let label = dialog.dialogLabel {
            attributes["aria-label"] = .string(label)
        }
        return ElementRendering(
            description: ElementDescription(
                kind: "dialog",
                classes: [dialog.dialogKind == .sheet ? "spar-sheet" : "spar-alert"]
                    + extraClasses,
                attributes: attributes),
            actions: ["cancel": { _ in cancel() }],
            content: dialog.dialogContent,
            layout: .fixed([]),
            boundsContent: [.horizontal, .vertical])
    }
    if let disclosure = view as? any DisclosureButtonProtocol {
        let action = disclosure.buttonAction
        return ElementRendering(
            description: ElementDescription(
                kind: "button", classes: ["spar-disclosure-button"] + extraClasses,
                attributes: [
                    "type": .string("button"),
                    "aria-expanded": .string(disclosure.isExpanded.wrappedValue ? "true" : "false"),
                ].merging(disabledAttribute) { $1 }),
            actions: ["click": { _ in action() }],
            content: disclosure.labelView,
            layout: .wrapper(forces: [], blocks: .compressesHorizontally))
    }
    if let link = view as? any LinkProtocol {
        return linkRendering(link, isDisabled: isDisabled, extraClasses: extraClasses)
    }
    if let button = view as? any ButtonProtocol {
        let action = button.buttonAction
        var attributes: [String: PatchBatchBuilder.Value] = ["type": .string("button")]
        if button.isDefaultButton {
            attributes["autofocus"] = .bool(true)
        }
        let roleClasses =
            switch button.buttonRole {
            case .cancel: ["spar-button-cancel"]
            case .destructive: ["spar-button-destructive"]
            case nil: [String]()
            }
        let styleClasses = controlStyles.button == .plain ? ["spar-button-plain"] : []
        return ElementRendering(
            description: ElementDescription(
                kind: "button",
                classes: ["spar-button"] + roleClasses + styleClasses + extraClasses,
                attributes: attributes.merging(disabledAttribute) { $1 }),
            actions: ["click": { _ in action() }],
            content: button.labelView,
            layout: .wrapper(forces: [], blocks: .compressesHorizontally))
    }
    if let toggle = view as? Toggle {
        let isOn = toggle.isOn
        let isCheckbox = controlStyles.toggle == .checkbox
        return ElementRendering(
            description: ElementDescription(
                kind: "button",
                classes: ["spar-toggle"] + (isCheckbox ? ["spar-toggle-checkbox"] : [])
                    + extraClasses,
                attributes: [
                    "type": .string("button"),
                    "role": .string(isCheckbox ? "checkbox" : "switch"),
                    "aria-checked": .string(isOn.wrappedValue ? "true" : "false"),
                ].merging(disabledAttribute) { $1 },
                text: toggle.title),
            actions: ["click": { _ in isOn.wrappedValue.toggle() }])
    }
    if let stepper = view as? any StepperProtocol {
        return stepperRendering(stepper, extraClasses: extraClasses)
    }
    if let part = view as? StepperPart {
        return stepperPartRendering(part, disabledAttribute: disabledAttribute)
    }
    if let progress = view as? ProgressView {
        return progressRendering(
            progress, style: controlStyles.progress, extraClasses: extraClasses)
    }
    if let part = view as? ProgressPart {
        return progressPartRendering(part)
    }
    if let slider = view as? any SliderProtocol {
        return sliderRendering(
            slider, extraClasses: extraClasses, disabledAttribute: disabledAttribute, warn: warn)
    }
    if let part = view as? SliderPart {
        return sliderPartRendering(
            part, disabledAttribute: disabledAttribute, warn: warn)
    }
    if let field = view as? TextField {
        let text = field.text
        var actions: [String: EventAction] = [
            "input": { event in
                if let value = event.value {
                    text.wrappedValue = value
                }
            }
        ]
        actions["spar-submit"] = submitHandler(submit, for: .text)
        return ElementRendering(
            description: ElementDescription(
                kind: "input", classes: ["spar-textfield"] + extraClasses,
                // The prompt is also the accessible name: a placeholder alone disappears once
                // the user types, and assistive technology treats it only as a fallback.
                attributes: [
                    "type": .string("text"), "placeholder": .string(field.prompt),
                    "aria-label": .string(field.prompt),
                    "autocomplete": .string(field.contentType.autocomplete),
                ].merging(disabledAttribute) { $1 },
                inputValue: text.wrappedValue),
            actions: actions,
            layout: .fixed(.horizontal))
    }
    if let field = view as? SearchField {
        return searchFieldRendering(field, extraClasses: extraClasses)
    }
    if let part = view as? SearchFieldPart {
        return searchFieldPartRendering(
            part, disabledAttribute: disabledAttribute, submit: submit)
    }
    if let field = view as? SecureField {
        return secureFieldRendering(
            field, extraClasses: extraClasses, disabledAttribute: disabledAttribute, submit: submit)
    }
    if let editor = view as? TextEditor {
        return textEditorRendering(
            editor, extraClasses: extraClasses, disabledAttribute: disabledAttribute)
    }
    return nil
}

/// The wrapping element of a layout modifier, or `nil` for any other modifier.
///
/// An inactive conditional layout modifier keeps its element, with no sizes, so its content
/// keeps its place; such an element has no effect on layout.
@MainActor
func layoutRendering(
    for modifier: any ViewModifier, isActive: Bool, content: any View, extraClasses: [String],
    warn: (String) -> Void
) -> ElementRendering? {
    if let padding = modifier as? PaddingModifier {
        var description = ElementDescription(kind: "div", classes: ["spar-padding"] + extraClasses)
        var length: PatchBatchBuilder.Value = .string("var(--spar-space-4)")
        var isValid = true
        if let points = padding.length {
            if points.isFinite, points >= 0 {
                length = .string(cssLength(points))
            } else {
                warn("padding of \(points) is not a finite, non-negative length; ignoring it")
                isValid = false
            }
        }
        if isActive, isValid {
            for (edge, property) in paddingProperties where padding.edges.contains(edge) {
                description.styles[property] = length
            }
        }
        return ElementRendering(
            description: description, content: content, layout: .wrapper(forces: [], blocks: []))
    }
    if let frame = modifier as? FrameModifier {
        let alignment = isActive ? frame.alignment : .center
        var description = ElementDescription(
            kind: "div",
            classes: ["spar-frame", "spar-frame-\(alignmentName(alignment))"] + extraClasses)
        var forces: Fill = []
        var blocks: Fill = []
        var bounds: Fill = []
        if isActive {
            for axis in [FrameAxis.horizontal, .vertical] {
                let constraint = axis.constraint(of: frame)
                guard let valid = validated(constraint, axis: axis, warn: warn) else { continue }
                if let size = valid.size {
                    description.styles[axis.property("")] = .string(cssLength(size))
                    blocks.insert(axis.fill)
                    bounds.insert(axis.fill)
                    if axis == .horizontal { blocks.insert(.compressesHorizontally) }
                    if axis == .horizontal { description.classes.append("spar-sized-h") }
                }
                if let minimum = valid.minimum {
                    description.styles[axis.property("min-")] = .string(cssLength(minimum))
                }
                if let maximum = valid.maximum {
                    forces.insert(axis.fill)
                    if maximum.isFinite {
                        bounds.insert(axis.fill)
                        description.styles[axis.property("max-")] = .string(cssLength(maximum))
                        description.classes.append(
                            axis == .horizontal ? "spar-capped-h" : "spar-capped-v")
                    }
                }
            }
        }
        var rendering = ElementRendering(
            description: description, content: content,
            layout: .wrapper(forces: forces, blocks: blocks), boundsContent: bounds)
        if isActive, let image = content as? Image {
            rendering.warnings += imageOverflowWarnings(of: image, in: frame)
        }
        return rendering
    }
    if let fixed = modifier as? FixedSizeModifier {
        var description = ElementDescription(
            kind: "div", classes: ["spar-fixed-size"] + extraClasses)
        var blocks: Fill = []
        if isActive {
            if fixed.horizontal {
                description.classes.append("spar-fixed-h")
                blocks.formUnion([.horizontal, .compressesHorizontally])
            }
            if fixed.vertical {
                description.classes.append("spar-fixed-v")
                blocks.insert(.vertical)
            }
        }
        return ElementRendering(
            description: description, content: content,
            layout: .wrapper(forces: [], blocks: blocks))
    }
    return nil
}

private let paddingProperties: [(Edge, String)] = [
    (.top, "padding-block-start"), (.leading, "padding-inline-start"),
    (.bottom, "padding-block-end"), (.trailing, "padding-inline-end"),
]

/// The name of an alignment as a class suffix: `top-leading`, `center`, `bottom`, ....
private func alignmentName(_ alignment: Alignment) -> String {
    let vertical =
        switch alignment.vertical {
        case .top: "top"
        case .center: ""
        case .bottom: "bottom"
        }
    let horizontal =
        switch alignment.horizontal {
        case .leading: "leading"
        case .center: ""
        case .trailing: "trailing"
        }
    let parts = [vertical, horizontal].filter { !$0.isEmpty }
    return parts.isEmpty ? "center" : parts.joined(separator: "-")
}

@MainActor
private enum FrameAxis {
    case horizontal, vertical

    var fill: Fill { self == .horizontal ? .horizontal : .vertical }

    func property(_ prefix: String) -> String {
        prefix + (self == .horizontal ? "width" : "height")
    }

    func constraint(of frame: FrameModifier) -> FrameConstraint {
        switch self {
        case .horizontal:
            FrameConstraint(size: frame.width, minimum: frame.minWidth, maximum: frame.maxWidth)
        case .vertical:
            FrameConstraint(size: frame.height, minimum: frame.minHeight, maximum: frame.maxHeight)
        }
    }
}

private struct FrameConstraint {
    var size: Double?
    var minimum: Double?
    var maximum: Double?
}

/// The constraint for one axis, or `nil`, with a warning, when it can't be met: a size or
/// minimum that isn't finite and non-negative, a maximum that is negative or NaN, or a
/// minimum above the maximum.
private func validated(
    _ constraint: FrameConstraint, axis: FrameAxis, warn: (String) -> Void
) -> FrameConstraint? {
    let name = axis == .horizontal ? "width" : "height"
    for (label, value) in [(name, constraint.size), ("minimum \(name)", constraint.minimum)] {
        if let value, !(value.isFinite && value >= 0) {
            warn(
                "frame \(label) of \(value) is not a finite, non-negative length; ignoring the \(name)"
            )
            return nil
        }
    }
    if let maximum = constraint.maximum, !(maximum >= 0) {
        warn(
            "frame maximum \(name) of \(maximum) is negative or not a number; ignoring the \(name)")
        return nil
    }
    if let minimum = constraint.minimum, let maximum = constraint.maximum, minimum > maximum {
        warn(
            "frame minimum \(name) \(minimum) is above its maximum \(maximum); ignoring the \(name)"
        )
        return nil
    }
    return constraint
}

/// What a built-in modifier adds to the elements below it.
///
/// Classes, styles, attributes and actions are all applied to the first elements below the
/// modifier and used up there, like the classes alone were before. Attributes and actions need
/// content that renders one element.
struct ModifierEffect {
    var classes: [String] = []
    var styles: [String: PatchBatchBuilder.Value] = [:]
    var attributes: [String: PatchBatchBuilder.Value] = [:]
    /// Handlers for events of the element, by event name, which run beside any handler the
    /// element has for the same event.
    var actions: [String: EventAction] = [:]
    /// Structural styles of controls, which travel down the graph rather than onto an element.
    var controlStyles = ControlStyleChange()
    /// Problems with the modifier itself, which the graph reports once each.
    var warnings: [String] = []

    var isEmpty: Bool {
        classes.isEmpty && styles.isEmpty && attributes.isEmpty && actions.isEmpty
            && controlStyles.isEmpty
    }

    /// Whether the effect needs content that renders one element.
    var needsOneElement: Bool { !attributes.isEmpty || !actions.isEmpty }
}

/// The effect of a built-in modifier, or `nil` if it is not one the runtime knows.
@MainActor
func effect(for modifier: any ViewModifier) -> ModifierEffect? {
    if let screen = modifier as? NavigationScreenModifier {
        return ModifierEffect(classes: screen.isHidden ? ["spar-screen-hidden"] : [])
    }
    if modifier is KeyboardShortcutModifier {
        // Shortcuts in the page come with keyboard handling; menus read them directly.
        return ModifierEffect()
    }
    if let style = modifier as? ButtonStyleModifier {
        // Sets custom properties the buttons inside inherit, so the nearest style wins.
        // The plain style also goes through the graph's context, so the button names it itself.
        return ModifierEffect(
            classes: style.style.name.isEmpty ? [] : ["spar-button-style-\(style.style.name)"],
            controlStyles: ControlStyleChange(button: style.style))
    }
    if let style = modifier as? ToggleStyleModifier {
        // The element's structure changes, so the style goes through the graph's context.
        return ModifierEffect(controlStyles: ControlStyleChange(toggle: style.style))
    }
    if let style = modifier as? PickerStyleModifier {
        return ModifierEffect(controlStyles: ControlStyleChange(picker: style.style))
    }
    if let style = modifier as? ListStyleModifier {
        return ModifierEffect(controlStyles: ControlStyleChange(list: style.style))
    }
    if let style = modifier as? ProgressViewStyleModifier {
        return ModifierEffect(controlStyles: ControlStyleChange(progress: style.style))
    }
    if let size = modifier as? ControlSizeModifier {
        return ModifierEffect(classes: ["spar-control-size-\(size.size.name)"])
    }
    if modifier is LabelsHiddenModifier {
        return ModifierEffect(classes: ["spar-labels-hidden"])
    }
    if let font = modifier as? FontModifier {
        return ModifierEffect(classes: font.font.map(fontClasses) ?? [])
    }
    if modifier is GroupBoxSurfaceModifier {
        return ModifierEffect(classes: ["spar-groupbox"])
    }
    if let span = modifier as? GridCellColumnsModifier {
        guard span.count >= 1 else {
            return ModifierEffect(
                warnings: ["gridCellColumns \(span.count) is less than 1; ignoring it"])
        }
        return ModifierEffect(styles: ["grid-column-end": .string("span \(span.count)")])
    }
    if let background = modifier as? BackgroundStyleModifier {
        return ModifierEffect(classes: ["spar-bg-\(background.style.name.rawValue)"])
    }
    if let section = modifier as? SectionModifier {
        return ModifierEffect(
            classes: ["spar-section"],
            attributes: section.title.map { ["aria-label": .string($0)] } ?? [:])
    }
    if modifier is ToolbarFrameModifier {
        return ModifierEffect(classes: ["spar-toolbar-frame"])
    }
    if let tap = modifier as? TapGestureModifier {
        return tapEffect(tap)
    }
    if let foreground = modifier as? ForegroundStyleModifier {
        return ModifierEffect(classes: [foregroundClass(foreground.style)])
    }
    if let opacity = modifier as? OpacityModifier {
        return opacityEffect(opacity.value)
    }
    if let radius = modifier as? CornerRadiusModifier {
        return ModifierEffect(classes: ["spar-radius-\(radius.radius.name.rawValue)"])
    }
    if let clip = modifier as? ClipShapeModifier {
        return ModifierEffect(classes: [clipClass(clip.shape)])
    }
    if let border = modifier as? BorderModifier {
        return ModifierEffect(classes: ["spar-border-\(border.style.name.rawValue)"])
    }
    if let tint = modifier as? TintModifier {
        return ModifierEffect(classes: ["spar-tint-\(tint.style.name.rawValue)"])
    }
    if let limit = modifier as? LineLimitModifier {
        return lineLimitEffect(limit.limit)
    }
    if let alignment = modifier as? TextAlignmentModifier {
        return ModifierEffect(classes: ["spar-text-align-\(alignment.alignment)"])
    }
    if let label = modifier as? AccessibilityLabelModifier {
        return ModifierEffect(attributes: ["aria-label": .string(label.label)])
    }
    if let hint = modifier as? AccessibilityHintModifier {
        return ModifierEffect(attributes: ["aria-description": .string(hint.hint)])
    }
    if let value = modifier as? AccessibilityValueModifier {
        return ModifierEffect(attributes: ["aria-valuetext": .string(value.value)])
    }
    if let hidden = modifier as? AccessibilityHiddenModifier {
        return ModifierEffect(attributes: hidden.isHidden ? ["aria-hidden": .string("true")] : [:])
    }
    if let help = modifier as? HelpModifier {
        return ModifierEffect(attributes: ["data-spar-help": .string(help.text)])
    }
    if let hover = modifier as? HoverEffectModifier {
        switch hover.effect {
        case .automatic, .highlight: return ModifierEffect(classes: ["spar-hover-highlight"])
        case .lift: return ModifierEffect(classes: ["spar-hover-lift"])
        }
    }
    return nil
}

private func scrollClasses(_ axes: Axis.Set) -> [String] {
    (axes.contains(.horizontal) ? ["spar-scroll-x"] : [])
        + (axes.contains(.vertical) ? ["spar-scroll-y"] : [])
}

/// The layout axes a set of scroll axes makes a scroll view flexible along.
private func fill(of axes: Axis.Set) -> Fill {
    var fill: Fill = []
    if axes.contains(.horizontal) { fill.insert(.horizontal) }
    if axes.contains(.vertical) { fill.insert(.vertical) }
    return fill
}

private func clipClass(_ shape: ClipShape) -> String {
    switch shape.name {
    case .rect(let radius): radius == .none ? "spar-clip" : "spar-radius-\(radius.rawValue)"
    case .circle: "spar-clip-circle"
    case .capsule: "spar-radius-full"
    }
}

private func opacityEffect(_ requested: Double) -> ModifierEffect {
    var effect = ModifierEffect()
    guard requested.isFinite else {
        effect.warnings.append("opacity \(requested) is not a number; ignoring it")
        return effect
    }
    let value = min(max(requested, 0), 1)
    if value != requested {
        effect.warnings.append("opacity \(requested) is outside 0 to 1; using \(value)")
    }
    effect.styles["opacity"] = .string(cssNumber(value))
    return effect
}

/// A line limit: classes that tell the stylesheet how the text below is cut, and the limit itself.
///
/// `nil` has a class of its own so that it undoes a limit further out; a limit that is not
/// positive does nothing.
private func lineLimitEffect(_ limit: Int?) -> ModifierEffect {
    var effect = ModifierEffect()
    guard let limit else {
        effect.classes = ["spar-line-unlimited"]
        return effect
    }
    guard limit > 0 else {
        effect.warnings.append("lineLimit \(limit) is not positive; ignoring it")
        return effect
    }
    effect.classes =
        limit == 1 ? ["spar-line-limited", "spar-line-limit-one"] : ["spar-line-limited"]
    effect.styles["--spar-line-limit"] = .string("\(limit)")
    return effect
}

/// A number without a trailing `.0` for whole numbers.
func cssNumber(_ value: Double) -> String {
    value.rounded() == value ? "\(Int64(value))" : "\(value)"
}

/// The style names a built-in modifier may send. A style carries a value, which a class cannot,
/// so the names are kept to a short list and the values to unitless numbers and design tokens:
/// the tokens-only rule that the stylesheets obey also holds for what the runtime sends.
let modifierStyleNames: Set<String> = ["opacity", "--spar-line-limit", "grid-column-end"]

/// Whether a built-in modifier may send `value` for the style `name`: the name is on the list
/// and the value is a unitless number or a `var(--spar-...)` token, or for `grid-column-end`
/// `span` and a count.
func isAllowedModifierStyle(name: String, value: PatchBatchBuilder.Value) -> Bool {
    guard modifierStyleNames.contains(name), case .string(let text) = value else { return false }
    if name == "grid-column-end" {
        let parts = text.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "span", let count = Int(parts[1]) else { return false }
        return count >= 1
    }
    if Double(text) != nil { return true }
    return text.hasPrefix("var(--spar-") && text.hasSuffix(")") && !text.dropFirst(4).contains("(")
}

/// The attributes a built-in modifier may send.
let modifierAttributeNames: Set<String> = [
    "aria-label", "aria-description", "aria-valuetext", "aria-hidden",
    "data-spar-help", "data-spar-drag", "data-spar-drop",
]

/// The roles on which `aria-valuetext` is meaningful.
private let valueRoles: Set<String> = ["slider", "progressbar", "meter", "spinbutton", "scrollbar"]

/// Whether an element takes keyboard focus on its own.
private func isFocusable(_ description: ElementDescription) -> Bool {
    switch description.kind {
    case "button", "input", "textarea", "select", "a": return true
    default: break
    }
    if description.classes.contains("spar-scroll") { return true }
    if case .string(let index)? = description.attributes["tabindex"], let value = Int(index) {
        return value >= 0
    }
    return false
}

/// The role an element has with no `role` attribute, for the elements whose role a value
/// modifier needs to know.
private func implicitRole(of description: ElementDescription) -> String? {
    if description.kind == "input", case .string("range")? = description.attributes["type"] {
        return "slider"
    }
    return nil
}

/// The role the label modifier adds to an element, for taking it off again.
func addedLabelRole(for description: ElementDescription) -> String? {
    labelRole(for: description)
}

/// The role `aria-label` needs on an element that has none that takes a name.
private func labelRole(for description: ElementDescription) -> String? {
    switch description.kind {
    case "span" where description.classes.contains("spar-text"): return "img"
    case "svg", "img": return "img"
    case "div":
        return description.classes.contains("spar-scroll") ? "region" : "group"
    default: return nil
    }
}

/// The rendering with the styles and attributes the modifiers above it set.
///
/// An explicit modifier wins over what the primitive sets itself. Problems are returned for the
/// graph to report.
func applyingModifierEffects(
    to rendering: ElementRendering, styles: [String: PatchBatchBuilder.Value],
    attributes: [String: PatchBatchBuilder.Value]
) -> (rendering: ElementRendering, warnings: [String]) {
    guard !styles.isEmpty || !attributes.isEmpty else { return (rendering, []) }
    var rendering = rendering
    var warnings: [String] = []
    for (name, value) in styles.sorted(by: { $0.key < $1.key }) {
        if isAllowedModifierStyle(name: name, value: value) {
            rendering.description.styles[name] = value
        } else {
            warnings.append("a modifier sent the style \(name), which is not allowed; ignoring it")
        }
    }
    for (name, value) in attributes.sorted(by: { $0.key < $1.key }) {
        switch name {
        case "aria-valuetext":
            let role: String?
            if case .string(let text)? = rendering.description.attributes["role"] {
                role = text
            } else {
                role = implicitRole(of: rendering.description)
            }
            let isFocusableSeparator =
                role == "separator" && isFocusable(rendering.description)
            guard let role, valueRoles.contains(role) || isFocusableSeparator else {
                warnings.append(
                    "accessibilityValue applies to a slider, progress bar, meter or stepper; ignoring it on a \(rendering.description.kind)"
                )
                continue
            }
        case "aria-hidden":
            if isFocusable(rendering.description) {
                warnings.append(
                    "accessibilityHidden on a \(rendering.description.kind) that takes focus hides it from assistive technology but not from the keyboard"
                )
            }
        case "data-spar-help":
            // The tooltip text is also the description, unless an accessibility hint on the same
            // element gives one, whichever of the two modifiers is further out.
            if attributes["aria-description"] == nil {
                rendering.description.attributes["aria-description"] = value
            }
        case "aria-label":
            if rendering.description.attributes["role"] == nil,
                let role = labelRole(for: rendering.description)
            {
                rendering.description.attributes["role"] = .string(role)
            }
        default:
            break
        }
        rendering.description.attributes[name] = value
    }
    return (rendering, warnings)
}

/// The modifiers a shortcut means on a platform. `.command` is the platform's primary modifier:
/// ⌘ on Apple's, Ctrl on the others, where a shortcut with both `.command` and `.control` adds
/// Shift instead, so it stays apart from the one with Ctrl alone.
package func resolvedModifiers(
    _ modifiers: EventModifiers, on platform: RendererPlatform
) -> EventModifiers {
    guard platform == .other, modifiers.contains(.command) else { return modifiers }
    var resolved = modifiers
    resolved.remove(.command)
    if modifiers.contains(.control) {
        resolved.insert(.shift)
    }
    resolved.insert(.control)
    return resolved
}

/// The name of a shortcut on a platform, as the renderer names a key combination: the modifiers
/// in the order alt, ctrl, meta, shift, then the key, joined with `+`.
package func shortcutName(_ shortcut: KeyboardShortcut, on platform: RendererPlatform) -> String {
    let modifiers = resolvedModifiers(shortcut.modifiers, on: platform)
    var parts: [String] = []
    if modifiers.contains(.option) { parts.append("alt") }
    if modifiers.contains(.control) { parts.append("ctrl") }
    if modifiers.contains(.command) { parts.append("meta") }
    if modifiers.contains(.shift) { parts.append("shift") }
    let key: String =
        switch shortcut.key.character {
        case "\r": "enter"
        case "\u{1B}": "escape"
        case "\u{08}": "backspace"
        case "\u{F700}": "arrowup"
        case "\u{F701}": "arrowdown"
        case "\u{F702}": "arrowleft"
        case "\u{F703}": "arrowright"
        case " ": "space"
        case let character: String(character).lowercased()
        }
    parts.append(key)
    return parts.joined(separator: "+")
}

/// The name of a key combination from a `keydown` event's `key` and `mods`.
package func shortcutName(key: String, mods: [String]) -> String {
    let order = ["alt", "ctrl", "meta", "shift"]
    let held = order.filter { mods.contains($0) }
    return (held + [key == " " ? "space" : key.lowercased()]).joined(separator: "+")
}

/// A length in CSS pixels, without a trailing `.0` for whole numbers.
func cssLength(_ points: Double) -> String {
    if points.rounded() == points, abs(points) < 1e15 {
        return "\(Int64(points))px"
    }
    return "\(points)px"
}

/// `largeTitle` to `large-title`.
func kebabCase(_ name: String) -> String {
    var result = ""
    for character in name {
        if character.isUppercase {
            result += "-" + character.lowercased()
        } else {
            result.append(character)
        }
    }
    return result
}

/// The element for a plugin's primitive: its custom element, with what it describes.
@MainActor
func pluginRendering(for element: any PluginElement, extraClasses: [String]) -> ElementRendering {
    var described = PluginElementDescription()
    element.describe(into: &described)
    var attributes: [String: PatchBatchBuilder.Value] = [:]
    for (name, value) in described.attributes {
        attributes[name] = patchValue(value)
    }
    for (name, value) in described.properties {
        attributes[".\(name)"] = patchValue(value)
    }
    var actions: [String: EventAction] = [:]
    for (kind, action) in described.actions {
        actions[kind] = { event in action(PluginEvent(kind: event.kind, value: event.value)) }
    }
    var fill: Fill = []
    if described.fillsWidth {
        fill.insert(.horizontal)
    }
    if described.fillsHeight {
        fill.insert(.vertical)
    }
    return ElementRendering(
        description: ElementDescription(
            kind: element.elementKind, classes: extraClasses, attributes: attributes),
        actions: actions, content: described.content, layout: .fixed(fill))
}

private func patchValue(_ value: PluginValue) -> PatchBatchBuilder.Value {
    switch value {
    case .null: .null
    case .bool(let flag): .bool(flag)
    case .int(let number): .int(Int64(number))
    case .double(let number): .float(number)
    case .string(let text): .string(text)
    }
}

// MARK: Image

/// The picture's size in CSS pixels, from its header and `scale`, or `nil` when either is
/// unusable.
@MainActor private func imagePixelSize(_ image: Image, scale: Double? = nil) -> (
    width: Int, height: Int
)? {
    let scale = scale ?? image.scale
    // An asset's size is what its host read from the file's header.
    let header =
        if let asset = image.asset {
            ImageAssetCatalog.lookup?(asset)?.size
        } else {
            image.type.headerSize(of: image.data)
        }
    guard scale.isFinite, scale > 0, let size = header else { return nil }
    return (
        max(1, Int((Double(size.width) / scale).rounded())),
        max(1, Int((Double(size.height) / scale).rounded()))
    )
}

/// The warning for a fixed-size image in a frame smaller than it, which overflows the frame.
@MainActor private func imageOverflowWarnings(of image: Image, in frame: FrameModifier) -> [String]
{
    guard !image.isResizable, let size = imagePixelSize(image) else { return [] }
    let tooNarrow = frame.width.map { $0 < Double(size.width) } ?? false
    let tooShort = frame.height.map { $0 < Double(size.height) } ?? false
    guard tooNarrow || tooShort else { return [] }
    return [
        "a \(size.width) by \(size.height) image in a smaller frame overflows it; call resizable() on the image to fit it to the frame"
    ]
}

/// The `img` for an image: the bytes as a `data:` URL, or an asset's relative path; the size from
/// the header so nothing shifts while it decodes; and the accessible name or the declaration of
/// decoration.
@MainActor private func imageRendering(_ image: Image, extraClasses: [String]) -> ElementRendering {
    var warnings: [String] = []
    var classes = ["spar-image"]
    var attributes: [String: PatchBatchBuilder.Value] = [
        "decoding": .string("async"),
        "draggable": .string("false"),
    ]
    if let asset = image.asset {
        if !AssetName.isPlain(asset) || ImageType(fileName: asset) == nil {
            warnings.append(
                "the Image asset name \(String(reflecting: asset)) is not a plain file name with an image extension (png, jpg, jpeg, gif, webp, avif or svg); nothing is drawn"
            )
        } else {
            attributes["src"] = .string(AssetName.path(of: asset))
            if let lookup = ImageAssetCatalog.lookup, lookup(asset) == nil {
                warnings.append("the app's Assets folder has no \(asset)")
            }
        }
    } else {
        attributes["src"] = .string(
            "data:\(image.type.mimeType);base64,\(image.data.base64EncodedString())")
    }
    var styles: [String: PatchBatchBuilder.Value] = [:]

    if let label = image.label, !label.allSatisfy(\.isWhitespace) {
        attributes["alt"] = .string(label)
    } else {
        if image.label != nil {
            warnings.append(
                image.asset == nil
                    ? "an Image has an empty label; use Image(decorative:type:) for an image that only decorates"
                    : "an Image has an empty label; use Image(decorative:) for an image that only decorates"
            )
        }
        attributes["alt"] = .string("")
        attributes["role"] = .string("presentation")
    }

    if image.data.count > Image.sizeWarningThreshold {
        let kibibytes = (image.data.count + 1023) / 1024
        warnings.append(
            "an Image of \(kibibytes) KiB is sent as a data: URL, which stays in the page's strings for the session and counts against a server's 8 MiB replay window; keep images over \(Image.sizeWarningThreshold / 1024) KiB out of the view tree"
        )
    }

    var scale = image.scale
    if !(scale.isFinite && scale > 0) {
        warnings.append("an Image scale of \(scale) is not a positive number; using 1")
        scale = 1
    }
    if let size = imagePixelSize(image, scale: scale) {
        attributes["width"] = .string("\(size.width)")
        attributes["height"] = .string("\(size.height)")
    }

    var fill: Fill = []
    if image.isResizable {
        classes.append("spar-image-resizable")
        fill = [.horizontal, .vertical]
        if let ratio = image.aspectRatio {
            if ratio.isFinite, ratio > 0 {
                styles["--spar-image-ratio"] = .string(cssNumber(ratio))
                classes.append("spar-image-ratio")
                fill = .horizontal
            } else {
                warnings.append(
                    "an Image aspect ratio of \(ratio) is not a positive, finite number; ignoring it"
                )
            }
        }
        switch image.contentMode {
        case .fit?: classes.append("spar-image-fit")
        case .fill?: classes.append("spar-image-fill")
        case nil: break
        }
    }
    return ElementRendering(
        description: ElementDescription(
            kind: "img", classes: classes + extraClasses, attributes: attributes, styles: styles),
        layout: .fixed(fill), warnings: warnings)
}

/// A PDF viewer: an element the page draws a frame in, marked with `data-spar-pdf`, whose value
/// is the page to open at, or empty. The bytes follow as `loadPDF` calls ("PDF viewers" in
/// `docs/protocol.md`). It takes all the space it is offered.
@MainActor private func pdfRendering(_ viewer: PDFViewer, extraClasses: [String])
    -> ElementRendering
{
    var warnings: [String] = []
    var page = ""
    if let number = viewer.page {
        if number >= 1 {
            page = String(number)
        } else {
            warnings.append(
                "a PDFViewer page of \(number) is not a page number; opening at the first")
        }
    }
    var description = ElementDescription(
        kind: "div", classes: ["spar-pdf"] + extraClasses,
        attributes: ["data-spar-pdf": .string(page)])
    description.pdf = PDFContent(viewer.source, onFailure: viewer.onFailure)
    return ElementRendering(
        description: description, layout: .fixed([.horizontal, .vertical]), warnings: warnings)
}

/// A tap: the element names the counts it listens for in `data-spar-tap`, and the page sends
/// `spar-tap` with the click count of a tap that is one of them ("Taps" in `docs/protocol.md`).
/// Two taps on one element share the attribute and each hears its own count.
@MainActor private func tapEffect(_ tap: TapGestureModifier) -> ModifierEffect {
    guard tap.count >= 1 else {
        return ModifierEffect(warnings: [
            "onTapGesture count \(tap.count) is less than 1; ignoring it"
        ])
    }
    let count = String(tap.count)
    let action = tap.action
    return ModifierEffect(
        attributes: [tapAttribute: .string(count)],
        actions: [
            "spar-tap": { payload in
                if payload.value == count {
                    action()
                }
            }
        ])
}

/// The attribute that marks a tappable element with the click counts it listens for.
let tapAttribute = "data-spar-tap"

/// The classes that set a font: its style, then its figures, weight, italics and family.
func fontClasses(_ font: Font) -> [String] {
    ["spar-font-\(kebabCase(font.style.rawValue))"]
        + (font.monospacedDigits ? ["spar-tabular-nums"] : [])
        + (font.weight.map { ["spar-font-weight-\($0.name)"] } ?? [])
        + (font.isItalic ? ["spar-font-italic"] : [])
        + (font.isMonospaced ? ["spar-font-mono"] : [])
}

/// The class that sets a text color.
func foregroundClass(_ style: ForegroundStyle) -> String {
    "spar-foreground-\(style.name.rawValue)"
}

/// A Text: one `span.spar-text`. A font or color every run shares is on it, named in the order
/// the view modifiers they stand for would name them, so a Text of one plain run renders as it
/// always has. With more than one run, or a run with a style or a link of its own, the span holds
/// an element per run instead of its text.
@MainActor
private func textRendering(_ text: Text, extraClasses: [String]) -> ElementRendering {
    let runs = text.runs
    let first = runs.first ?? TextRun(content: "")
    let keepsWhiteSpace = keepsWhiteSpace(text.content)
    let extraClasses = keepsWhiteSpace ? extraClasses + ["spar-text-pre"] : extraClasses
    let sharedFont = runs.allSatisfy { $0.font == first.font } ? first.font : nil
    let sharedForeground =
        runs.allSatisfy { $0.foreground == first.foreground } ? first.foreground : nil
    var shared: [String] = []
    for style in first.sharedOrder {
        switch style {
        case .font: shared += sharedFont.map(fontClasses) ?? []
        case .foreground: shared += sharedForeground.map { [foregroundClass($0)] } ?? []
        }
    }
    let needsRuns =
        runs.count > 1
        || runs.contains {
            $0.link != nil
                || !runClasses(
                    $0, sharesFont: sharedFont != nil, sharesForeground: sharedForeground != nil
                ).isEmpty
        }
    guard needsRuns else {
        return ElementRendering(
            description: ElementDescription(
                kind: "span", classes: ["spar-text"] + extraClasses + shared, text: text.content),
            layout: .fixed(.compressesHorizontally))
    }
    return ElementRendering(
        description: ElementDescription(
            kind: "span", classes: ["spar-text"] + extraClasses + shared),
        content: TextRunList(
            runs: runs, sharesFont: sharedFont != nil, sharesForeground: sharedForeground != nil),
        layout: .fixed(.compressesHorizontally))
}

/// Whether a Text's string has white space that SwiftUI keeps and the page would collapse: a
/// newline, a tab, a run of spaces, or a space at either end.
func keepsWhiteSpace(_ content: String) -> Bool {
    content.contains("\n") || content.contains("\t") || content.contains("  ")
        || content.hasPrefix(" ") || content.hasSuffix(" ")
}

/// The classes of a run's own styles, leaving out what its Text carries for every run.
private func runClasses(_ run: TextRun, sharesFont: Bool, sharesForeground: Bool) -> [String] {
    var classes: [String] = []
    if !sharesFont, let font = run.font {
        classes += fontClasses(font)
    }
    if !sharesForeground, let foreground = run.foreground {
        classes.append(foregroundClass(foreground))
    }
    if run.isBold == true { classes.append("spar-run-bold") }
    if run.isItalic == true { classes.append("spar-run-italic") }
    if run.isMonospaced == true { classes.append("spar-run-mono") }
    if run.isStrikethrough == true { classes.append("spar-run-strike") }
    return classes
}

/// One run of a Text: a `span`, or an `a` for a link.
///
/// Under the platform's open-URL action, a link to an `http`, `https` or `mailto` address is an
/// anchor the browser opens itself, as a ``Link`` is, and a link of any other scheme is a plain
/// run, reported once. Under an app's own action, every link is an anchor marked
/// `data-spar-link`, which the page keeps from navigating, and its click goes to the app's
/// action ("Links in text" in `docs/protocol.md`).
@MainActor
private func textRunRendering(
    _ element: TextRunElement, isDisabled: Bool, extraClasses: [String]
) -> ElementRendering {
    let run = element.run
    var classes =
        ["spar-run"]
        + runClasses(
            run, sharesFont: element.sharesFont, sharesForeground: element.sharesForeground)
    var warnings: [String] = []
    guard let link = run.link else {
        return ElementRendering(
            description: ElementDescription(
                kind: "span", classes: classes + extraClasses, text: run.content))
    }
    let scheme = link.scheme?.lowercased() ?? ""
    var attributes: [String: PatchBatchBuilder.Value] = [:]
    var actions: [String: EventAction] = [:]
    if element.openURL.isPlatform {
        guard linkSchemes.contains(scheme) else {
            let name = scheme.isEmpty ? "no scheme" : "the scheme \(scheme)"
            warnings.append(
                "a link in a Text to an address with \(name) is plain text: only http, https and mailto open unless the app sets its own openURL action"
            )
            return ElementRendering(
                description: ElementDescription(
                    kind: "span", classes: classes + extraClasses, text: run.content),
                warnings: warnings)
        }
        if isDisabled {
            attributes["aria-disabled"] = .string("true")
        } else {
            attributes["href"] = .string(link.absoluteString)
            attributes["target"] = .string("_blank")
            attributes["rel"] = .string("noopener noreferrer")
        }
    } else if isDisabled {
        attributes["aria-disabled"] = .string("true")
    } else {
        attributes[linkRunAttribute] = .string("")
        if scheme == "javascript" {
            // The page refuses such an href, so the anchor is a link by its role instead.
            attributes["tabindex"] = .string("0")
            attributes["role"] = .string("link")
        } else {
            attributes["href"] = .string(link.absoluteString)
        }
        let openURL = element.openURL
        actions["click"] = { _ in openURL.activateLink(link) }
    }
    classes.append("spar-run-link")
    return ElementRendering(
        description: ElementDescription(
            kind: "a", classes: classes + extraClasses, attributes: attributes, text: run.content),
        actions: actions, warnings: warnings)
}

/// The attribute that marks a link in a Text whose clicks go to the app's open-URL action.
let linkRunAttribute = "data-spar-link"

/// The schemes a link opens: the ones `openURL` opens in a browser.
private let linkSchemes: Set<String> = ["http", "https", "mailto"]

/// An anchor that the browser or the desktop shell opens in a new tab or window.
///
/// A link with a scheme it may not open, or a disabled one, has no `href`, so it is inert. The
/// graph reports a warning once for each message, so one scheme is reported once.
@MainActor
private func linkRendering(
    _ link: any LinkProtocol, isDisabled: Bool, extraClasses: [String]
) -> ElementRendering {
    let destination = link.linkDestination
    let scheme = destination.scheme?.lowercased() ?? ""
    let allowed = linkSchemes.contains(scheme)
    var attributes: [String: PatchBatchBuilder.Value] = [:]
    if isDisabled {
        attributes["aria-disabled"] = .string("true")
    } else if allowed {
        attributes["href"] = .string(destination.absoluteString)
        attributes["target"] = .string("_blank")
        attributes["rel"] = .string("noopener noreferrer")
    }
    var rendering = ElementRendering(
        description: ElementDescription(
            kind: "a", classes: ["spar-link"] + extraClasses, attributes: attributes),
        content: link.labelView,
        layout: .wrapper(forces: [], blocks: .compressesHorizontally))
    if !allowed {
        let name = scheme.isEmpty ? "no scheme" : "the scheme \(scheme)"
        rendering.warnings = [
            "a Link to an address with \(name) is inert: only http, https and mailto open"
        ]
    }
    return rendering
}
