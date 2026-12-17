/// A thin line between views: horizontal in a ``VStack``, vertical in an ``HStack``, and a
/// separator in a menu.
public struct Divider: View, Equatable {
    /// Creates a divider.
    public init() {}

    /// Primitive views have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// Turns off the controls inside the modified view, or turns them back on. Apply it with
/// ``View/disabled(_:)``.
public struct DisabledModifier: ViewModifier, Equatable {
    /// Whether the controls are off.
    package let isDisabled: Bool

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

/// A key, for a keyboard shortcut.
public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    /// The character the key types.
    public let character: Character

    /// A key by the character it types.
    public init(_ character: Character) {
        self.character = character
    }

    /// A key by the character it types: `"s"`.
    public init(extendedGraphemeClusterLiteral character: Character) {
        self.character = character
    }

    /// Return.
    public static let `return` = KeyEquivalent("\r")
    /// Escape.
    public static let escape = KeyEquivalent("\u{1B}")
    /// Delete, the key that deletes backward.
    public static let delete = KeyEquivalent("\u{08}")
    /// The up arrow key.
    public static let upArrow = KeyEquivalent("\u{F700}")
    /// The down arrow key.
    public static let downArrow = KeyEquivalent("\u{F701}")
    /// The left arrow key.
    public static let leftArrow = KeyEquivalent("\u{F702}")
    /// The right arrow key.
    public static let rightArrow = KeyEquivalent("\u{F703}")
}

/// Modifier keys held with a key.
public struct EventModifiers: OptionSet, Hashable, Sendable {
    /// The modifiers as bits.
    public let rawValue: UInt8

    /// Creates modifiers from their bits.
    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    /// Command.
    public static let command = EventModifiers(rawValue: 1 << 0)
    /// Shift.
    public static let shift = EventModifiers(rawValue: 1 << 1)
    /// Option.
    public static let option = EventModifiers(rawValue: 1 << 2)
    /// Control.
    public static let control = EventModifiers(rawValue: 1 << 3)
}

/// A key with the modifiers held with it.
public struct KeyboardShortcut: Hashable, Sendable {
    /// The key.
    public var key: KeyEquivalent
    /// The modifiers.
    public var modifiers: EventModifiers

    /// Creates a shortcut.
    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }
}

/// Gives the modified control a keyboard shortcut. Apply it with
/// ``View/keyboardShortcut(_:modifiers:)``.
public struct KeyboardShortcutModifier: ViewModifier, Equatable {
    /// The shortcut.
    package let shortcut: KeyboardShortcut

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Turns off the controls in this view while `isDisabled` is true.
    ///
    /// A disabled control is shown as off and ignores the user; in a menu, the command is
    /// greyed out. Disabling anywhere above a control disables it.
    public func disabled(_ isDisabled: Bool) -> ModifiedContent<Self, DisabledModifier> {
        modifier(DisabledModifier(isDisabled: isDisabled))
    }

    /// Gives this command a keyboard shortcut: `.keyboardShortcut("e")` is Command-E.
    ///
    /// In a menu, the shortcut is the command's key equivalent. It belongs to one command: on
    /// a group of several, it applies to none of them, since one key can't run several.
    public func keyboardShortcut(
        _ key: KeyEquivalent, modifiers: EventModifiers = .command
    ) -> ModifiedContent<Self, KeyboardShortcutModifier> {
        modifier(KeyboardShortcutModifier(shortcut: KeyboardShortcut(key, modifiers: modifiers)))
    }
}

/// How buttons look: filled with the accent color, on the control color, with no background until
/// the pointer is over them, or as their label alone. Apply it with ``View/buttonStyle(_:)``.
public struct ButtonStyle: Hashable, Sendable {
    /// The style's class suffix; empty for the default.
    package let name: String

    private init(_ name: String) {
        self.name = name
    }

    /// The default: filled with the accent color, unless the button's role says otherwise.
    public static let automatic = ButtonStyle("")
    /// Filled with the accent color, even inside a container whose buttons are styled otherwise.
    public static let borderedProminent = ButtonStyle("bordered-prominent")
    /// Quiet: text on the control color, for secondary actions.
    public static let bordered = ButtonStyle("bordered")
    /// No background until the pointer is over it, for rows of a list and toolbars.
    public static let borderless = ButtonStyle("borderless")
    /// The label alone, drawn as it is: no padding, no background at rest, under the pointer or
    /// when pressed, and the text color and font of the text around it rather than the accent.
    ///
    /// ```swift
    /// Button { open(note) } label: {
    ///     VStack(alignment: .leading) {
    ///         Text(note.title).font(.headline)
    ///         Text(note.summary).foregroundStyle(.secondary)
    ///     }
    /// }
    /// .buttonStyle(.plain)
    /// ```
    ///
    /// It is still a button: it takes the focus, shows the focus ring, answers Space and Return,
    /// and assistive technology names it as one. Disabled, its label takes the secondary text
    /// color. A destructive plain button's label takes the destructive text color.
    public static let plain = ButtonStyle("plain")
}

/// Sets how the buttons in the modified view look. Apply it with ``View/buttonStyle(_:)``.
public struct ButtonStyleModifier: ViewModifier, Equatable {
    package let style: ButtonStyle

    package init(style: ButtonStyle) {
        self.style = style
    }

    /// Built-in modifiers have no body.
    public func body(content: Content) -> Never { primitiveBody(of: Self.self) }
}

extension View {
    /// Sets how the buttons in this view look; the nearest style wins.
    ///
    /// ```swift
    /// HStack {
    ///     Button("Edit…") { editing = true }
    ///     Button("Share") { sharing = true }
    /// }
    /// .buttonStyle(.bordered)
    /// ```
    ///
    /// A destructive button is a solid destructive fill in the default and prominent styles. In the
    /// bordered and borderless styles it keeps the style's background and its label takes the
    /// destructive text color.
    public func buttonStyle(_ style: ButtonStyle) -> ModifiedContent<Self, ButtonStyleModifier> {
        modifier(ButtonStyleModifier(style: style))
    }
}
