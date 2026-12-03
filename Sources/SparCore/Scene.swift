/// A part of an app's user interface with a life of its own: on desktop, a kind of window.
///
/// An app's ``App/body`` lists its scenes:
///
/// ```swift
/// var body: some Scene {
///     WindowGroup("Workspace") { ContentView() }
///     WindowGroup("Record", for: Record.ID.self) { id in RecordView(id: id) }
/// }
/// ```
///
/// In the browser, the page shows the first ``WindowGroup``.
@MainActor
public protocol Scene {
    /// The type of scene this scene is made of.
    associatedtype Body: Scene

    /// The scene's content.
    @SceneBuilder var body: Body { get }
}

extension Never: Scene {}

/// Builds the scenes of an ``App``.
@MainActor
@resultBuilder
public enum SceneBuilder {
    /// Passes a single scene through unchanged.
    public static func buildBlock<Content: Scene>(_ content: Content) -> Content {
        content
    }

    /// Combines several scenes.
    public static func buildBlock<each Content: Scene>(
        _ content: repeat each Content
    ) -> TupleScene<repeat each Content> {
        TupleScene(repeat each content)
    }
}

/// Several scenes, in order.
public struct TupleScene<each Content: Scene>: Scene {
    package let content: (repeat each Content)

    package init(_ content: repeat each Content) {
        self.content = (repeat each content)
    }

    /// Primitive scenes have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A kind of window, and the view each window of that kind shows.
///
/// A group without a value type opens one window when the app starts, if it is the first
/// scene. A group `for` a value type opens a window for each value passed to ``OpenWindowAction``;
/// passing a value whose window is already open brings that window to the front.
public struct WindowGroup<Content: View>: Scene {
    /// Identifies the group, for ``OpenWindowAction`` and for remembering window frames.
    package let id: String
    /// The windows' title.
    package let title: String
    /// The type of value each window shows, or `nil` for a group without values.
    package let valueType: Any.Type?
    package let makeContent: @MainActor (AnyHashable?) -> Content?

    /// A group whose windows all show the same content.
    ///
    /// - Parameters:
    ///   - title: The windows' title.
    ///   - id: Identifies the group; by default, its title.
    ///   - content: The view each window shows.
    public init(
        _ title: String, id: String? = nil,
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) {
        self.title = title
        self.id = id ?? title
        valueType = nil
        makeContent = { _ in content() }
    }

    /// A group with a window for each value of a type.
    ///
    /// - Parameters:
    ///   - title: The windows' title.
    ///   - id: Identifies the group; by default, the value type's name.
    ///   - type: The type of value each window shows.
    ///   - content: The view for one value.
    public init<Value: Hashable & Codable & Sendable>(
        _ title: String, id: String? = nil, for type: Value.Type,
        @ViewBuilder content: @escaping @MainActor (Value) -> Content
    ) {
        self.title = title
        self.id = id ?? "\(Value.self)"
        valueType = Value.self
        makeContent = { value in (value?.base as? Value).map(content) }
    }

    /// Primitive scenes have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// An icon in the system's menu bar that shows a page of the app's when the user clicks it.
///
/// ```swift
/// var body: some Scene {
///     MenuBarExtra("Timer", image: "timer.png") {
///         TimerView().frame(width: 280)
///     }
/// }
/// ```
///
/// Only the window style exists: the content is a page, shown in a popover under the icon, not a
/// menu of actions. The page's width is the one its content gives itself with a frame width; its
/// height follows the content.
///
/// `image` names a PNG in the app's `Assets` folder, the same folder ``Image`` reads. If a file
/// of the same name with `@2x` before its extension is there too (`timer@2x.png`), it's the
/// sharper version for high-resolution screens. The system draws it as a template image, a
/// single color that follows the menu bar's appearance, so draw it in black with transparency.
/// On Windows the image keeps its alpha and is tinted white on a dark taskbar and black on a
/// light one, and one that isn't square is scaled to fit and centered, not stretched.
///
/// An app with only a `MenuBarExtra` and no ``WindowGroup`` has no windows and no Dock icon;
/// it keeps running until a view calls ``EnvironmentValues/quit``. An app with windows quits when
/// the last one closes and no extra is inserted.
///
/// macOS, Windows and Linux show it; on Linux, a desktop with no StatusNotifierItem watcher opens
/// its page as a window instead. The browser ignores it, with a warning once, so an app can share
/// its scenes between platforms.
public struct MenuBarExtra<Content: View>: Scene {
    package let title: String
    package let image: String
    package let isInserted: Binding<Bool>
    package let makeContent: @MainActor () -> Content

    /// Creates a menu bar item.
    ///
    /// - Parameters:
    ///   - title: The item's name, for accessibility and as its text when its image can't be
    ///     loaded.
    ///   - image: The name of a PNG in the app's `Assets` folder, such as `"timer.png"`.
    ///   - isInserted: Whether the item is in the menu bar. Setting it to `false` removes the
    ///     item, and to `true` adds it again; it's inserted by default.
    ///   - content: The page the popover shows.
    public init(
        _ title: String, image: String, isInserted: Binding<Bool> = .constant(true),
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) {
        self.title = title
        self.image = image
        self.isInserted = isInserted
        makeContent = content
    }

    /// Primitive scenes have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// The app's settings window: a single window, titled "Settings", that the user opens from the
/// menu or the app opens with ``EnvironmentValues/openSettings``.
///
/// ```swift
/// var body: some Scene {
///     WindowGroup("Library") { LibraryView() }
///     Settings { PreferencesView() }
/// }
/// ```
///
/// Its content is an ordinary view in this process, so it reads the app's models like any other
/// window. It opens at 520 by 420 points unless a ``Scene/defaultSize(width:height:)`` on the
/// scene says otherwise, and remembers where the user left it. Opening it again brings the
/// window already open to the front, so there is never more than one.
///
/// The menu has an item for it: "Settings…" with Command-comma after About in the app menu on
/// macOS, "Preferences" with Ctrl-comma in the File menu above Quit on Linux, and "Settings"
/// with Ctrl-comma in the File menu above Exit on Windows. An app with no `Settings` has no such
/// item, and ``EnvironmentValues/openSettings`` reports a warning and does nothing.
///
/// The settings window does not keep the app open: when the last other window closes, the app
/// quits and the settings window with it. An app with a ``MenuBarExtra`` still in the menu bar
/// keeps running, as it does without settings, and keeps the settings window too.
///
/// An app has one `Settings`; a second is ignored, with a warning. The browser, WebAssembly and a
/// server's sessions ignore it, as they ignore ``MenuBarExtra``, so an app can share its scenes
/// between platforms.
public struct Settings<Content: View>: Scene {
    package let makeContent: @MainActor () -> Content

    /// Creates the settings scene.
    ///
    /// - Parameter content: The view the settings window shows.
    public init(@ViewBuilder content: @escaping @MainActor () -> Content) {
        makeContent = content
    }

    /// Primitive scenes have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

/// A scene with a handler that runs when the app quits. Apply it with
/// ``Scene/onQuit(timeout:perform:)``.
public struct OnQuitScene<Content: Scene>: Scene {
    package let base: Content
    package let timeout: Duration
    package let action: @MainActor () async -> Void

    /// Primitive scenes have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension Scene {
    /// Runs `action` when the app is about to quit, and waits for it, up to `timeout`.
    ///
    /// Use it to stop what the app started, such as a local server:
    ///
    /// ```swift
    /// WindowGroup("Library") { LibraryView() }
    ///     .onQuit { await server.stop() }
    /// ```
    ///
    /// The handler runs however the app quits: the Quit command, ``EnvironmentValues/quit``, the
    /// last window closing, SIGTERM or SIGINT on macOS and Linux, and the user logging out or
    /// shutting down on Windows. The app's pages are told they're leaving first. Every handler
    /// of the app runs then, together, on the main actor, each against its own `timeout`. The
    /// app ends when every handler has finished or its `timeout` has passed, whichever is first;
    /// a handler still running then is cancelled and abandoned. A handler cannot stop the app
    /// from quitting.
    ///
    /// The deadline is enforced from another thread, so a handler that blocks the main actor
    /// still ends: the app writes a warning and exits a second after the longest timeout. Work
    /// that blocks belongs off the main actor, in `Task.detached` or on a background queue. When
    /// the user's session ends on Windows the app has less time than `timeout`, about two
    /// seconds.
    ///
    /// The browser, WebAssembly and a server's sessions ignore it: a page can't promise to run
    /// code when it closes, and a server's session ends when its client does.
    ///
    /// - Parameters:
    ///   - timeout: How long the app waits for `action`; three seconds by default.
    ///   - action: What to run.
    public func onQuit(
        timeout: Duration = .seconds(3), perform action: @escaping @MainActor () async -> Void
    ) -> OnQuitScene<Self> {
        OnQuitScene(base: self, timeout: timeout, action: action)
    }
}

/// A scene with menu commands added. Apply it with ``Scene/commands(content:)``.
public struct CommandsScene<Base: Scene, Content: Commands>: Scene {
    package let base: Base
    package let content: @MainActor () -> Content

    /// Primitive scenes have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension Scene {
    /// Adds commands to the app's menus while this scene is part of the app.
    ///
    /// The commands are built again whenever a model they read changes, so titles and enabled
    /// states follow the app's state.
    public func commands<Content: Commands>(
        @CommandsBuilder content: @escaping @MainActor () -> Content
    ) -> CommandsScene<Self, Content> {
        CommandsScene(base: self, content: content)
    }
}

/// Whether something is shown, as an app asks: shown, hidden, or as the platform decides.
public enum Visibility: Hashable, Sendable {
    /// As the platform decides.
    case automatic
    /// Shown.
    case visible
    /// Hidden.
    case hidden
}

/// A scene whose menu bar the browser shows or not. Apply it with
/// ``Scene/browserMenuBar(_:)``.
public struct BrowserMenuBarScene<Base: Scene>: Scene {
    package let base: Base
    package let visibility: Visibility

    /// Primitive scenes have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension Scene {
    /// Shows the app's menus as a menu bar across the top of the page, in the browser.
    ///
    /// A browser has no menu bar of its own, so by default (`.automatic`, and `.hidden`) the
    /// page shows none, and the commands' keyboard shortcuts still work. With `.visible`, the
    /// app's own menus are drawn above its content, from its ``Scene/commands(content:)``; the
    /// browser's own commands, such as closing the page, editing and going back, stay the
    /// browser's. The desktop hosts show their own menu bars and ignore this.
    public func browserMenuBar(_ visibility: Visibility) -> BrowserMenuBarScene<Self> {
        BrowserMenuBarScene(base: self, visibility: visibility)
    }
}

/// A scene whose windows open at a size of the app's choosing. Apply it with
/// ``Scene/defaultSize(width:height:)``.
public struct DefaultSizeScene<Base: Scene>: Scene {
    package let base: Base
    package let size: Size

    /// Primitive scenes have no body.
    public var body: Never { primitiveBody(of: Self.self) }
}

extension Scene {
    /// The size, in points, that this scene's windows open at, the first time.
    ///
    /// ```swift
    /// WindowGroup("Projects") { ProjectsView() }
    ///     .defaultSize(width: 1280, height: 800)
    /// ```
    ///
    /// It's the whole window's size, title bar included, and applies to every window group in
    /// this scene; a `defaultSize` nearer a group wins. A group's first window, once it has been
    /// open, reopens where the user left it instead. Without one, windows open at 1000 by 720
    /// points. The browser has one window, the page, and ignores it.
    public func defaultSize(width: Double, height: Double) -> DefaultSizeScene<Self> {
        DefaultSizeScene(base: self, size: Size(width: width, height: height))
    }

    /// The size, in points, that this scene's windows open at, the first time. See
    /// ``Scene/defaultSize(width:height:)``.
    public func defaultSize(_ size: Size) -> DefaultSizeScene<Self> {
        DefaultSizeScene(base: self, size: size)
    }
}
