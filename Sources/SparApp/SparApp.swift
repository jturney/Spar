// SparApp: the App protocol and everything an app's views and scenes need, with no host to run
// them, so an app's code can be a library that the browser, the desktop and a server all use.
// SparUI adds the hosts and `App.main()`.

// Observation too, so `@Observable` models need only this import: on macOS Foundation brings it
// in, but in Wasm and on Linux nothing does.
@_exported import Observation
@_exported import SparCore
import SparMenus
@_exported import SparRuntime

#if DEBUG
    import SparDevTools
#endif

/// A Spar app: its scenes, and the entry point that runs them.
///
/// ```swift
/// @main
/// struct CounterApp: App {
///     var body: some Scene {
///         WindowGroup("Counter") { Counter() }
///     }
/// }
/// ```
@MainActor
public protocol App {
    /// The type of the app's scenes.
    associatedtype Body: Scene

    /// Creates the app.
    init()

    /// The app's scenes: its kinds of window, and their commands.
    @SceneBuilder var body: Body { get }

    /// The plugin modules the app uses, such as charts; each must be registered for its elements
    /// to show. None by default.
    static var plugins: [any FrameworkPlugin.Type] { get }
}

extension App {
    /// No plugins.
    public static var plugins: [any FrameworkPlugin.Type] { [] }

    /// The type's name without a trailing "App": `CounterApp` is "Counter".
    package static var appName: String {
        let name = "\(Self.self)"
        return name.hasSuffix("App") && name.count > 3 ? String(name.dropLast(3)) : name
    }
}

extension App {
    /// What the app shows in a browser page, whatever runs its Swift (Wasm in the page, or a
    /// server's session): the first ``WindowGroup`` without a value type, with the app's commands
    /// in a menu bar the page shows if the app asks, and whose shortcuts work either way.
    ///
    /// Returns `nil`, having said why, when the app has no such group.
    @MainActor package static func browserRoot() -> (@MainActor (Runtime) -> any View)? {
        let scenes = SceneContents(Self().body)
        guard let group = scenes.windowGroups.first(where: { $0.groupValueType == nil }) else {
            print("[Spar] error: \(Self.self) has no WindowGroup without a value type to show")
            return nil
        }
        let name = Self.appName
        return { runtime in
            let content = group.makeView(for: nil) ?? EmptyView()
            guard !scenes.commandSources.isEmpty else { return content }
            let page = KeyWindowValues()
            page.store = runtime.focusedValues
            page.history = runtime.navigationHistory
            page.layoutOverlay = runtime.layoutOverlay
            #if DEBUG
                page.graphInspector = { GraphInspector.of(runtime) }
            #endif
            let bar = CommandsMenuBar(
                appName: name, commandSources: scenes.commandSources, platform: .web,
                keyWindow: page, isShown: scenes.browserMenuBar == .visible)
            return withMenuBar(bar, content)
        }
    }
}
