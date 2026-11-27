// SparUI: the umbrella module apps import.

// Observation too, so `@Observable` models need only `import SparUI`: on macOS Foundation
// brings it in, but in Wasm and on Linux nothing does.
@_exported import Observation
@_exported import SparCore
@_exported import SparRuntime

#if os(WASI)
    import SparMenus
    import SparWasm

    #if DEBUG
        import SparDevTools
    #endif
#elseif os(macOS)
    import SparHostAppKit
    import SparNative
#elseif os(Linux)
    import SparHostGTK
    import SparNative
#elseif os(Windows)
    import SparHostWin32
    import SparNative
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

    /// Runs the app on the current platform's backend.
    ///
    /// In WebAssembly, the page shows the first ``WindowGroup`` without a value type. On macOS,
    /// the app opens that group's window and the others on request, with the app's commands in
    /// the menu bar. On Linux, it does the same with GTK and WebKitGTK, and on Windows with Win32
    /// and WebView2.
    @MainActor public static func main() {
        #if os(WASI)
            let scenes = SceneContents(Self().body)
            guard let group = scenes.windowGroups.first(where: { $0.groupValueType == nil }) else {
                print("[Spar] error: \(Self.self) has no WindowGroup without a value type to show")
                return
            }
            let name = Self.appName
            WasmHost.run(plugins: Self.plugins) { runtime in
                let content = group.makeView(for: nil) ?? EmptyView()
                guard !scenes.commandSources.isEmpty else { return content }
                // The app's commands, in a menu bar the page shows if the app asks; hidden, their
                // shortcuts still work.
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
        #elseif os(macOS)
            DesktopApplication.run(name: Self.appName, plugins: Self.plugins) { Self().body }
        #elseif os(Linux)
            GtkApplicationHost.run(name: Self.appName, plugins: Self.plugins) { Self().body }
        #elseif os(Windows)
            Win32ApplicationHost.run(name: Self.appName, plugins: Self.plugins) { Self().body }
        #else
            print(
                "\(Self.self) runs in the browser: build it with the Swift SDK for WebAssembly "
                    + "(see docs/examples.md)")
        #endif
    }

    /// The type's name without a trailing "App": `CounterApp` is "Counter".
    static var appName: String {
        let name = "\(Self.self)"
        return name.hasSuffix("App") && name.count > 3 ? String(name.dropLast(3)) : name
    }
}

extension Extension {
    /// Runs the extension on the current platform's backend.
    ///
    /// In WebAssembly, the module serves every instance of its elements that the page opens. On
    /// macOS and Linux, it's the helper process the desktop host launches, serving the instances
    /// over its standard input and output. Windows' host comes later; there, `main()` prints how
    /// to build the extension instead.
    @MainActor public static func main() {
        #if os(WASI)
            WasmExtensionHost.run(Self.self)
        #elseif os(macOS) || os(Linux)
            ExtensionHelper.run(Self.self)
        #else
            print(
                "\(Self.self) is a Spar extension: its app loads it (see docs/extensions.md)")
        #endif
    }
}
