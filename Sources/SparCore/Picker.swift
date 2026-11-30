// Picker: a choice among options that are data of the selection's own type.

// MARK: Style

/// How a picker is drawn and what it announces. Apply it with ``View/pickerStyle(_:)``.
public struct PickerStyle: Hashable, Sendable {
    /// The style's name, which is also the class suffix.
    package let name: String

    private init(_ name: String) {
        self.name = name
    }

    /// The default: a menu.
    public static let automatic = PickerStyle("menu")
    /// A button showing the choice that opens a menu of the options.
    public static let menu = PickerStyle("menu")
    /// A row of joined segments, one checked. Best for a few short options.
    public static let segmented = PickerStyle("segmented")
    /// A column of radio buttons, one checked.
    public static let radioGroup = PickerStyle("radiogroup")
}

/// Sets how the pickers in the modified view are drawn. Apply it with ``View/pickerStyle(_:)``.
public struct PickerStyleModifier: ViewModifier, Equatable {
    package let style: PickerStyle

    package init(style: PickerStyle) {
        self.style = style
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Sets how the pickers in this view are drawn; the nearest style wins.
    ///
    /// The style changes the element's structure and role, so changing it remounts the picker.
    ///
    /// ```swift
    /// Picker("Plan", selection: $plan, options: Plan.allCases) { PickerOption($0.title) }
    ///     .pickerStyle(.segmented)
    /// ```
    public func pickerStyle(_ style: PickerStyle) -> ModifiedContent<Self, PickerStyleModifier> {
        modifier(PickerStyleModifier(style: style))
    }
}

// MARK: Option

/// How one option of a ``Picker`` appears: its title, and whether it can be chosen.
///
/// The title is plain text, since the menu style can show nothing else.
public struct PickerOption: Sendable {
    package let title: String
    package let isEnabled: Bool

    /// Creates an option.
    ///
    /// - Parameters:
    ///   - title: What the option reads as.
    ///   - isEnabled: Whether the user can choose it. A disabled option that is the current
    ///     selection still shows as selected.
    public init(_ title: String, isEnabled: Bool = true) {
        self.title = title
        self.isEnabled = isEnabled
    }
}

// MARK: Picker

/// A choice of one option from a list.
///
/// The options are values of the selection's own type, and each is shown through `option`.
/// There are no tags: selection and options share one `Value`, so a mismatch is a compile
/// error where SwiftUI selects nothing and says nothing.
///
/// ```swift
/// Picker("Sort by", selection: $sort, options: SortOrder.allCases) {
///     PickerOption($0.title)
/// }
/// ```
///
/// The picker draws no title; the title is its accessible name. Put a visible caption beside it
/// with a `Text`.
///
/// A selection that is not one of the options, which types cannot rule out, shows the
/// placeholder with nothing checked, and is reported. Duplicate options are reported, and the
/// first of each is shown.
public struct Picker<Value: Hashable>: View {
    package let title: String
    package let options: [Value]
    package let option: @MainActor (Value) -> PickerOption
    package let selection: @MainActor () -> Value?
    package let select: @MainActor (Value) -> Void
    /// Clears an optional selection; `nil` for a selection that is never `nil`.
    package let clear: (@MainActor () -> Void)?
    package let placeholder: String
    package let clearTitle: String?

    /// Creates a picker whose selection is never `nil`.
    ///
    /// - Parameters:
    ///   - title: The picker's accessible name.
    ///   - selection: The chosen option.
    ///   - options: The options, in order.
    ///   - option: How each option appears.
    public init<Options: RandomAccessCollection>(
        _ title: String, selection: Binding<Value>, options: Options,
        option: @escaping @MainActor (Value) -> PickerOption
    ) where Options.Element == Value {
        self.title = title
        self.options = Array(options)
        self.option = option
        self.selection = { selection.wrappedValue }
        self.select = { selection.wrappedValue = $0 }
        self.clear = nil
        self.placeholder = "Select"
        self.clearTitle = nil
    }

    /// Creates a picker whose selection may be `nil`.
    ///
    /// - Parameters:
    ///   - title: The picker's accessible name.
    ///   - selection: The chosen option, or `nil` for none.
    ///   - options: The options, in order.
    ///   - placeholder: What the picker shows with nothing chosen.
    ///   - clearTitle: When set, the menu style adds a first item with this title that sets the
    ///     selection to `nil`. The segmented and radio styles offer no way back to `nil`.
    ///   - option: How each option appears.
    public init<Options: RandomAccessCollection>(
        _ title: String, selection: Binding<Value?>, options: Options,
        placeholder: String = "Select", clearTitle: String? = nil,
        option: @escaping @MainActor (Value) -> PickerOption
    ) where Options.Element == Value {
        self.title = title
        self.options = Array(options)
        self.option = option
        self.selection = { selection.wrappedValue }
        self.select = { selection.wrappedValue = $0 }
        self.clear = { selection.wrappedValue = nil }
        self.placeholder = placeholder
        self.clearTitle = clearTitle
    }

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// What a picker shows, read from a ``Picker`` of any value type.
@MainActor
package struct PickerDescription {
    package struct Entry {
        package var title: String
        package var isEnabled: Bool
    }

    package var title: String
    /// The options with duplicates removed, in order.
    package var entries: [Entry]
    /// The index in `entries` of the current selection, or `nil` with nothing chosen.
    package var selectedIndex: Int?
    package var placeholder: String
    package var clearTitle: String?
    package var isOptional: Bool
    /// How many options were dropped as duplicates of an earlier one.
    package var duplicateCount: Int
    /// Whether there is a selection and it is not among the options.
    package var selectionIsMissing: Bool
    /// Chooses the entry at an index; does nothing for a disabled or unknown one.
    package var choose: @MainActor (Int) -> Void
    package var clear: @MainActor () -> Void
}

/// A ``Picker`` of any value type.
@MainActor
package protocol PickerProtocol {
    var pickerDescription: PickerDescription { get }
}

extension Picker: PickerProtocol {
    package var pickerDescription: PickerDescription {
        var seen: Set<Value> = []
        var values: [Value] = []
        var entries: [PickerDescription.Entry] = []
        for value in options where seen.insert(value).inserted {
            let described = option(value)
            values.append(value)
            entries.append(.init(title: described.title, isEnabled: described.isEnabled))
        }
        let current = selection()
        let index = current.flatMap { current in values.firstIndex(of: current) }
        let select = self.select
        let clear = self.clear
        let chosenEntries = entries
        let chosenValues = values
        return PickerDescription(
            title: title, entries: entries, selectedIndex: index, placeholder: placeholder,
            clearTitle: clear == nil ? nil : clearTitle, isOptional: clear != nil,
            duplicateCount: options.count - values.count,
            selectionIsMissing: current != nil && index == nil,
            choose: { chosen in
                guard chosenValues.indices.contains(chosen), chosenEntries[chosen].isEnabled
                else { return }
                select(chosenValues[chosen])
            },
            clear: { clear?() })
    }
}

extension PickerStyleModifier: BuiltinModifier {}
