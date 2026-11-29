import SparCore
import SparProtocol

/// How each primitive maps to an element. The CSS for these classes lives with the renderer.
///
/// `extraClasses` are the classes built-in modifiers above the element pass down.
@MainActor
func elementRendering(
    for view: any View, extraClasses: [String], isDisabled: Bool = false,
    focus: Binding<Bool>? = nil, shortcut: KeyboardShortcut? = nil,
    platform: RendererPlatform = .apple
) -> ElementRendering? {
    if let menu = menuRendering(
        for: view, extraClasses: extraClasses, isDisabled: isDisabled, platform: platform)
    {
        return menu
    }
    guard
        var rendering = baseRendering(for: view, extraClasses: extraClasses, isDisabled: isDisabled)
    else { return nil }
    let focusable = view is any ButtonProtocol || view is Toggle || view is TextField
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
    for view: any View, extraClasses: [String], isDisabled: Bool
) -> ElementRendering? {
    let disabledAttribute: [String: PatchBatchBuilder.Value] =
        isDisabled ? ["disabled": .bool(true)] : [:]
    if let text = view as? Text {
        return ElementRendering(
            description: ElementDescription(
                kind: "span", classes: ["spar-text"] + extraClasses, text: text.content))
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
            layout: .fixed(column.columnRole == .sidebar ? .vertical : [.horizontal, .vertical]))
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
            layout: .fixed([.horizontal, .vertical]))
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
            layout: .fixed([]))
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
            layout: .wrapper(forces: [], blocks: []))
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
        return ElementRendering(
            description: ElementDescription(
                kind: "button", classes: ["spar-button"] + roleClasses + extraClasses,
                attributes: attributes.merging(disabledAttribute) { $1 }),
            actions: ["click": { _ in action() }],
            content: button.labelView,
            layout: .wrapper(forces: [], blocks: []))
    }
    if let toggle = view as? Toggle {
        let isOn = toggle.isOn
        return ElementRendering(
            description: ElementDescription(
                kind: "button", classes: ["spar-toggle"] + extraClasses,
                attributes: [
                    "type": .string("button"),
                    "role": .string("switch"),
                    "aria-checked": .string(isOn.wrappedValue ? "true" : "false"),
                ].merging(disabledAttribute) { $1 },
                text: toggle.title),
            actions: ["click": { _ in isOn.wrappedValue.toggle() }])
    }
    if let field = view as? TextField {
        let text = field.text
        return ElementRendering(
            description: ElementDescription(
                kind: "input", classes: ["spar-textfield"] + extraClasses,
                // The prompt is also the accessible name: a placeholder alone disappears once
                // the user types, and assistive technology treats it only as a fallback.
                attributes: [
                    "type": .string("text"), "placeholder": .string(field.prompt),
                    "aria-label": .string(field.prompt),
                ].merging(disabledAttribute) { $1 },
                inputValue: text.wrappedValue),
            actions: [
                "input": { event in
                    if let value = event.value {
                        text.wrappedValue = value
                    }
                }
            ],
            layout: .fixed(.horizontal))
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
        if isActive {
            for axis in [FrameAxis.horizontal, .vertical] {
                let constraint = axis.constraint(of: frame)
                guard let valid = validated(constraint, axis: axis, warn: warn) else { continue }
                if let size = valid.size {
                    description.styles[axis.property("")] = .string(cssLength(size))
                    blocks.insert(axis.fill)
                }
                if let minimum = valid.minimum {
                    description.styles[axis.property("min-")] = .string(cssLength(minimum))
                }
                if let maximum = valid.maximum {
                    forces.insert(axis.fill)
                    if maximum.isFinite {
                        description.styles[axis.property("max-")] = .string(cssLength(maximum))
                        description.classes.append(
                            axis == .horizontal ? "spar-capped-h" : "spar-capped-v")
                    }
                }
            }
        }
        return ElementRendering(
            description: description, content: content,
            layout: .wrapper(forces: forces, blocks: blocks))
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

/// The classes a built-in modifier adds to the elements below it, or `nil` if it is not one the
/// runtime knows.
@MainActor
func classes(for modifier: any ViewModifier) -> [String]? {
    if let screen = modifier as? NavigationScreenModifier {
        return screen.isHidden ? ["spar-screen-hidden"] : []
    }
    if modifier is KeyboardShortcutModifier {
        // Shortcuts in the page come with keyboard handling; menus read them directly.
        return []
    }
    if let style = modifier as? ButtonStyleModifier {
        // Sets custom properties the buttons inside inherit, so the nearest style wins.
        return style.style.name.isEmpty ? [] : ["spar-button-style-\(style.style.name)"]
    }
    if let font = modifier as? FontModifier {
        let style = kebabCase(font.font.style.rawValue)
        return ["spar-font-\(style)"] + (font.font.monospacedDigits ? ["spar-tabular-nums"] : [])
    }
    if modifier is GroupBoxSurfaceModifier {
        return ["spar-groupbox"]
    }
    if let foreground = modifier as? ForegroundStyleModifier {
        return ["spar-foreground-\(foreground.style.name.rawValue)"]
    }
    return nil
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
