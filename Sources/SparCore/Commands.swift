/// Menu commands, added to a scene with ``Scene/commands(content:)``.
///
/// A menu's items are views: a ``Button`` is a command, a ``Toggle`` a command with a checkmark,
/// and a ``Divider`` a separator. ``View/keyboardShortcut(_:modifiers:)`` gives a command its key
/// equivalent, and ``View/disabled(_:)`` turns it off.
///
/// Commands read the app's models rather than `@State`, which only views have.
@MainActor
public protocol Commands {
    /// The type of commands these commands are made of.
    associatedtype Body: Commands

    /// The commands.
    @CommandsBuilder var body: Body { get }
}

extension Never: Commands {}

/// Builds commands.
@MainActor
@resultBuilder
public enum CommandsBuilder {
    /// Builds no commands.
    public static func buildBlock() -> EmptyCommands {
        EmptyCommands()
    }

    /// Passes a single group of commands through unchanged.
    public static func buildBlock<Content: Commands>(_ content: Content) -> Content {
        content
    }

    /// Combines several groups of commands.
    public static func buildBlock<each Content: Commands>(
        _ content: repeat each Content
    ) -> TupleCommands<repeat each Content> {
        TupleCommands(repeat each content)
    }
}

/// No commands.
public struct EmptyCommands: Commands {
    /// Creates no commands.
    public init() {}

    /// Primitive commands have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// Several groups of commands, in order.
public struct TupleCommands<each Content: Commands>: Commands {
    package let content: (repeat each Content)

    package init(_ content: repeat each Content) {
        self.content = (repeat each content)
    }

    /// Primitive commands have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A menu of its own in the menu bar, after the standard menus that come before Window.
public struct CommandMenu<Content: View>: Commands {
    package let name: String
    package let content: Content

    /// Creates a menu.
    public init(_ name: String, @ViewBuilder content: () -> Content) {
        self.name = name
        self.content = content()
    }

    /// Primitive commands have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// Commands placed relative to one of the standard groups.
public struct CommandGroup<Content: View>: Commands {
    package enum Position: Sendable {
        case before, after, replacing
    }

    package let placement: CommandGroupPlacement
    package let position: Position
    package let content: Content

    /// Commands before a standard group.
    public init(before placement: CommandGroupPlacement, @ViewBuilder content: () -> Content) {
        self.placement = placement
        position = .before
        self.content = content()
    }

    /// Commands after a standard group.
    public init(after placement: CommandGroupPlacement, @ViewBuilder content: () -> Content) {
        self.placement = placement
        position = .after
        self.content = content()
    }

    /// Commands in place of a standard group.
    public init(replacing placement: CommandGroupPlacement, @ViewBuilder content: () -> Content) {
        self.placement = placement
        position = .replacing
        self.content = content()
    }

    /// Primitive commands have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A standard group of commands, to place others next to.
public struct CommandGroupPlacement: Hashable, Sendable {
    package let name: String

    /// About the app, at the top of the app menu.
    public static let appInfo = CommandGroupPlacement(name: "appInfo")
    /// Creating documents and windows, at the top of the File menu.
    public static let newItem = CommandGroupPlacement(name: "newItem")
    /// Saving, in the File menu.
    public static let saveItem = CommandGroupPlacement(name: "saveItem")
    /// Help, in the Help menu.
    public static let help = CommandGroupPlacement(name: "help")
}
