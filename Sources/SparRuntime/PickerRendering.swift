import SparCore
import SparProtocol

// A picker's elements. The menu style is a `Menu`'s structure with a field-like button and
// `menuitemradio` items, so the renderer's menus open and move through it; the segmented and
// radio-group styles are a `radiogroup` of `radio` buttons, whose arrow keys the renderer moves.
// "Menus" and "Radio groups" in docs/protocol.md are the contract.

/// Above this many options the menu's button is not sized by each of them.
private let sizedByOptionsLimit = 50

/// What a menu-style picker's button shows: the current title, or the placeholder, over an
/// invisible copy of every title so the button is as wide as the widest.
package struct PickerValueLabel: View {
    let value: String
    let isPlaceholder: Bool
    let sizers: [String]

    package var body: Never { primitiveBody(of: Self.self) }

    /// The value, then each sizer, as one part each.
    var parts: some View {
        ForEach(Array((0...sizers.count).map { $0 }), id: \.self) { index in
            PickerTextPart(
                kind: index == 0 ? (isPlaceholder ? .placeholder : .value) : .sizer,
                text: index == 0 ? value : sizers[index - 1])
        }
    }
}

/// One text in a picker button.
package struct PickerTextPart: View {
    package enum Kind: Sendable { case value, placeholder, sizer }

    let kind: Kind
    let text: String

    package var body: Never { primitiveBody(of: Self.self) }
}

/// One radio of a segmented or radio-group picker.
package struct PickerRadio: View {
    let title: String
    let isChecked: Bool
    let isEnabled: Bool
    /// Whether Tab reaches this radio: the checked one, or the first available with none checked.
    let isTabStop: Bool
    let isSegment: Bool
    let choose: @MainActor () -> Void

    package var body: Never { primitiveBody(of: Self.self) }
}

/// The radios of a picker, in order.
private struct PickerRadios: View {
    let radios: [PickerRadio]

    var body: some View {
        ForEach(Array(radios.indices), id: \.self) { index in
            radios[index]
        }
    }
}

/// The elements for a picker's parts, or `nil` for any other view.
@MainActor
func pickerRendering(
    for view: any View, extraClasses: [String], isDisabled: Bool, style: PickerStyle
) -> ElementRendering? {
    if let picker = view as? any PickerProtocol {
        return pickerRoot(picker.pickerDescription, extraClasses, isDisabled, style)
    }
    if let label = view as? PickerValueLabel {
        return ElementRendering(
            description: ElementDescription(
                kind: "span", classes: ["spar-picker-label"] + extraClasses),
            content: label.parts,
            layout: .fixed([]))
    }
    if let part = view as? PickerTextPart {
        switch part.kind {
        case .value, .placeholder:
            return ElementRendering(
                description: ElementDescription(
                    kind: "span",
                    classes: [
                        part.kind == .value ? "spar-picker-value" : "spar-picker-placeholder"
                    ],
                    text: part.text))
        case .sizer:
            return ElementRendering(
                description: ElementDescription(
                    kind: "span", classes: ["spar-picker-sizer"],
                    attributes: ["aria-hidden": .string("true")], text: part.text))
        }
    }
    if let radio = view as? PickerRadio {
        var attributes: [String: PatchBatchBuilder.Value] = [
            "type": .string("button"),
            "role": .string("radio"),
            "aria-checked": .string(radio.isChecked ? "true" : "false"),
            "tabindex": .string(radio.isTabStop ? "0" : "-1"),
        ]
        if !radio.isEnabled {
            attributes["aria-disabled"] = .string("true")
        }
        if isDisabled {
            attributes["disabled"] = .bool(true)
        }
        let isAvailable = radio.isEnabled && !isDisabled
        let choose = radio.choose
        return ElementRendering(
            description: ElementDescription(
                kind: "button", classes: [radio.isSegment ? "spar-segment" : "spar-radio"],
                attributes: attributes, text: radio.title),
            actions: isAvailable ? ["click": { _ in choose() }] : [:])
    }
    return nil
}

@MainActor
private func pickerRoot(
    _ picker: PickerDescription, _ extraClasses: [String], _ isDisabled: Bool, _ style: PickerStyle
) -> ElementRendering {
    var warnings: [String] = []
    let count = picker.entries.count + picker.duplicateCount
    if picker.duplicateCount > 0 {
        warnings.append(
            "Picker \"\(picker.title)\" has \(picker.duplicateCount) duplicate options among its \(count); showing the first of each"
        )
    }
    if picker.selectionIsMissing {
        warnings.append(
            "Picker \"\(picker.title)\" has a selection that is not one of its \(count) options; showing it with nothing chosen"
        )
    }
    let selectedTitle = picker.selectedIndex.map { picker.entries[$0].title }

    if style.name == "menu" {
        var items: [MenuItemDescription] = []
        if picker.isOptional, let clearTitle = picker.clearTitle {
            let clear = picker.clear
            items.append(
                MenuItemDescription(
                    kind: .choice(isSelected: picker.selectedIndex == nil, perform: { clear() }),
                    title: clearTitle, shortcut: nil, isEnabled: !isDisabled))
        }
        for (index, entry) in picker.entries.enumerated() {
            let choose = picker.choose
            items.append(
                MenuItemDescription(
                    kind: .choice(isSelected: picker.selectedIndex == index) { choose(index) },
                    title: entry.title, shortcut: nil, isEnabled: entry.isEnabled && !isDisabled))
        }
        let showsPlaceholder = selectedTitle == nil
        let isWide = picker.entries.count > sizedByOptionsLimit
        var sizers: [String] = []
        if !isWide {
            sizers = picker.entries.map(\.title)
            if picker.isOptional || showsPlaceholder {
                sizers.append(picker.placeholder)
            }
        }
        let shown = selectedTitle ?? picker.placeholder
        let name = "\(picker.title): \(shown)"
        var rendering = ElementRendering(
            // `display: contents`, so the button takes the picker's place in its stack.
            description: ElementDescription(
                kind: "div", classes: ["spar-menu-anchor"] + extraClasses),
            content: MenuParts(
                label: PickerValueLabel(
                    value: shown, isPlaceholder: showsPlaceholder, sizers: sizers),
                items: items, style: .picker(accessibleName: name, isWide: isWide)),
            layout: .wrapper(forces: .compressesHorizontally, blocks: []))
        rendering.warnings = warnings
        return rendering
    }

    let isSegmented = style.name == "segmented"
    let firstAvailable = picker.entries.firstIndex { $0.isEnabled }
    let tabStop = picker.selectedIndex ?? firstAvailable
    let radios = picker.entries.indices.map { index in
        let choose = picker.choose
        let isChecked = picker.selectedIndex == index
        return PickerRadio(
            title: picker.entries[index].title, isChecked: isChecked,
            isEnabled: picker.entries[index].isEnabled, isTabStop: tabStop == index,
            isSegment: isSegmented, choose: { if !isChecked { choose(index) } })
    }
    var rendering = ElementRendering(
        description: ElementDescription(
            kind: "div",
            classes: [isSegmented ? "spar-segmented" : "spar-radiogroup"] + extraClasses,
            attributes: ["role": .string("radiogroup"), "aria-label": .string(picker.title)]),
        content: PickerRadios(radios: radios),
        layout: .fixed([]))
    rendering.warnings = warnings
    return rendering
}
